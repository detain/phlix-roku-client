'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/ApiClient.brs

' copyright 2026 Joe Huss
'

' @fileoverview ApiClient - Main HTTP client for Phlix Media Server API communication
' @author Phlix Team
' @requires Storage module for persistent storage
'
' @description
' This module provides the ApiClient factory function which creates an object
' for communicating with the Phlix Media Server canonical /api/v1 REST API.
' It handles:
' - Authentication (access_token + refresh_token, refresh-on-401-once)
' - Session management
' - Library browsing and item retrieval
' - Playback info + transcode fallback
' - Progress synchronization
'
' @example
' The calls below are TASK-THREAD code — they belong inside an ApiTask
' op branch (the render-thread scene never dot-calls an ApiClient or a
' scene function across threads; that shape crashes the task loop, see
' M-ROKU-55 and the S-02 field-observer cure). A scene dispatches by
' arming the ApiTask `request` field and observing the alwaysNotify
' `response` field, then reads resp.data (docs/api-envelope.md):
' ```brightscript
' ' --- task-thread branch (components/ApiTask.brs) ---
' api = ApiClient("http://192.168.1.100:8096")
' user = api.login("username", "password")        ' blocking: task thread
' libraries = api.getLibraries()                  ' blocking: task thread
' ' --- scene side: observe, never call the above directly ---
' ' task.request = { op: "getLibraries" }; task.control = "run"
' ' OnApiResponse reads event.getData().data
' ```
'
' @module ApiClient
' @requires Storage

' ===========================================
' Phlix API Client for Roku
' Canonical /api/v1 contract (snake_case envelopes, Bearer + refresh tokens)
' ===========================================
'
' =============================================================
' THE API ENVELOPE LAW (since 2c119f9; consumers wired 2026-09)
' -------------------------------------------------------------
' ApiClient.request() — and every ApiClient method that returns
' it — yields a TRANSPORT envelope:
'
'     { status: Integer, ok: Boolean, data: Object, error: String }
'
' The SERVER payload (the parsed JSON body, e.g. {libraries:[...]},
' {item:{...}}, {servers:[...]}) rides at .data. Reading a server
' key off the envelope itself is ALWAYS wrong and fails SILENTLY
' (invalid member -> empty render). Consumers MUST:
'
'   1. check .ok (HTTP 2xx; transport failures set error text), then
'   2. read server fields off the UNWRAPPED payload via
'      UnwrapApiEnvelope(env) below - never off the envelope.
'
' Unwrap happens EXACTLY ONCE per flow, at the choke that converts
' transport -> scene-visible state (ApiTask's branches). Downstream
' of that choke the contract is: task response {op, ok, data, error}
' with data = the SERVER payload itself (scenes read
' resp.data.<serverKey>). Full law + worked examples:
' docs/api-envelope.md. Enforced by CHECK 26 (make verify-runtime):
' server-payload keys read directly off variables named env/resp/
' result/data/raw are red outside the documented .data chain form.
' =============================================================

' Extracts the server payload from a transport envelope produced by
' ApiClient.request() / ApiClient.login() - see THE API ENVELOPE LAW
' above and docs/api-envelope.md. PURE, never crashes:
'   - invalid            -> invalid (caller guards, fail loud upstream)
'   - a transport envelope (roAA carrying BOTH "status" and "ok")
'                        -> env.data (the parsed server JSON body; may
'                           itself be invalid when the response had no
'                           body - 204/transport error)
'   - anything else      -> returned unchanged (pass-through for the
'                           few helpers that already unwrapped at the
'                           source, e.g. getMe() -> user object, so
'                           call sites can use one uniform idiom).
' Checking .ok is the CALLER's job: unwrap answers "where is the
' payload", not "did the request succeed". And since [review
' roku__exploiter MJ-5] it is explicitly the CALLER's job too: .data is
' ANY ParseJSON output, so every consumer must type()-gate (roString/
' roAssociativeArray/roArray — CHECK43 idiom) before dot-accessing it.
function UnwrapApiEnvelope(env as Object) as Object
    if env = invalid then return invalid
    if type(env) <> "roAssociativeArray" then return env
    if env.DoesExist("status") and env.DoesExist("ok") then return env.data
    return env
end function

' M-ROKU-11 (cures the CHECK44 wire-lift duty on this file and
' PhlixApp): type-safe lift of a wire error/message member. The contract
' says {error: string}, but a hostile body can answer {"error":{"code":1}}
' — and the raw `X.error` reaching a string compare/concat/sink is a
' BrightScript runtime type mismatch on whatever thread reads it. Every
' lift of a wire-controlled error/message member in this file (and the
' boot-failure reason in PhlixApp) rides this function BEFORE any String
' operation; a non-String or empty value degrades to the caller's typed
' fallback and is never stringified. Two required args by design:
' optional params are not BrightScript (bsc BS1002), so every call site
' states its fallback explicitly.
' @param value Object - raw wire member (typed Object on purpose: an
'        `as String` parameter would itself raise before the guard runs)
' @param fallback String - returned when value is not a non-empty String
' @return String - never invalid, never non-String
function WireErrorText(value as Object, fallback as String) as String
    if value <> invalid and type(value) = "roString" then
        text = value.Trim()
        if text <> "" then return text
    end if
    return fallback
end function

' ===========================================
' ROKU-039 REFRESH-FAILURE TRIAGE LEAVES
' ===========================================

' The revocation-verdict law (finding roku-039): only an explicit auth
' rejection of the refresh token itself — a 401 or 403 answered by
' /auth/refresh — proves the stored credentials dead. A 429 throttle,
' a 5xx server failure and the transport-blip class (code < 200,
' including the 0 no-response case) carry NO verdict on the token and
' must never wipe it: the ui/console cross-client law keeps the session
' on throttled/5xx refreshes, because a TV cannot easily re-type
' credentials. Pinned headless by TestRefreshRevocationClearsCreds /
' TestRefreshTransientKeepsCreds.
' @param code Integer - transport code of the failed refresh attempt
' @return Boolean - true only for the two verdict codes
function IsRefreshRevocationCode(code as Integer) as Boolean
    return code = 401 or code = 403
end function

' Consecutive-transient-failure backoff ladder in ms, 1-based on the
' failure count: rung 1 waits 2000ms, then 5000, 15000, 60000; counts
' past the table ride the 60000ms ceiling. Capped so a long outage
' cannot grow the window unboundedly, and bounded so a TV behind a
' flaky router still retries well inside a user's patience. Pinned by
' TestRefreshTriageLeaves so prose and table cannot drift apart
' (SyncPlayBackoffMs's zero-based-ladder lesson, applied 1-based here:
' this function is fed the failure COUNT, not an index).
' @param failures Integer - consecutive transient refresh failures
' @return Integer - the wait window in ms before the next attempt
function RefreshBackoffMs(failures as Integer) as Integer
    if failures <= 0 then return 0
    delays = [2000, 5000, 15000, 60000]
    if failures <= delays.Count() then return delays[failures - 1]
    return 60000
end function

' Clock leaf for the backoff window. roDateTime.AsSeconds() is the
' documented epoch-seconds API and the brs headless interpreter
' implements it (ContentIdGuard's CacheNowSeconds precedent); the old
' SinceEpochTime idiom throws unimplemented there. The 1000& literal
' keeps seconds*1000 out of 32-bit overflow (NowMs's law).
' @return LongInteger - wall-clock epoch milliseconds
function RefreshClockMs() as LongInteger
    dt = CreateObject("roDateTime")
    return (dt.AsSeconds() * 1000&) + dt.GetMilliseconds()
end function

' ===========================================
' [S-roku-062 / roku-071] TRANSPORT THROTTLE LAW (429 / Retry-After)
' ===========================================

' The window an answered 429's Retry-After directive arms, in ms. The
' finding (roku-071): server throttling arrived as a plain !ok envelope
' with no header read anywhere in the transport, so every scene on a
' !ok-retry path hammered the limiter (blind retry storms worsen the
' episode). Three arms, PURE and headless-pinnable:
'   - absent/empty directive -> 0: the server said nothing about
'     waiting, behavior stays byte-identical to today. This is the
'     downloads quota case (structured {error,downloadsRemaining,
'     resetTimeUtc} body, no directive) - the special case the plan
'     pins as UNAFFECTED.
'   - delta-seconds (all-digit string, or a non-negative integer as
'     the headless harness hands it) -> seconds * 1000 capped at the
'     60000ms ceiling: a hostile Retry-After: 99999 buys 60s, never a
'     frozen TV (RefreshBackoffMs's ceiling law, estate cap precedent).
'     0 means "retry now" and arms nothing.
'   - any other non-empty value (the RFC's HTTP-date form, a negative
'     number, a non-scalar) -> the 5000ms default: the server DID
'     issue a wait directive the client cannot read precisely; a
'     bounded conservative wait honors its intent without trusting the
'     value, and the bound keeps junk from freezing the client.
' @param value Object - raw header member (invalid when never sent;
'        typed Object because a firmware header value is not vouched)
' @return Integer - 0 (no directive) or 1..60000 ms to hold the lane
function RetryAfterWindowMs(value as Object) as Integer
    if value = invalid then return 0
    t = type(value)
    ' The full integer-spelling pair set (Utilities.brs IsNumericFamily
    ' precedent): device answers "roInt"/"roInteger", the brs harness
    ' answers "Integer".
    if t = "Integer" or t = "roInt" or t = "roInteger" or t = "LongInteger" or t = "roLongInteger" or t = "LongInt" or t = "roLongInt" then
        ' Int() unboxes (Utilities.brs:1800 precedent): a primitive lifted
        ' through an `as Object` parameter compares non-primitive directly
        ' in brs (measured: 'Attempting to compare non-primitive values'),
        ' while Int of the same value answers a real Integer.
        secs = Int(value)
        if secs < 0 then return 5000
        if secs > 60 then secs = 60
        return secs * 1000
    end if
    text = ""
    if t = "roString" or t = "String" then
        text = value.Trim()
    else
        ' AA / list / boolean / float: not a delta-seconds spelling the
        ' client can vouch for - the bounded default arm.
        return 5000
    end if
    if text = "" then return 0
    ' The delta arm is ALL digits. Val() stops at the first non-digit,
    ' so a partial parse would read "30s" as 30 and, worse, an
    ' HTTP-date "Wed, 21 Oct ..." as 0 - an instant-unthrottle reading
    ' of a directive that says wait. Scan before trusting.
    allDigits = true
    for i = 1 to Len(text)
        c = Asc(Mid(text, i, 1))
        if c < 48 or c > 57 then
            allDigits = false
            exit for
        end if
    end for
    if not allDigits then return 5000
    secs = Val(text)
    if secs > 60 then secs = 60
    return secs * 1000
end function

' ===========================================
' [S-roku-003 / phlix-roku-003] RUNG MINI-MASTER DERIVATION (old-server arm)
' ===========================================

' Name the mini-master index that sits BESIDE a variant's bare rung playlist,
' PATH-SCOPED. Server law (phlix-server TranscodeManager::getJobVariants):
' every playable rung carries `url` (its bare media playlist
' "/hls/{job}/media_v{id}.m3u8") and `playlist_url` (its mini-master index
' "/hls/{job}/media_v{id}_master.m3u8"), and multi-audio rungs are encoded
' `-an` — video-only — so audio is announced ONLY by the index's
' EXT-X-MEDIA group. Loading the bare rung at a pinned quality therefore
' plays silent. A server that advertises the index must be obeyed VERBATIM
' (parseVariants does); this helper exists only for a server predating the
' advertisement, where the writer still emits the file
' (writeVodPlaylists "always emits" it, and a missing playlist self-heals on
' a client's first request via HlsController -> ensurePlaylistRegenerated).
'
' PATH-SCOPED is the whole law and the reason the 2026-11-06 incident cannot
' recur: the surgery happens LEFT of the first "?", and the signed query
' rides byte-identical. The 2026-11-06 failure appended "_master.m3u8" AFTER
' "?sig=" and 404'd every pinned-quality pick; the signature is minted per
' "/hls/{job}" prefix (TranscodeController::signVariantUrls), so a sibling
' file in the same directory validates with the same signature.
'
' PURE, and it derives nothing it cannot vouch for: an empty url, a path
' that does not end ".m3u8", or one that already names an index answers ""
' and the caller keeps the bare url.
' @param url String - the variant's (signed) bare rung playlist url
' @return String - the mini-master index url, or "" when not derivable
function DeriveRungMiniMasterUrl(url as String) as String
    if url = "" then return ""
    ' Split at the FIRST "?": the query from there on is carried verbatim and
    ' is never edited — that edit is exactly the 2026-11-06 incident.
    q = InStr(1, url, "?")
    path = url
    query = ""
    if q > 0 then
        path = Left(url, q - 1)
        query = Mid(url, q)
    end if
    ' ".m3u8" is 5 chars; a shorter path cannot end with it.
    if Len(path) < 5 then return ""
    if Right(LCase(path), 5) <> ".m3u8" then return ""
    ' Already an index (a drifted/advertising server): never double-derive.
    if Right(LCase(path), 12) = "_master.m3u8" then return ""
    return Left(path, Len(path) - 5) + "_master.m3u8" + query
end function

function ApiClient(baseUrl as String) as Object
    obj = {
        baseUrl: baseUrl
        token: ""
        refreshToken: ""
        sessionId: ""
        deviceId: ""
        deviceName: "Roku"
        deviceType: "roku"
        ' M-ROKU-11: declared shape; the factory tail overwrites it with
        ' roAppInfo.GetVersion() (stamped manifest version). Never a literal
        ' release number - CHECK42 bans that.
        clientVersion: "unknown"
        user: invalid
        ' M-ROKU-04: outcome of the last restoreSession() call - one of
        ' authenticated | no_session | session_invalid | server_error |
        ' <transport bucket>. Read by ApiTask's checkAuth branches and
        ' surfaced verbatim as result.error to the boot handler's ladder.
        restoreReason: ""

        ' ROKU-039 refresh-triage state (per-client, not persisted): the
        ' verdict code of the last refresh attempt (0 = none made, e.g. a
        ' backoff-skipped cycle), the consecutive transient-failure count
        ' driving the ladder, and the ms deadline before which no new
        ' refresh attempt is issued.
        lastRefreshCode: 0
        transientRefreshFailures: 0
        refreshBackoffUntilMs: 0

        ' [S-roku-062 / roku-071] transport throttle law state: per-path
        ' Retry-After hold windows, path -> { until: LongInteger ms
        ' deadline, env: the held 429 envelope replayed while the window
        ' is open }. Per-client, not persisted - the same custody class
        ' as the refresh ladder above (a new client starts unthrottled;
        ' the server re-pronounces on the next dial if it still says no).
        throttle: {}

        ' Set authentication (access) token
        setToken: function(token as String) as Void
            m.token = token
            if token <> "" then
                GetStorage().set("auth_token", token)
            else
                GetStorage().delete("auth_token")
            end if
        end function

        ' Set refresh token
        setRefreshToken: function(refreshToken as String) as Void
            m.refreshToken = refreshToken
            if refreshToken <> "" then
                GetStorage().set("refresh_token", refreshToken)
            else
                GetStorage().delete("refresh_token")
            end if
        end function

        ' Set session ID
        setSession: function(sessionId as String) as Void
            m.sessionId = sessionId
            if sessionId <> "" then
                GetStorage().set("session_id", sessionId)
            else
                GetStorage().delete("session_id")
            end if
        end function

        ' Restore session from storage and validate via GET /auth/me.
        ' M-ROKU-04: records WHY a restore failed in m.restoreReason - one of
        ' authenticated | no_session | session_invalid | server_error |
        ' <transport bucket from ClassifyUrlFailure> - so the boot handler can
        ' route each outcome to its honest surface instead of reading the
        ' absence of a user as "the network is broken" (the pre-fix contract:
        ' restoreSession returned false and PhlixApp guessed "Connection
        ' Error. Unable to reach server." for the NEVER-LOGGED-IN first run).
        ' A transport failure PRESERVES stored credentials: the server never
        ' proved them dead, and wiping them turned a router blip into a forced
        ' re-login behind the fake network error.
        ' R-ROKU-24 (folds in the keep-on-server_error policy that the
        ' M-ROKU-04 r2 disclosure named as a CANDIDATE follow-up - folded
        ' here, openly, by the lane whose ask it is): "server_error" never
        ' pronounces on THIS token. A 2xx /auth/me with no user payload is a
        ' server SHAPE failure; a non-401/403 answered failure (the 5xx
        ' class, or an envelope the transport layer could not even
        ' classify) is the server admitting IT is broken. Neither is the
        ' server proving the credentials dead, so those arms PRESERVE the
        ' stored credentials - exactly the transport-arm law above, one
        ' step further along the same principle. The wipe tail below is now
        ' reached by the two VERDICT arms only: "session_invalid" (401/403
        ' is the single answer that says THIS token is dead) and
        ' "no_session" (clears partial-state leftovers, as it always did).
        ' Cross-host safety is not this function's burden: PersistAndGo's
        ' write-site custody wipe (CHECK53) already guarantees preserved
        ' credentials can never ride to a server the user has not
        ' authenticated against. Shape pinned by CHECK68.
        restoreSession: function() as Boolean
            token = GetStorage().get("auth_token")
            refreshToken = GetStorage().get("refresh_token")
            sessionId = GetStorage().get("session_id")

            if token <> invalid and token <> "" then
                m.token = token
                if refreshToken <> invalid and refreshToken <> "" then m.refreshToken = refreshToken
                if sessionId <> invalid and sessionId <> "" then m.sessionId = sessionId

                ' Validate token with server. ENVELOPE LAW: canonical
                ' /auth/me payload is {user}, riding at .data of the
                ' transport envelope returned by request() (since 2c119f9).
                env = m.request("GET", "/auth/me", invalid)
                ' M-ROKU-11 (M-ROKU-11 CHECK44 cure): env.error is wire/transport
                ' text; IsTransportReason takes `as String`, so a hostile
                ' non-String would raise on the parameter sink before its body
                ' ever ran. Type-guard once, reuse the String below.
                transportReason = WireErrorText(env.error, "")
                if env <> invalid and env.ok then
                    payload = UnwrapApiEnvelope(env)
                    ' [review roku__exploiter MJ-5] payload is ANY ParseJSON
                    ' output — a hostile top-level `[]` dot-accessed raises on
                    ' the ApiTask thread. AA-gate the lift; m.user must be an
                    ' AA too, because consumers read m.user.email (CHECK43
                    ' idiom, applied to the auth path).
                    if type(payload) = "roAssociativeArray" and type(payload.user) = "roAssociativeArray" then
                        m.user = payload.user
                        m.restoreReason = "authenticated"
                        return true
                    end if
                    ' A healthy response with no user payload is a server
                    ' shape failure, not an expired session. R-ROKU-24: a
                    ' shape failure is no verdict on this token - keep the
                    ' credentials and report the honest bucket.
                    m.restoreReason = "server_error"
                    return false
                else if env <> invalid and env.ok = false and IsTransportReason(transportReason) then
                    ' The server never answered. Keep the credentials; the
                    ' boot retry surface can restore them when it wakes up.
                    m.restoreReason = transportReason
                    return false
                else if env <> invalid and (env.status = 401 or env.status = 403) then
                    ' Server answered and rejected THIS token - it is dead.
                    ' The one verdict arm: falls through to the wipe below.
                    m.restoreReason = "session_invalid"
                else
                    ' R-ROKU-24: an answered failure with no token verdict
                    ' (the 5xx class, or an env this layer cannot classify)
                    ' means the SERVER is broken, not the session on trial -
                    ' keep the credentials and report the honest bucket.
                    m.restoreReason = "server_error"
                    return false
                end if
            else
                ' Never logged in on this install (or explicitly logged out).
                ' Not an error condition at all - the login screen is the
                ' answer, not a network accusation.
                m.restoreReason = "no_session"
            end if

            ' Wipe tail: reached by the VERDICT arms only - "session_invalid"
            ' (the server answered 401/403: this token is dead) and
            ' "no_session" (partial-state leftovers). Every keep arm above
            ' has already returned (CHECK68 pins both directions).
            m.setToken("")
            m.setRefreshToken("")
            m.setSession("")
            return false
        end function

        ' ---------------------------------------------------------------------
        ' Low-level transport. Issues one HTTP request and returns the parsed
        ' JSON body plus the response code so callers (and the refresh wrapper)
        ' can react to 401s.
        '
        ' Uses roUrlTransfer async (AsyncGetToString / AsyncPostFromString) with
        ' a message port so we can read roUrlEvent.GetResponseCode() — the
        ' synchronous GetToString/PostFromString API does NOT expose the HTTP
        ' status code, which is required for refresh-on-401. We wait on the port
        ' (bounded by SetTimeout) which is safe here because all API calls in
        ' this client are invoked off the render thread by the managers/tasks.
        ' @return Object - { code: Integer, json: Object|invalid }
        ' ---------------------------------------------------------------------
        sendRaw: function(method as String, path as String, body as Object) as Object
            url = m.baseUrl + "/api/v1" + path

            port = CreateObject("roMessagePort")
            http = CreateObject("roUrlTransfer")
            http.SetPort(port)
            http.SetUrl(url)
            http.RetainBodyOnError(true)
            http.SetTimeout(30000)
            http.EnableEncodings(true)
            ' M-ROKU-15 credential custody (review roku__exploiter M4): the
            ' firmware's DEFAULT auto-follow can walk this Bearer-carrying
            ' request to a host the user never chose. Redirects are OURS to
            ' adjudicate - EnableRedirects(false) here, manual same-origin
            ' hop validation below, every refusal loud through the
            ' redirect_refused bucket.
            http.EnableRedirects(false)

            ' Standard headers
            http.AddHeader("Content-Type", "application/json")
            http.AddHeader("X-Phlix-Device-ID", m.deviceId)
            http.AddHeader("X-Phlix-Device-Name", m.deviceName)
            http.AddHeader("X-Phlix-Device-Type", m.deviceType)
            ' M-ROKU-11: channel version (roAppInfo.GetVersion(), i.e. the
            ' stamped manifest major.minor.build) so support can see WHICH
            ' build a retail device runs. Header additivity is wire-safe;
            ' zero new wire codes. CHECK42 pins all three send sites.
            http.AddHeader("X-Phlix-Client-Version", m.clientVersion)

            if m.token <> "" then
                http.AddHeader("Authorization", "Bearer " + m.token)
            end if

            if m.sessionId <> "" then
                http.AddHeader("X-Phlix-Session-ID", m.sessionId)
            end if

            ' TLS on https origins. Set unconditionally now: the redirect
            ' custody law can UPGRADE an http hop to https mid-flight, and a
            ' certificate context on a plain transfer is inert, so the SAFE
            ' default is the one that is always armed.
            http.SetCertificatesFile("common:/certs/ca-bundle.crt")
            http.InitClientCertificates()

            result = { code: 0, json: invalid, started: false }
            currentUrl = url
            hop = 0
            while true
                http.SetUrl(currentUrl)

                ' Issue the correct HTTP verb. GET (or any verb with no body)
                ' reads; verbs carrying a body POST/PUT/PATCH/DELETE the JSON
                ' payload.
                started = false
                if method = "GET" then
                    started = http.AsyncGetToString()
                else
                    http.SetRequest(method)
                    if body <> invalid then
                        started = http.AsyncPostFromString(FormatJSON(body))
                    else
                        started = http.AsyncGetToString()
                    end if
                end if
                result.started = started
                if not started then
                    return result
                end if

                ' Block on the response, bounded to 35s (just above the 30s
                ' transfer timeout) so a lost/never-fired event can't hang the
                ' caller forever.
                event = wait(35000, port)
                if type(event) <> "roUrlEvent" then
                    ' Timed out / no event - cancel the transfer.
                    http.AsyncCancel()
                    result.fail = "Timed out waiting for response"
                    return result
                end if

                code = event.GetResponseCode()
                if code >= 300 and code < 400 then
                    ' ---- M-ROKU-15 custody verdict on the 3xx ----
                    ' A bare 3xx can only surface here now (redirects are
                    ' disabled); the target is adjudicated by the pure leaf
                    ' law and NOTHING re-sends unless it is safe.
                    location = invalid
                    headers = event.GetResponseHeaders()
                    if headers <> invalid then
                        if headers.DoesExist("Location") then
                            location = headers.Location
                        else if headers.DoesExist("location") then
                            location = headers.location
                        end if
                    end if
                    target = ResolveRedirectTarget(currentUrl, location)
                    if target = "" then
                        result.fail = "redirect refused (malformed Location)"
                        return result
                    end if
                    if not IsCredentialSafeRedirectHop(currentUrl, target) then
                        result.fail = "redirect refused (custody law: target is not the same origin)"
                        return result
                    end if
                    if hop >= RedirectHopLimit() then
                        result.fail = "redirect refused (hop limit reached)"
                        return result
                    end if
                    hop = hop + 1
                    currentUrl = target
                else
                    result.code = code
                    if result.code < 200 then
                        ' M-ROKU-04: transport failure - carry curl's reason so
                        ' the caller can classify DNS vs refused vs TLS vs
                        ' timeout instead of guessing from a started flag.
                        reason = event.GetFailureReason()
                        if reason <> invalid then result.fail = reason
                    end if
                    ' [S-roku-062 / roku-071] TRANSPORT THROTTLE LAW, header
                    ' half: an answered 429 lifts its Retry-After directive
                    ' onto the raw result so request()'s generic !ok path can
                    ' honor it. Case-tolerant like the Location read above;
                    ' hyphenated keys ride index syntax (a dot member cannot
                    ' name a hyphen). The value stays RAW here - the
                    ' delta-seconds/HTTP-date judgement belongs to the pure
                    ' RetryAfterWindowMs leaf, not to this wire layer.
                    if code = 429 then
                        throttleHeaders = event.GetResponseHeaders()
                        if throttleHeaders <> invalid then
                            if throttleHeaders.DoesExist("Retry-After") then
                                result.retryAfter = throttleHeaders["Retry-After"]
                            else if throttleHeaders.DoesExist("retry-after") then
                                result.retryAfter = throttleHeaders["retry-after"]
                            end if
                        end if
                    end if
                    ' RT-034 (review roku__exploiter #8): body-size gate ahead of
                    ' ParseJSON - the Content-Length arm can refuse before the
                    ' string copy; the Len() arm catches chunked/lying headers
                    ' after it. Oversized lands as a parse failure with a named
                    ' raw fail text (the redirect-refused literal family - no
                    ' new wire codes, no new catalog keys; every caller already
                    ' treats an unset result.json as an error).
                    if ResponseBodyExceedsCap(event.GetContentLength(), -1) then
                        result.fail = "response body exceeds cap (advertised)"
                        return result
                    end if
                    responseString = event.GetString()
                    if responseString <> invalid and responseString <> "" then
                        if ResponseBodyExceedsCap(-1, Len(responseString)) then
                            result.fail = "response body exceeds cap"
                            return result
                        end if
                        result.json = ParseJSON(responseString)
                    end if
                    return result
                end if
            end while

            ' Fail-closed: every custody arm returns or re-hops, so this is
            ' unreachable under the law - a fall-out must still surface the
            ' honest zero-code result, never an undefined return.
            return result
        end function

        ' Attempt to refresh the access token using the stored refresh token.
        ' Returns true on success (new access_token stored).
        ' ROKU-039: the verdict of a FAILED attempt rides m.lastRefreshCode
        ' (401/403 = revocation; 429/5xx = answered-but-no-verdict; 0/<200 =
        ' transport). A transient failure also arms the backoff window and
        ' request() must NOT wipe creds on it. m.lastRefreshCode is zeroed at
        ' entry so a backoff-skipped cycle can never inherit an older
        ' verdict: no attempt, no verdict, no wipe.
        refreshAccessToken: function() as Boolean
            if m.refreshToken = "" then return false
            m.lastRefreshCode = 0

            ' Backoff window from the last transient failure: skip the call
            ' entirely so a throttle episode is not met with a retry storm.
            if RefreshClockMs() < m.refreshBackoffUntilMs then return false

            raw = m.sendRaw("POST", "/auth/refresh", { refresh_token: m.refreshToken })
            m.lastRefreshCode = raw.code
            ' [review roku__exploiter/secnet MJ-5a] raw.json is ANY ParseJSON
            ' output: a hostile `[]` answer is an roArray and dot-accessing it
            ' raises a Type mismatch that kills the ApiTask thread every
            ' auto-refresh 401-retry rides. Type-gate the body, and gate the
            ' token lifts to roString so a numeric token can never coerce
            ' through padded str() form into custody (CHECK43's law, applied
            ' to the auth path it never scanned). ROKU-039 adds the sanctioned
            ' dual-spelling arm (the Utilities.brs "String" or "roString"
            ' idiom): the device answers "roString", the brs headless
            ' interpreter answers "String" (probe-measured divergence), so the
            ' single spelling made this adoption branch unexecutable off
            ' device — the whole ROKU-039 law could never be pinned headless.
            ' Device behavior is byte-unchanged: "String" never matches there.
            if type(raw.json) = "roAssociativeArray" and (type(raw.json.access_token) = "roString" or type(raw.json.access_token) = "String") then
                m.setToken(raw.json.access_token)
                if type(raw.json.refresh_token) = "roString" or type(raw.json.refresh_token) = "String" then
                    m.setRefreshToken(raw.json.refresh_token)
                end if
                ' The ladder paid off: reset the transient bookkeeping.
                m.transientRefreshFailures = 0
                m.refreshBackoffUntilMs = 0
                return true
            end if

            ' ROKU-039 triage: only 401/403 is a verdict on this token.
            ' Anything else is transient (throttle/server/transport) — count
            ' it and arm the next rung of the ladder.
            if not IsRefreshRevocationCode(raw.code) then
                m.transientRefreshFailures = m.transientRefreshFailures + 1
                m.refreshBackoffUntilMs = RefreshClockMs() + RefreshBackoffMs(m.transientRefreshFailures)
            end if

            return false
        end function

        ' High-level request. Sends the request and, on a 401 with a refresh
        ' token available, refreshes the access token and retries once. A
        ' failed refresh clears the tokens ONLY on an explicit revocation
        ' verdict (401/403 answered by /auth/refresh — ROKU-039): a 429, a
        ' 5xx or a transport blip carries no verdict on the stored token, so
        ' creds are kept and the refresh path backs off (RefreshBackoffMs
        ' ladder). Returns a structured result:
        ' { status: Integer, ok: Boolean, data: Object, error: String }
        ' ok is true when status is 200-299. Transport failures produce
        ' ok=false, status=0, and a non-empty error string.
        ' ENVELOPE LAW (top of this file + docs/api-envelope.md): the server
        ' payload is at .data - unwrap with UnwrapApiEnvelope() and check .ok;
        ' NEVER read server keys (libraries/item/servers/...) off this result.
        ' [S-roku-062 / roku-071] TRANSPORT THROTTLE LAW (see
        ' RetryAfterWindowMs): an answered 429 carrying a Retry-After
        ' directive arms a per-path hold window; dial attempts inside the
        ' window are answered from the held envelope WITHOUT touching the
        ' wire (schedule-then-drop), pinning the blind retry storm the
        ' finding names. A 429 without the directive arms nothing.
        request: function(method as String, path as String, body as Object) as Object
            ' [S-roku-062 / roku-071] throttle door: inside an armed
            ' Retry-After window for THIS path, do not dial at all - hand
            ' back the server's own last 429 answer, held verbatim, so
            ' every structural branch a live 429 could drive still drives
            ' it (QuickConnectPollDecision's rate_limited "retry", the
            ' quota arms reading data.code, the http_429 bucket). The storm
            ' this kills is the !ok-retry scene hammering the limiter
            ' mid-episode; the wait length is the server's directive,
            ' capped by RetryAfterWindowMs. Expired entries evict on touch.
            held = m.throttle[path]
            if held <> invalid then
                if RefreshClockMs() < held.until then return held.env
                m.throttle.Delete(path)
            end if

            raw = m.sendRaw(method, path, body)

            ' Refresh-on-401-once: do not retry the refresh endpoint itself.
            if raw.code = 401 and m.refreshToken <> "" and path <> "/auth/refresh" then
                if m.refreshAccessToken() then
                    raw = m.sendRaw(method, path, body)
                else if IsRefreshRevocationCode(m.lastRefreshCode) then
                    ' ROKU-039: the server ANSWERED the refresh and rejected
                    ' this token (401/403) — the only verdict that proves the
                    ' credentials dead. Clear them and force re-auth.
                    m.setToken("")
                    m.setRefreshToken("")
                    m.transientRefreshFailures = 0
                    m.refreshBackoffUntilMs = 0
                end if
                ' Every other failure (429/5xx/transport, or a backoff-skipped
                ' cycle with no attempt) keeps the credentials: the server
                ' never pronounced on them, and wiping turned a router blip
                ' into a forced re-login on a TV that cannot easily type them.
            end if

            status = raw.code
            ok = (status >= 200 and status <= 299)
            data = raw.json
            error = ""

            ' M-ROKU-04: transport failure (no HTTP response at all) maps to
            ' an honest reason bucket via the failure text roUrlEvent carried.
            ' The pre-fix guesswork ("started" only says the async call fired,
            ' so a DNS failure was labelled "timeout" and everything else
            ' "connect") is exactly the misattribution class this cure kills.
            if status < 200 then
                ok = false
                error = ClassifyUrlFailure(raw.fail, raw.started)
            end if

            if status >= 400 then
                if data <> invalid and data.DoesExist("error") then
                    ' M-ROKU-11 (M-ROKU-11 CHECK44 cure): {error:<non-String>}
                    ' is a contract violation; degrade to the http_ bucket
                    ' like a missing error instead of lifting raw text.
                    error = WireErrorText(data.error, "http_" + str(status).trim())
                else
                    error = "http_" + str(status).trim()
                end if
            end if

            env = {
                status: status,
                ok: ok,
                data: data,
                error: error
            }

            ' [S-roku-062 / roku-071] throttle arm: a 429 that carries a
            ' Retry-After directive schedules the per-path hold window with
            ' THIS envelope (the server's own answer, replayed by the door
            ' while the window is open). A 429 WITHOUT the directive - the
            ' downloads quota case, structured {error,downloadsRemaining,
            ' resetTimeUtc} body and no header - arms nothing: that special
            ' case stays byte-identical, dial-for-dial, by design.
            if status = 429 then
                windowMs = RetryAfterWindowMs(raw.retryAfter)
                if windowMs > 0 then
                    m.throttle[path] = { until: RefreshClockMs() + windowMs, env: env }
                end if
            end if

            return env
        end function

        ' ---------------------------------------------------------------------
        ' Authentication
        ' ---------------------------------------------------------------------

        ' POST /auth/login -> TRANSPORT ENVELOPE {status,ok,data,error}, the
        ' same contract as request() (enforced because login must ride
        ' sendRawWithDeviceId for the X-Device-Id header and that raw helper
        ' returns bare {code,json} - wrapped into the envelope here).
        ' .data on success = {access_token, refresh_token, token_type,
        ' expires_in, user} (server AuthManager::createAuthResponse and the
        ' hub's AuthController - note: NO "success" key exists; the HTTP
        ' status is the verdict). .data on failure = {error[,code]}; the
        ' message is also lifted to envelope .error. Tokens + m.user are
        ' persisted internally on success.
        login: function(username as String, password as String) as Object
            body = {
                username: username
                password: password
            }
            ' Server accepts email login too; mirror phlix-ui by sending email
            ' when the identifier looks like an address.
            if Instr(1, username, "@") > 0 then body.email = username

            ' Bind the token to this device (optional server-side).
            raw = m.sendRawWithDeviceId("POST", "/auth/login", body)
            status = raw.code
            ok = (status >= 200 and status <= 299)
            payload = raw.json
            error = ""

            ' M-ROKU-04: status<200 means no HTTP response at all - classify
            ' the true cause (dns/refused/tls/timeout/unreachable/bad_url/
            ' redirect_refused)
            ' through the shared bucket law instead of the old coarse
            ' "connect" label that fed the fake-network misattribution.
            if status < 200 then
                error = ClassifyUrlFailure(raw.fail, raw.started)
            else if status >= 400 then
                if type(payload) = "roAssociativeArray" and payload.DoesExist("error") then
                    ' M-ROKU-11 (M-ROKU-11 CHECK44 cure): type-safe lift, as
                    ' in sendRaw — a non-String error degrades to the bucket.
                    error = WireErrorText(payload.error, "http_" + str(status).trim())
                else
                    error = "http_" + str(status).trim()
                end if
            end if

            if ok and type(payload) = "roAssociativeArray" and type(payload.access_token) = "roString" then
                ' [review roku__exploiter/secnet MJ-5b] the token lifts ride
                ' into `as String` custody setters: a numeric token would
                ' coerce through padded str() form, an AA/List payload raises
                ' the Type mismatch on the ApiTask thread. Gate each value to
                ' the type its setter demands (CHECK43's wire-bound-String
                ' law); m.user is kept an AA-or-invalid for its consumers.
                m.setToken(payload.access_token)
                if type(payload.refresh_token) = "roString" then
                    m.setRefreshToken(payload.refresh_token)
                end if
                m.user = invalid
                if type(payload.user) = "roAssociativeArray" then
                    m.user = payload.user
                end if
            end if

            return { status: status, ok: ok, data: payload, error: error }
        end function

        ' -----------------------------------------------------------------
        ' [S-roku-09 phlix-roku-011] Quick Connect (pair-by-code) transport.
        ' Three public endpoints (QuickConnectController.php); all ride the
        ' plain request() envelope {status,ok,data,error} — no X-Device-Id
        ' custody is needed (the token exchange binds the session, not the
        ' pairing). Shape judgement (code/secret/accessToken) lives in
        ' source/lib/QuickConnectLaws.brs and is exercised by the caller;
        ' these methods stay honest transport.
        ' -----------------------------------------------------------------

        ' POST /auth/quick-connect/initiate — bodyless. 200 payload is the
        ' camelCase {code, secret, expiresIn}; the secret is returned ONCE
        ' to this device and never rides the status poll.
        quickConnectInitiate: function() as Object
            return m.request("POST", "/auth/quick-connect/initiate", invalid)
        end function

        ' GET /auth/quick-connect/{code}/status — 200 {state:
        ' pending|approved|denied|expired}; unknown/expired/spent collapses
        ' to 404 pairing_not_found; the limiter answers 429. The code is
        ' path-segment UrlEncode'd (RT-093 law — the caller's shape guard
        ' already refuses non-mintable codes before the request is built).
        quickConnectStatus: function(code as String) as Object
            return m.request("GET", "/auth/quick-connect/" + UrlEncode(code) + "/status", invalid)
        end function

        ' POST /auth/quick-connect/{code}/token — body {secret}. ONE-SHOT:
        ' the server deletes the pairing row on success; a replay, a wrong
        ' secret or a lapsed window all collapse to 404 pairing_not_found.
        ' 200 is the camelCase contract {accessToken, refreshToken,
        ' tokenType, expiresIn, profileId, user, serverUrl} and — like
        ' login() — the tokens and user are persisted HERE on success, so
        ' no caller can half-store a session. serverUrl '' means "keep the
        ' address already in use"; the TV never re-bases on it.
        quickConnectToken: function(code as String, secret as String) as Object
            env = m.request("POST", "/auth/quick-connect/" + UrlEncode(code) + "/token", { secret: secret })
            if env.ok and type(env.data) = "roAssociativeArray" then
                ' Same MJ-5b type-gate law as login(): only roString values
                ' ride the `as String` custody setters; m.user stays an
                ' AA-or-invalid for its consumers.
                if type(env.data.accessToken) = "roString" then
                    m.setToken(env.data.accessToken)
                end if
                if type(env.data.refreshToken) = "roString" then
                    m.setRefreshToken(env.data.refreshToken)
                end if
                m.user = invalid
                if type(env.data.user) = "roAssociativeArray" then
                    m.user = env.data.user
                end if
            end if
            return env
        end function

        ' Variant of sendRaw that also sends X-Device-Id (used on login so the
        ' server can bind the issued token to this device).
        sendRawWithDeviceId: function(method as String, path as String, body as Object) as Object
            url = m.baseUrl + "/api/v1" + path

            port = CreateObject("roMessagePort")
            http = CreateObject("roUrlTransfer")
            http.SetPort(port)
            http.SetUrl(url)
            http.RetainBodyOnError(true)
            http.SetTimeout(30000)
            http.EnableEncodings(true)
            ' M-ROKU-15 credential custody: THIS is the login transfer — the
            ' one POST whose body is the account password in plaintext JSON.
            ' A firmware auto-follow could deliver it to a host the user
            ' never chose. Same manual-hop law as sendRaw (see there).
            http.EnableRedirects(false)

            http.AddHeader("Content-Type", "application/json")
            http.AddHeader("X-Phlix-Device-ID", m.deviceId)
            http.AddHeader("X-Phlix-Device-Name", m.deviceName)
            http.AddHeader("X-Phlix-Device-Type", m.deviceType)
            http.AddHeader("X-Device-Id", m.deviceId)
            http.AddHeader("X-Phlix-Client-Version", m.clientVersion)

            ' TLS context armed unconditionally — see sendRaw (a custody-
            ' approved http->https upgrade hop re-issues on THIS object).
            http.SetCertificatesFile("common:/certs/ca-bundle.crt")
            http.InitClientCertificates()

            result = { code: 0, json: invalid, started: false }
            currentUrl = url
            hop = 0
            while true
                http.SetUrl(currentUrl)

                started = false
                if body <> invalid then
                    http.SetRequest(method)
                    started = http.AsyncPostFromString(FormatJSON(body))
                else
                    started = http.AsyncGetToString()
                end if
                result.started = started

                if not started then return result

                event = wait(35000, port)
                if type(event) <> "roUrlEvent" then
                    http.AsyncCancel()
                    result.fail = "Timed out waiting for response"
                    return result
                end if

                code = event.GetResponseCode()
                if code >= 300 and code < 400 then
                    ' ---- M-ROKU-15 custody verdict on the 3xx ----
                    location = invalid
                    headers = event.GetResponseHeaders()
                    if headers <> invalid then
                        if headers.DoesExist("Location") then
                            location = headers.Location
                        else if headers.DoesExist("location") then
                            location = headers.location
                        end if
                    end if
                    target = ResolveRedirectTarget(currentUrl, location)
                    if target = "" then
                        result.fail = "redirect refused (malformed Location)"
                        return result
                    end if
                    if not IsCredentialSafeRedirectHop(currentUrl, target) then
                        result.fail = "redirect refused (custody law: target is not the same origin)"
                        return result
                    end if
                    if hop >= RedirectHopLimit() then
                        result.fail = "redirect refused (hop limit reached)"
                        return result
                    end if
                    hop = hop + 1
                    currentUrl = target
                else
                    result.code = code
                    if result.code < 200 then
                        ' M-ROKU-04: same failure-text capture as sendRaw (see
                        ' ClassifyUrlFailure in Utilities.brs).
                        reason = event.GetFailureReason()
                        if reason <> invalid then result.fail = reason
                    end if
                    ' RT-034 (review roku__exploiter #8): body-size gate ahead of
                    ' ParseJSON - the Content-Length arm can refuse before the
                    ' string copy; the Len() arm catches chunked/lying headers
                    ' after it. Oversized lands as a parse failure with a named
                    ' raw fail text (the redirect-refused literal family - no
                    ' new wire codes, no new catalog keys; every caller already
                    ' treats an unset result.json as an error).
                    if ResponseBodyExceedsCap(event.GetContentLength(), -1) then
                        result.fail = "response body exceeds cap (advertised)"
                        return result
                    end if
                    responseString = event.GetString()
                    if responseString <> invalid and responseString <> "" then
                        if ResponseBodyExceedsCap(-1, Len(responseString)) then
                            result.fail = "response body exceeds cap"
                            return result
                        end if
                        result.json = ParseJSON(responseString)
                    end if
                    return result
                end if
            end while

            ' Fail-closed: every custody arm returns or re-hops, so this is
            ' unreachable under the law - a fall-out must still surface the
            ' honest zero-code result, never an undefined return.
            return result
        end function

        ' DELETE /sessions/{id} then clear all local credentials.
        logout: function() as Void
            if m.sessionId <> "" then
                m.request("DELETE", "/sessions/" + UrlEncode(m.sessionId), invalid)
            end if
            m.setToken("")
            m.setRefreshToken("")
            m.setSession("")
            m.user = invalid
        end function

        ' ---------------------------------------------------------------------
        ' Session management
        ' ---------------------------------------------------------------------

        ' DELETE /sessions/{id} ; ends the session WITHOUT clearing
        ' auth credentials (distinct from logout). Clears the local session id.
        ' Returns the TRANSPORT envelope (server payload {message} at .data).
        endSession: function() as Object
            if m.sessionId = "" then return invalid
            result = m.request("DELETE", "/sessions/" + UrlEncode(m.sessionId), invalid)
            m.setSession("")
            return result
        end function

        ' POST /sessions {device_id, device_name, device_type} -> {session_id}
        ' Token-gated (not user-gated): after restoreSession across scene
        ' navigation GetApiClient repopulates m.token but NOT m.user, so the
        ' player must be able to create a session to report progress.
        createSession: function() as Object
            if m.token = "" then
                print "Not logged in"
                return invalid
            end if

            env = m.request("POST", "/sessions", {
                device_id: m.deviceId
                device_name: m.deviceName
                device_type: m.deviceType
            })

            ' ENVELOPE LAW: the server payload {session_id,...} rides at
            ' .data - the pre-unwrap read left every session unset (and
            ' progress reporting silently died with it).
            payload = UnwrapApiEnvelope(env)
            if env <> invalid and env.ok and type(payload) = "roAssociativeArray" and type(payload.session_id) = "roString" then
                m.setSession(payload.session_id)
            end if

            return env
        end function

        ' ---------------------------------------------------------------------
        ' Library browsing
        ' ---------------------------------------------------------------------

        ' GET /libraries -> server payload {libraries:[...]} ; returns the
        ' libraries ARRAY. ENVELOPE LAW: the payload rides at .data - the
        ' pre-unwrap direct read was permanently invalid (home rails empty).
        ' Unwrap failures render as [] exactly as before, but now honestly:
        ' callers wanting the error state use ApiTask's getLibraries op, which
        ' surfaces {ok:false,error} instead of swallowing.
        getLibraries: function() as Object
            env = m.request("GET", "/libraries", invalid)
            if env = invalid or not env.ok then return []
            payload = UnwrapApiEnvelope(env)
            ' [review roku__exploiter MJ-5c] .libraries must be an roArray
            ' before it is handed to consumers' For Each — a hostile
            ' {"libraries":42} used to escape as a scalar the rails would
            ' crash on; shape failure now degrades exactly like emptiness.
            if type(payload) = "roAssociativeArray" and type(payload.libraries) = "roArray" then
                return payload.libraries
            end if
            return []
        end function

        ' GET /media with query params. Returns the TRANSPORT envelope; the
        ' server payload {items,total,limit,offset} rides at .data (the scene
        ' reads resp.data.items after ApiTask unwraps - ENVELOPE LAW).
        getLibraryItems: function(libraryId as String, options = {} as Object) as Object
            limit = 50
            offset = 0
            sort = "name"
            order = "asc"
            if options.DoesExist("limit") then limit = options.limit
            ' Accept either offset or the legacy startIndex key.
            if options.DoesExist("offset") then offset = options.offset
            if options.DoesExist("startIndex") then offset = options.startIndex
            if options.DoesExist("sort") then sort = options.sort
            if options.DoesExist("order") then order = options.order

            params = []

            ' Library browse semantics (WebPortalRouter): default to
            ' libraryId=<id>&topLevel=1 (only movies + series at the grid level).
            ' An explicit options.parentId switches to direct-children mode
            ' (series->season->episode, F2) and OMITS topLevel.
            if options.DoesExist("parentId") then
                params.push("parentId=" + UrlEncode(options.parentId))
            else
                params.push("libraryId=" + UrlEncode(libraryId))
                ' topLevel coerced to the string "1" (NOT str(true)->"true").
                params.push("topLevel=1")
            end if

            params.push("limit=" + str(limit).trim())
            params.push("offset=" + str(offset).trim())
            params.push("sort=" + UrlEncode(sort))
            params.push("order=" + UrlEncode(order))

            ' Optional filters mirrored from the canonical contract.
            if options.DoesExist("search") then params.push("search=" + UrlEncode(options.search))

            query = "?" + JoinStrings(params, "&")
            return m.request("GET", "/media" + query, invalid)
        end function

        ' GET /media?search=<q> with query params. Global search across ALL
        ' libraries: deliberately omits libraryId/parentId/topLevel (the server
        ' ignores topLevel when search is set, so results can include
        ' season/episode rows too). Returns the TRANSPORT envelope; the server
        ' payload {items,total,limit,offset} rides at .data (the scene reads
        ' resp.data.items after ApiTask unwraps - ENVELOPE LAW).
        search: function(query as String, options = {} as Object) as Object
            limit = 50
            offset = 0
            sort = "name"
            order = "asc"
            if options.DoesExist("limit") then limit = options.limit
            if options.DoesExist("offset") then offset = options.offset
            if options.DoesExist("startIndex") then offset = options.startIndex
            if options.DoesExist("sort") then sort = options.sort
            if options.DoesExist("order") then order = options.order

            q = query
            if q = invalid then q = ""

            params = []
            params.push("search=" + UrlEncode(q))
            params.push("limit=" + str(limit).trim())
            params.push("offset=" + str(offset).trim())
            params.push("sort=" + UrlEncode(sort))
            params.push("order=" + UrlEncode(order))

            query2 = "?" + JoinStrings(params, "&")
            return m.request("GET", "/media" + query2, invalid)
        end function

        ' GET /media/{id} -> server payload {item:{...}} ; returns the
        ' UNWRAPPED item. ENVELOPE LAW: reading the key off the transport
        ' envelope (pre-2c119f9 shape) yielded invalid forever - every detail
        ' page opened blank. Non-OK responses also return invalid, but via an
        ' honest ok-check rather than a member miss.
        getItem: function(itemId as String) as Object
            ' [RT-093 W16L5, review roku__exploiter #2] Path segments are
            ' UrlEncode-wrapped: identity on every id the shape law admits
            ' (the contract test pins it), so no legitimate request moves a
            ' byte; the wrap exists for SURVIVORS of a producer gate — a
            ' delimiter-bearing id can reshape the path no more.
            env = m.request("GET", "/media/" + UrlEncode(itemId), invalid)
            if env = invalid or not env.ok then return invalid
            payload = UnwrapApiEnvelope(env)
            if payload <> invalid and payload.item <> invalid then
                return payload.item
            end if
            return invalid
        end function

        ' GET /media/{id}/playback-info -> whole object (markers/chapters/skip).
        getItemPlaybackInfo: function(itemId as String) as Object
            return m.request("GET", "/media/" + UrlEncode(itemId) + "/playback-info", invalid)
        end function

        ' GET /media/{id}/trickplay -> {sprite_url, timeline_url, trickplay_bif_url?}
        ' [S-roku-12, phlix-roku-013] The scrub-thumbnail read path. Server
        ' (MediaItemController::getTrickplay) signs every URL it hands back and
        ' includes trickplay_bif_url ONLY when the binary .bif exists on disk —
        ' the key is absent, never null, when there is no BIF. Callers must read
        ' the SPECIFIC expected key (envelope .ok can be true without it) and
        ' treat absence as a tolerated no-op, not an error.
        getTrickplay: function(itemId as String) as Object
            return m.request("GET", "/media/" + UrlEncode(itemId) + "/trickplay", invalid)
        end function

        ' GET /media/{id}/subtitles/search?lang=xx[,yy] -> {candidates:[...]}
        ' [S-roku-42, phlix-roku-045] Server-proxied subtitle search
        ' (RemoteSubtitleController::search). THE SERVER PROXY IS THE LAW:
        ' provider accounts and quota live entirely server-side — the device
        ' never carries opensubtitles-style credentials, only its own session
        ' Bearer that ApiClient.request already rides. languages is the array
        ' from SubtitleSearchLanguagesFromLocale; joined to the comma list the
        ' server splits/validates. search consumes NO provider quota, so this
        ' leg is safe to fire from a menu selection. Result candidates carry
        ' downloadId/provider/language strings that feed downloadSubtitle.
        searchSubtitles: function(itemId as String, languages as Object) as Object
            csv = ""
            if languages <> invalid and (type(languages) = "roArray" or type(languages) = "Array") then
                for each code in languages
                    if type(code) = "String" or type(code) = "roString" then
                        if code <> "" then
                            if csv <> "" then csv = csv + ","
                            csv = csv + code
                        end if
                    end if
                end for
            end if
            path = "/media/" + UrlEncode(itemId) + "/subtitles/search"
            if csv <> "" then path = path + "?lang=" + UrlEncode(csv)
            return m.request("GET", path, invalid)
        end function

        ' POST /media/{id}/subtitles/download -> {track:{...signed url...}} |
        ' 429 {error,downloadsRemaining,resetTimeUtc} (camelCase keys are
        ' load-bearing server contract) | 404/502 {error}.
        ' [S-roku-42, phlix-roku-045] The download half of the server-proxied
        ' subtitle flow; provider/downloadId/language ride the JSON body
        ' (server-issued opaque strings, never path-concatenated). On success
        ' the answer is a playbackInfo-shaped subtitle_tracks entry whose
        ' signed url the player attaches as a sidecar. provider/downloadId/
        ' language ride the body as the server's required trio; format/
        ' releaseName/hearingImpaired are OBJECT-typed guards — a candidate
        ' from hostile JSON may miss any of them, and passing invalid into a
        ' typed String param is the silent thread-abort class. Each optional
        ' is forwarded only when a usable value of its declared kind (server
        ' defaults format to "srt"). The hearingImpaired key is minted IN
        ' the literal (brs guards late non-homogeneous additions to a
        ' string-homogeneous literal AA — a simulator-strict class the
        ' measured TestSubtitleDownloadRequestShapes pin caught), and it is
        ' gated on the STRING "true", not a boxed boolean: the brs harness
        ' fails every conditional over an roBoolean passed into an Object
        ' param (measured canary: type=roBoolean yet truthiness AND `= true`
        ' both false — same evidence class as the S-roku-17b documented
        ' exclusions). The scene reads the server's JSON boolean and
        ' stringifies it at the request boundary (firmware-faithful there,
        ' brs-invisible), the leg never transports a boxed value, and the
        ' WIRE still carries the server's boolean: the key is minted from a
        ' literal `true` inside the gate.
        downloadSubtitle: function(itemId as String, provider as String, downloadId as String, language as String, format = invalid as Object, releaseName = invalid as Object, hearingImpaired = invalid as Object) as Object
            if hearingImpaired = "true" then
                body = { provider: provider, downloadId: downloadId, language: language, hearingImpaired: true }
            else
                body = { provider: provider, downloadId: downloadId, language: language }
            end if
            if format <> invalid and (type(format) = "String" or type(format) = "roString") then
                if format <> "" then body.format = format
            end if
            if releaseName <> invalid and (type(releaseName) = "String" or type(releaseName) = "roString") then
                if releaseName <> "" then body.releaseName = releaseName
            end if
            return m.request("POST", "/media/" + UrlEncode(itemId) + "/subtitles/download", body)
        end function

        ' GET /media/facets?libraryId=<id> -> {genres: string[]} of distinct
        ' genres for the given library (or all libraries if no libraryId).
        getMediaFacets: function(libraryId = "" as String) as Object
            path = "/media/facets"
            if libraryId <> "" then
                path = path + "?libraryId=" + UrlEncode(libraryId)
            end if
            return m.request("GET", path, invalid)
        end function

        ' GET /media/letter-index?libraryId=<id> -> {letters: [...]} of
        ' {letter, offset, count} buckets for '#' + A-Z, scoped to libraryId and
        ' the same optional filters as GET /media (here: genres%5B%5D=...).
        ' CONTRACT (phlix-server WebPortalRouter::getLetterIndex - 'GET
        ' /api/v1/media/letter-index' in registerRoutes, filters parsed by the
        ' shared extractMediaQueryParams): the endpoint takes NO `letter`
        ' parameter; offsets are CUMULATIVE against a name-asc sorted /media
        ' query, so the UI pre-sizes the grid and jumps by passing the bucket's
        ' `offset` to GET /media (see LibraryScene.OnLetterSelected).
        ' @param libraryId String - library scope ('' = all libraries)
        ' @param genres Object - optional String or roArray of genre filters
        getLetterIndex: function(libraryId as String, genres = invalid as Object) as Object
            params = []
            if libraryId <> "" then
                params.push("libraryId=" + UrlEncode(libraryId))
            end if
            ' Array filters go out in the PHP bracket form the server parses with
            ' is_array() (extractMediaQueryParams): one `genres%5B%5D=<value>`
            ' entry per element - a scalar `genres=` is silently dropped.
            if genres <> invalid
                if type(genres) = "roArray" then
                    for each g in genres
                        if g <> invalid and g <> "" then
                            params.push("genres%5B%5D=" + UrlEncode(g))
                        end if
                    end for
                else
                    params.push("genres%5B%5D=" + UrlEncode(genres))
                end if
            end if
            path = "/media/letter-index"
            if params.count() > 0 then
                path = path + "?" + JoinStrings(params, "&")
            end if
            return m.request("GET", path, invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Transcode (codec fallback)
        ' ---------------------------------------------------------------------

        ' POST /media/{id}/transcode (NO body; server picks profile from
        ' X-Phlix-Device-Type) -> {job_id, master_url, hls_url, dash_url, ...}
        startTranscode: function(itemId as String) as Object
            return m.request("POST", "/media/" + UrlEncode(itemId) + "/transcode", invalid)
        end function

        ' GET /transcode/{jobId}/status -> {job_id, status, playlist_ready, ...}
        ' [RT-093] jobId is a server-returned value reaching a path
        ' interpolation (the startTranscode payload); encoded like the
        ' media ids — identity for every legitimate job id, shape-agnostic
        ' because no alphabet law binds a job id.
        getTranscodeStatus: function(jobId as String) as Object
            return m.request("GET", "/transcode/" + UrlEncode(jobId) + "/status", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Quality ladder (G4). The transcode start (POST /media/{id}/transcode)
        ' and status (GET /transcode/{jobId}/status) responses carry a signed
        ' `variants` array (server A7 / plan D6): each entry is
        ' { id, label, width, height, bitrate, codecs, url, playlist_url,
        '   is_original, is_copy }
        ' ordered highest-first, where `url` is that variant's own signed HLS
        ' media playlist ("/hls/{job}/media_v{id}.m3u8") and `playlist_url` is
        ' the signed MINI-MASTER index beside it ("/hls/{job}/media_v{id}_master.m3u8").
        ' Auto (native ABR) is the `master_url`, not a variant. A legacy
        ' single-variant job sends `variants: null` (or omits the key) -> [].
        '
        ' [S-roku-003 / phlix-roku-003] THE MINI-MASTER LAW: a pinned rung must
        ' be loaded from `playlist_url`, not the bare `url`. Multi-audio rungs
        ' are encoded `-an` (video-only) and the audio renditions live ONLY in
        ' the index's EXT-X-MEDIA group, so the bare rung plays silent — the
        ' audio-drop class the ui cured at v0.99.20 era, re-opened here because
        ' this client mapped `v.url` and nothing else. The advertised value is
        ' used VERBATIM (the server signs it per "/hls/{job}" prefix, so any
        ' client-side re-derivation of a signed URL is forbidden law — the
        ' 2026-11-06 incident). For a server predating the advertisement the
        ' index is named PATH-SCOPED off `url` by DeriveRungMiniMasterUrl (the
        ' writer has always emitted the file and self-heals a missing one);
        ' when even that is not derivable the bare `url` stands as last resort.
        '
        ' parseVariants returns a compact array of { id, label, url,
        ' playlist_url } assocarrays (the fields the PlayerScene picker needs;
        ' the load site prefers playlist_url and falls back to url), preserving
        ' the server's highest-first order. It is PURE (no state, no I/O) and
        ' NEVER crashes on a missing/malformed field - a rung without a usable
        ' id+url is dropped.
        ' @param resp Object - a transcode start/status response (whole json)
        ' @return Object - array of { id:String, label:String, url:String,
        '                            playlist_url:String }
        parseVariants: function(resp as Object) as Object
            out = []
            if resp = invalid then return out
            ' Defensive: a non-assocarray resp (e.g. an roArray/roString) passes
            ' the invalid check but has no .DoesExist member -> guard it before any
            ' field access so a malformed input returns [] instead of crashing.
            if type(resp) <> "roAssociativeArray" then return out
            if not resp.DoesExist("variants") then return out
            variants = resp.variants
            if variants = invalid or type(variants) <> "roArray" then return out

            for each v in variants
                if v <> invalid and type(v) = "roAssociativeArray" then
                    ' JSON-parsed fields box as "roString"; hand-built assocarrays
                    ' (unit tests) may carry the intrinsic "String" - accept BOTH.
                    id = ""
                    if v.DoesExist("id") and (type(v.id) = "roString" or type(v.id) = "String") then id = v.id
                    url = ""
                    if v.DoesExist("url") and (type(v.url) = "roString" or type(v.url) = "String") then url = v.url
                    ' The mini-master index, pair-accepted under the same RT-092
                    ' law. Non-string / absent / empty all land on "" and the
                    ' old-server derivation below answers for them.
                    playlistUrl = ""
                    if v.DoesExist("playlist_url") and (type(v.playlist_url) = "roString" or type(v.playlist_url) = "String") then playlistUrl = v.playlist_url
                    if id <> "" and url <> "" then
                        if playlistUrl = "" then playlistUrl = DeriveRungMiniMasterUrl(url)
                        label = id
                        if v.DoesExist("label") and (type(v.label) = "roString" or type(v.label) = "String") and v.label <> "" then label = v.label
                        out.Push({ id: id, label: label, url: url, playlist_url: playlistUrl })
                    end if
                end if
            end for

            return out
        end function

        ' ---------------------------------------------------------------------
        ' Playback progress
        ' ---------------------------------------------------------------------

        ' POST /sessions/{id}/progress with media_item_id + ticks.
        ' Ticks are 100ns units (10_000_000 = 1 second).
        reportProgress: function(mediaItemId as String, positionTicks as LongInteger, durationTicks as LongInteger, isPaused as Boolean) as Object
            if m.sessionId = "" then return invalid
            return m.request("POST", "/sessions/" + UrlEncode(m.sessionId) + "/progress", {
                media_item_id: mediaItemId
                position_ticks: positionTicks
                duration_ticks: durationTicks
                is_paused: isPaused
            })
        end function

        ' POST /sessions/{id}/complete — marks the episode as fully watched so it
        ' is removed from Continue Watching. [S-roku-004, phlix-roku-004] The
        ' body names BOTH fields the endpoint reads: media_item_id (required —
        ' the server 400s a complete without it) and reached_end. The server
        ' SessionController defaults reached_end TRUE when the flag is absent,
        ' so silence on the wire is a claim; the client states it explicitly.
        ' true = natural end (finalize as watched), false = stopped early
        ' (clear the resume row). PlayerScene only ever completes at a natural
        ' end and passes true; a mid-video exit sends no complete at all.
        ' [S-roku-028 phlix-roku-032] The reached_end:false arm is also the
        ' START law for play-from-beginning: the server has no start_from
        ' playback-info param (verified read-only against SessionController),
        ' so clearing the resume row IS the start-over semantics — DetailScene
        ' dispatches it ONLY from the options-menu row select (the explicit
        ' user choice), then plays with resumeSeconds zeroed. No other call
        ' site may ever pass false: the server resume survives every path
        ' except that one.
        completeSession: function(mediaItemId as String, reachedEnd as Boolean) as Object
            if m.sessionId = "" then return invalid
            return m.request("POST", "/sessions/" + UrlEncode(m.sessionId) + "/complete", {
                media_item_id: mediaItemId
                reached_end: reachedEnd
            })
        end function

        ' ---------------------------------------------------------------------
        ' Continue watching (F3 consumes the UI)
        ' ---------------------------------------------------------------------

        ' GET /me/continue-watching -> {items:[...]} ; returns whole object.
        getContinueWatching: function() as Object
            return m.request("GET", "/me/continue-watching", invalid)
        end function

        ' GET /me/recommendations -> {recommendations:[...]} ; returns whole object.
        getRecommendations: function(options = {} as Object) as Object
            limit = 20
            if options.DoesExist("limit") then limit = options.limit

            params = []
            params.push("limit=" + str(limit).trim())

            query = "?" + JoinStrings(params, "&")
            return m.request("GET", "/me/recommendations" + query, invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Home rails [S-roku-44]. Both answer the SAME list envelope as
        ' GET /media — {items,total,limit,offset} with items shaped by the
        ' server's MediaItemShaper (top-level poster_url, proven by the
        ' SearchScene/LibraryScene readers) — so the Home scene consumes
        ' them with the same idiom as its favorites/search grids.
        ' ---------------------------------------------------------------------

        ' GET /media/most-watched?limit=N -> {items,total,limit,offset}.
        ' Server-side this is the GLOBAL trending aggregate (the admin Top
        ' Media family's public twin); the limit leg rides the server's own
        ' queryPageSize clamp, so an oversized limit is trimmed by the
        ' server, never exhausted by the client. Returns the WHOLE object.
        getMostWatched: function(options = {} as Object) as Object
            limit = 20
            if options.DoesExist("limit") then limit = options.limit

            params = []
            params.push("limit=" + str(limit).trim())

            query = "?" + JoinStrings(params, "&")
            return m.request("GET", "/media/most-watched" + query, invalid)
        end function

        ' GET /media?limit=N&sort=date_added&order=desc -> {items,...}.
        ' The "Recently Added" rail: the server's getMedia sort family
        ' (phlix-server WebPortalRouter.php:1174 — sort admits
        ' name|year|rating|date_added|runtime) queried WITHOUT libraryId,
        ' which the router documents as an all-libraries query. Returns the
        ' WHOLE object (mirror getFavorites; the scene reads .items).
        getRecentlyAdded: function(options = {} as Object) as Object
            limit = 20
            if options.DoesExist("limit") then limit = options.limit

            params = []
            params.push("limit=" + str(limit).trim())
            params.push("sort=date_added")
            params.push("order=desc")

            query = "?" + JoinStrings(params, "&")
            return m.request("GET", "/media" + query, invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Favorites + ratings (per-user, account-level). [RT-093 W16L5,
        ' review roku__exploiter #2] the pre-93 era said "goes straight into
        ' the path (no UrlEncode, consistent with getItem)" — the
        ' consistency it kept was the raw-concat defect itself. Every id
        ' segment below is UrlEncode-wrapped like getItem (identity on the
        ' admitted alphabet; survivors cannot reshape the request).
        ' ---------------------------------------------------------------------

        ' POST /media/{id}/favorite (NO body) -> {message} ; whole json.
        addFavorite: function(itemId as String) as Object
            return m.request("POST", "/media/" + UrlEncode(itemId) + "/favorite", invalid)
        end function

        ' DELETE /media/{id}/favorite (NO body) -> {message} ; whole json.
        removeFavorite: function(itemId as String) as Object
            return m.request("DELETE", "/media/" + UrlEncode(itemId) + "/favorite", invalid)
        end function

        ' PUT /media/{id}/rating {rating:<int 1-10>} -> {message} ; whole json.
        setRating: function(itemId as String, rating as Integer) as Object
            return m.request("PUT", "/media/" + UrlEncode(itemId) + "/rating", { rating: rating })
        end function

        ' DELETE /media/{id}/rating (clear) -> {message} ; whole json.
        clearRating: function(itemId as String) as Object
            return m.request("DELETE", "/media/" + UrlEncode(itemId) + "/rating", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Markers (per-user, [S-roku-47] phlix-roku-077). The server write
        ' pair MediaMarkerController::{createMarker,deleteMarker}; the list
        ' read is the registered chapterSearchService route GET
        ' /media/{id}/markers/search?type=X (the controller's own GET deliberately
        ' stays unregistered to avoid shadowing it). Body keys are the
        ' server-parsed camelCase names {type,startMs,endMs,label}; the type
        ' must be one of the server MarkerType enum values or the request
        ' 400s — MarkerLaws gates that client-side first. Every id segment is
        ' UrlEncode-wrapped per the RT-093 law above.
        ' ---------------------------------------------------------------------

        ' POST /media/{id}/markers {type,startMs,endMs,label} -> marker
        ' {id,type,startMs,endMs,label} at 201 (upsert: same type+startMs for
        ' the same user replaces the previous row). ; whole json.
        createMarker: function(itemId as String, markerType as String, startMs as Integer, endMs as Integer, label as String) as Object
            return m.request("POST", "/media/" + UrlEncode(itemId) + "/markers", { type: markerType, startMs: startMs, endMs: endMs, label: label })
        end function

        ' GET /media/{id}/markers/search?type=X -> {markers:[{id,type,startMs,
        ' endMs,label}]} ; whole json (Marker::toArray carries the id — the
        ' plain /markers GET stays a skip-set/seconds view without ids, so the
        ' SEARCH route is the only delete-capable listing). Item-scoped across
        ' users: the server lists the media item's markers; ownership is only
        ' enforced at delete time (403 on foreign rows).
        getMarkersByType: function(itemId as String, markerType as String) as Object
            return m.request("GET", "/media/" + UrlEncode(itemId) + "/markers/search?type=" + UrlEncode(markerType), invalid)
        end function

        ' DELETE /media/{id}/markers/{markerId} -> {message} ; whole json.
        ' 403 when the row belongs to another user or is an owner-less legacy
        ' row (non-admin) — callers surface a generic catalog caption, never
        ' the wire prose (M-ROKU-03 law).
        deleteMarker: function(itemId as String, markerId as String) as Object
            return m.request("DELETE", "/media/" + UrlEncode(itemId) + "/markers/" + UrlEncode(markerId), invalid)
        end function

        ' GET /users/me/favorites?limit&offset -> {items,limit,offset} ; whole
        ' json (F5b consumes the list; F5a just exposes the method).
        getFavorites: function(options = {} as Object) as Object
            limit = 50
            offset = 0
            if options.DoesExist("limit") then limit = options.limit
            if options.DoesExist("offset") then offset = options.offset

            params = []
            params.push("limit=" + str(limit).trim())
            params.push("offset=" + str(offset).trim())

            query = "?" + JoinStrings(params, "&")
            return m.request("GET", "/users/me/favorites" + query, invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Watched / unwatched history (R7.5). POST marks watched (adds to
        ' history), DELETE marks unwatched (removes from history). The server
        ' derives watched state from playback progress; these endpoints allow
        ' explicit manual marking independent of playback sessions.
        ' ---------------------------------------------------------------------

        ' POST /media/{id}/watched -> {message} ; marks item as watched (adds
        ' to the user's watch history). S280: this used to POST
        ' /users/me/history/{id}, a route the server NEVER registers (only the
        ' DELETE half exists) — the call 404'd on every tap; the manifest now
        ' pins it so the drift cannot return.
        markWatched: function(mediaItemId as String) as Object
            return m.request("POST", "/media/" + UrlEncode(mediaItemId) + "/watched", invalid)
        end function

        ' DELETE /users/me/history/{mediaItemId} -> {message} ; marks item as
        ' unwatched (removes from user's watch history).
        markUnwatched: function(mediaItemId as String) as Object
            return m.request("DELETE", "/users/me/history/" + UrlEncode(mediaItemId), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Likes (R7.5). PUT toggles the like state for the authenticated user.
        ' ---------------------------------------------------------------------

        ' PUT /media/{id}/like -> {message} ; toggles like state.
        like: function(itemId as String) as Object
            return m.request("PUT", "/media/" + UrlEncode(itemId) + "/like", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Music (F6). All /music/* routes are Bearer-gated and aggregate across
        ' ALL music libraries server-side (no library_id param). These return
        ' the WHOLE envelope (mirror getFavorites); the scene reads the named key.
        ' ---------------------------------------------------------------------

        ' GET /music/artists -> {artists:[...]} ; whole json.
        getArtists: function() as Object
            return m.request("GET", "/music/artists", invalid)
        end function

        ' GET /music/albums -> {albums:[...]} ; whole json.
        getAlbums: function() as Object
            return m.request("GET", "/music/albums", invalid)
        end function

        ' GET /music/albums/{name} -> {album:{...}} ; the album NAME is the path
        ' segment (URL-encoded). The returned album.tracks are RAW media rows.
        getAlbum: function(albumName as String) as Object
            return m.request("GET", "/music/albums/" + UrlEncode(albumName), invalid)
        end function

        ' GET /music/tracks?limit&offset -> {tracks,total,limit,offset} ; whole
        ' json. Tracks here are FLAT (unlike album.tracks).
        getTracks: function(options = {} as Object) as Object
            limit = 100
            offset = 0
            if options.DoesExist("limit") then limit = options.limit
            if options.DoesExist("offset") then offset = options.offset

            params = []
            params.push("limit=" + str(limit).trim())
            params.push("offset=" + str(offset).trim())

            query = "?" + JoinStrings(params, "&")
            return m.request("GET", "/music/tracks" + query, invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Photos (F7). All /photo/* JSON routes are Bearer-gated and REQUIRE a
        ' library_id. These return the WHOLE envelope (mirror getAlbums); the
        ' scene reads the named key. The thumbnail_url / full_url fields on the
        ' returned photos are ABSOLUTE + SIGNED (token embedded) -> they drop
        ' straight into a Poster.uri / PosterGrid HDPosterUrl (NO Bearer).
        ' ---------------------------------------------------------------------

        ' GET /photo/albums?library_id -> {albums:[...]} ; library_id REQUIRED.
        getPhotoAlbums: function(libraryId as String) as Object
            return m.request("GET", "/photo/albums?library_id=" + UrlEncode(libraryId), invalid)
        end function

        ' GET /photo/albums/{id}?library_id&limit -> {album:{...}} ; id = md5(date);
        ' library_id REQUIRED. The returned album.photos carry signed urls.
        ' [S-roku-013] The photos op is bounded: the request carries a limit so
        ' a date album is never fetched as an unbounded list. The server's
        ' getAlbum ignores the key TODAY (it answers the whole grouped array);
        ' carrying it states the bound in the wire shape and is ready for the
        ' server-side window without a second client change. The memory law on
        ' this lane is the scene-side windowed build (PhotoAlbumScene.brs, the
        ' ROK-S3 CollectionScene mirror).
        getPhotoAlbum: function(albumId as String, libraryId as String, limit = 100 as Integer) as Object
            return m.request("GET", "/photo/albums/" + UrlEncode(albumId) + "?library_id=" + UrlEncode(libraryId) + "&limit=" + str(limit).trim(), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Collections (F8, read-only browse). All /collections* read routes are
        ' BEARER-REQUIRED ([AuthMiddleware]) and member-scoped server-side: a
        ' member sees rows they own plus legacy NULL-owner rows; active admins
        ' see everything. Historical: when this block was written (F8) the
        ' upstream reads were recorded as unauthenticated (a flagged server
        ' gap); that claim is superseded as of server ab6d89a5 (2026-10-02).
        ' These return the WHOLE envelope (mirror getFavorites/getAlbums); the
        ' scene reads the named key. A collection id is a UUID and passes
        ' through UrlEncode like every other id segment (RT-093 law: identity
        ' on the admitted shapes; survivors cannot reshape the request).
        ' ---------------------------------------------------------------------

        ' GET /collections -> {collections:[...]} ; whole json.
        getCollections: function() as Object
            return m.request("GET", "/collections", invalid)
        end function

        ' GET /collections/{id} -> {collection:{...}, items:[...], total} ; whole
        ' json. The items are RAW DB rows (poster_url/overview/year under
        ' metadata.*), NOT MediaItemShaper-shaped -> the scene normalizes each
        ' row with Utilities.NormalizeCollectionItem.
        getCollection: function(collectionId as String) as Object
            return m.request("GET", "/collections/" + UrlEncode(collectionId), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Collection write actions (R7.11). Bearer-gated ([AuthMiddleware]) with
        ' OWNER-OR-ACTIVE-ADMIN authorization in-handler (server ab6d89a5): a
        ' member may write rows they own; a foreign or invisible id answers with
        ' the same 404 "Collection not found" shape as genuine absence (no 403
        ' oracle). [RT-093 W16L5] A collection id and media item id are both
        ' server-returned values reaching a path interpolation; both segments
        ' are UrlEncode-wrapped like every other id segment (identity on the
        ' admitted shapes; survivors cannot reshape the request).
        ' ---------------------------------------------------------------------

        ' POST /collections/{id}/items/{mediaItemId} -> {message} ; adds an item
        ' to a collection.
        addToCollection: function(collectionId as String, mediaItemId as String) as Object
            return m.request("POST", "/collections/" + UrlEncode(collectionId) + "/items/" + UrlEncode(mediaItemId), invalid)
        end function

        ' DELETE /collections/{id}/items/{mediaItemId} -> {message} ; removes an
        ' item from a collection.
        removeFromCollection: function(collectionId as String, mediaItemId as String) as Object
            return m.request("DELETE", "/collections/" + UrlEncode(collectionId) + "/items/" + UrlEncode(mediaItemId), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Playlist management (S-roku-40, phlix-roku-037). Server truth: a
        ' playlist IS a collection — POST /playlists is the router alias of the
        ' collection creator (phlix-server Application::loadCollectionRoutes)
        ' and there is NO GET /playlists or /playlists/{id}/items surface (a
        ' direct read there 404s; S280 note), so the playlist reads ride
        ' getCollections/getCollection and item adds ride addToCollection.
        ' These three writer shapes mirror the @phlix/ui playlist client
        ' exactly. create() requires a non-blank name AND library_id (400
        ' without it); it NEVER reads a media_id from the body. update() is a
        ' partial PUT — {name} renames and the server keeps library_id
        ' untouched; delete() answers {message}. Ownership is actor-managed
        ' in-handler (owner-or-active-admin); a foreign or invisible id
        ' answers the byte-identical 404 "Collection not found" shape (no 403
        ' oracle). [RT-093] The collection id is a server-returned value
        ' reaching a path interpolation and is UrlEncode-wrapped like every
        ' other id segment (identity on the admitted shapes).
        ' ---------------------------------------------------------------------

        ' POST /playlists -> {collection:{...}} ; creates a playlist (alias of
        ' the collection creator). Body mirrors @phlix/ui createPlaylist.
        createPlaylist: function(name as String, libraryId as String) as Object
            return m.request("POST", "/playlists", { name: name, library_id: libraryId })
        end function

        ' PUT /collections/{id} -> {collection:{...}} ; renames a playlist
        ' (partial body: the server replaces only non-blank strings it is
        ' given, so library_id stays).
        updatePlaylist: function(collectionId as String, name as String) as Object
            return m.request("PUT", "/collections/" + UrlEncode(collectionId), { name: name })
        end function

        ' DELETE /collections/{id} -> {message} ; deletes a playlist.
        deletePlaylist: function(collectionId as String) as Object
            return m.request("DELETE", "/collections/" + UrlEncode(collectionId), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Current user (F11). GET /auth/me -> server payload {user}; returns the
        ' UNWRAPPED user (or invalid). HomeScene uses user.is_admin to gate the
        ' admin entry. ENVELOPE LAW applied via UnwrapApiEnvelope + env.ok.
        ' ---------------------------------------------------------------------
        getMe: function() as Object
            env = m.request("GET", "/auth/me", invalid)
            if env = invalid or not env.ok then return invalid
            payload = UnwrapApiEnvelope(env)
            if payload <> invalid and payload.user <> invalid then
                return payload.user
            end if
            return invalid
        end function

        ' ---------------------------------------------------------------------
        ' Hub mode (F12b). GET /me/servers -> server payload {servers:[
        ' {serverId, serverName, status, relayActive, libraryCount,
        ' hostnameCandidates, ...} ]} (CAMEL case). Exists ONLY on a hub; a
        ' DIRECT server has no such route (404) - that 404 IS the "direct"
        ' signal, which the ApiTask getMyServers branch translates into
        ' ok=true + empty payload so login never errors on a plain server.
        ' Returns the TRANSPORT ENVELOPE (payload at .data - ENVELOPE LAW).
        ' ---------------------------------------------------------------------
        getMyServers: function() as Object
            return m.request("GET", "/me/servers", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Admin dashboard (F11a, read-only). All /admin/* require is_admin+active
        ' (AdminMiddleware -> 401/403). Envelope is {success,data,count}; these
        ' return the WHOLE json (the scene reads .data, an array).
        ' ---------------------------------------------------------------------
        getAdminNowPlaying: function() as Object
            return m.request("GET", "/admin/dashboard/now-playing", invalid)
        end function

        getAdminStorage: function() as Object
            return m.request("GET", "/admin/dashboard/storage", invalid)
        end function

        getAdminActivity: function(limit as Integer) as Object
            return m.request("GET", "/admin/dashboard/activity?limit=" + str(limit).trim(), invalid)
        end function

        getAdminTopMedia: function(limit as Integer) as Object
            return m.request("GET", "/admin/dashboard/top-media?limit=" + str(limit).trim(), invalid)
        end function

        getAdminTopUsers: function(limit as Integer) as Object
            return m.request("GET", "/admin/dashboard/top-users?limit=" + str(limit).trim(), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Libraries admin (F11b). Bare /libraries/{id}/* routes, internally
        ' requireAdmin-gated. scan/rescan/match enqueue async jobs (202
        ' {job_id,status,message}); scan-status returns {scan_status:<job|null>}.
        ' libraryId is a UUID -> path directly. POST has NO body (proven no-body
        ' POST pattern, same as startTranscode). All return the WHOLE json.
        ' ---------------------------------------------------------------------
        scanLibrary: function(libraryId as String) as Object
            return m.request("POST", "/libraries/" + UrlEncode(libraryId) + "/scan", invalid)
        end function

        rescanLibrary: function(libraryId as String) as Object
            return m.request("POST", "/libraries/" + UrlEncode(libraryId) + "/rescan", invalid)
        end function

        matchLibraryMetadata: function(libraryId as String) as Object
            return m.request("POST", "/libraries/" + UrlEncode(libraryId) + "/match-metadata", invalid)
        end function

        getLibraryScanStatus: function(libraryId as String) as Object
            return m.request("GET", "/libraries/" + UrlEncode(libraryId) + "/scan-status", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Users admin (F11c). All /admin/users* require is_admin+active
        ' (AdminMiddleware). List returns {users:[...]}; get returns {user}; the
        ' action POSTs return {message} on success or {error} on a 400/404 guard
        ' (callers must read the specific key - result.ok is TRUE either way).
        ' reset-password additionally returns {new_password}. set-admin carries a
        ' JSON body {is_admin:bool}; the others are no-body POSTs. All return the
        ' WHOLE json (admin getters do not unwrap).
        ' ---------------------------------------------------------------------
        getAdminUsers: function(status as String) as Object
            path = "/admin/users"
            if status <> invalid and status <> "" then path = path + "?status=" + UrlEncode(status)
            return m.request("GET", path, invalid)
        end function

        getAdminUser: function(userId as String) as Object
            return m.request("GET", "/admin/users/" + UrlEncode(userId), invalid)
        end function

        approveUser: function(userId as String) as Object
            return m.request("POST", "/admin/users/" + UrlEncode(userId) + "/approve", invalid)
        end function

        disableUser: function(userId as String) as Object
            return m.request("POST", "/admin/users/" + UrlEncode(userId) + "/disable", invalid)
        end function

        setUserAdmin: function(userId as String, isAdmin as Boolean) as Object
            return m.request("POST", "/admin/users/" + UrlEncode(userId) + "/set-admin", { is_admin: isAdmin })
        end function

        resetUserPassword: function(userId as String) as Object
            return m.request("POST", "/admin/users/" + UrlEncode(userId) + "/reset-password", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Profiles admin (F10). /admin/users/{userId}/profiles +
        ' /admin/profiles/{id}[/pin] all under AdminMiddleware. getUserProfiles
        ' returns the WHOLE {profiles:[...]}; getProfile returns the WHOLE
        ' {profile}; the mutations return {message} (or {error} on a guard -
        ' result.ok is TRUE either way, the caller reads the key).  userId is a
        ' String (from UserAdminScene); profileId is stringified by the caller.
        ' setProfileRating sends body {rating:int}; clearProfilePin is a no-body
        ' DELETE. All return the WHOLE json (admin getters do not unwrap).
        ' ---------------------------------------------------------------------
        getUserProfiles: function(userId as String) as Object
            return m.request("GET", "/admin/users/" + UrlEncode(userId) + "/profiles", invalid)
        end function

        getProfile: function(profileId as String) as Object
            return m.request("GET", "/admin/profiles/" + UrlEncode(profileId), invalid)
        end function

        setProfileRating: function(profileId as String, rating as Integer) as Object
            return m.request("PUT", "/admin/profiles/" + UrlEncode(profileId), { rating: rating })
        end function

        clearProfilePin: function(profileId as String) as Object
            return m.request("DELETE", "/admin/profiles/" + UrlEncode(profileId) + "/pin", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' [S-roku-10 phlix-roku-010] SELF-SERVICE profiles - the user-facing
        ' halves that lived beside these admin routes all along (server
        ' ProfilesController.php, AuthMiddleware only):
        '   GET  /profiles                       -> {profiles:[...]} (own rows)
        '   POST /profiles/{id}/switch           -> 200 re-mints the token pair
        '   POST /profiles/{id}/pin              -> body {pin} (4-or-6 digits;
        '                                            empty string REMOVES)
        '   POST /profiles/{id}/pin/verify       -> body {pin}; 403 mismatch /
        '                                            409 no_pin / 429 limiter
        ' All return the TRANSPORT envelope. Shape judgement (id/pin/adopt)
        ' lives in source/lib/ProfileSwitchLaws.brs where the headless suite
        ' can pin it; these legs stay pure transport, and switchProfile alone
        ' persists custody because the SUCCESS IS a login-shaped payload.
        ' profileId arrives stringified by the caller (never an Integer into
        ' the URL concat).
        ' ---------------------------------------------------------------------
        listUserProfiles: function() as Object
            return m.request("GET", "/profiles", invalid)
        end function

        switchProfile: function(profileId as String) as Object
            ' NO body - the server switches the CALLER's session to an owned
            ' profile (denyUnlessProfileManageable collapses foreign/missing
            ' to a plain 404, and PasswordChangeRequired can still arrive as
            ' a 403 AFTER the switch committed - the scene just surfaces the
            ' envelope error word, never flips state optimistically).
            env = m.request("POST", "/profiles/" + UrlEncode(profileId) + "/switch", invalid)

            ' The re-minted pair must be PERSISTED exactly like login (the
            ' profile claim lives inside the JWT, so the old pair is dead on
            ' arrival for the new profile). MJ-5b / CHECK43 law verbatim:
            ' type-gate every wire lift into the as-String setters.
            if env.ok and type(env.data) = "roAssociativeArray" and type(env.data.access_token) = "roString" then
                m.setToken(env.data.access_token)
                if type(env.data.refresh_token) = "roString" then
                    m.setRefreshToken(env.data.refresh_token)
                end if
                m.user = invalid
                if type(env.data.user) = "roAssociativeArray" then
                    m.user = env.data.user
                end if
            end if

            return env
        end function

        verifyProfilePin: function(profileId as String, pin as String) as Object
            ' The ceremony gate. Rate-limit policy belongs to the server
            ' (5 strikes / 300s per profile) - callers NEVER count attempts
            ' locally; the 429 rides back as a plain !ok envelope.
            return m.request("POST", "/profiles/" + UrlEncode(profileId) + "/pin/verify", { pin: pin })
        end function

        setProfilePin: function(profileId as String, pin as String) as Object
            return m.request("POST", "/profiles/" + UrlEncode(profileId) + "/pin", { pin: pin })
        end function

        ' ------------------------------------------------------------------
        ' [S-roku-45b phlix-roku-075] Self device-session surface (the TV
        ' half of the estate's session-revocation crown feature, shipped
        ' server-side at D-1a/CP-029 and hub-side long before). Both routes
        ' are manifest-verified in tests/fixtures/server-route-manifest.json
        ' (['GET','/api/v1/auth/sessions'] + ['DELETE',
        ' '/api/v1/auth/sessions/{id}']). GET answers 200 with the WHOLE
        ' {sessions:[...]} envelope - callers drill .data.sessions per the
        ' CHECK26 law (never a sub-key the shaper might drop). DELETE
        ' answers 204 on success AND on the caller's own already-gone row,
        ' and 404 "Session not found" for unknown OR foreign ids alike
        ' (deliberately no probe oracle). device_type/device_name are NULL
        ' on server-minted rows today - the surface falls back to the
        ' catalog's generic label, it never fabricates a friendly name the
        ' wire never sent. NEITHER leg is ever cached: the ApiTask
        ' CacheShouldSkip list pins both ops (a stale list after a revoke
        ' would show a spent row; a cached revoke would replay a spent
        ' revocation as a fresh toast).
        ' ------------------------------------------------------------------
        listAuthSessions: function() as Object
            return m.request("GET", "/auth/sessions", invalid)
        end function

        revokeAuthSession: function(sessionId as String) as Object
            return m.request("DELETE", "/auth/sessions/" + UrlEncode(sessionId), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Live TV (F9a). /admin/livetv/* require is_admin+active (AdminMiddleware).
        ' getChannels returns the WHOLE envelope {success,channels:[...]} (admin
        ' getters do not unwrap). getChannelStreamUrl resolves the Bearer-gated 302
        ' from /channels/{id}/stream to the final (unauthenticated) tuner/HLS url so
        ' the Video node - which cannot carry our Bearer - can play it directly.
        ' ---------------------------------------------------------------------
        getChannels: function() as Object
            return m.request("GET", "/admin/livetv/channels", invalid)
        end function

        ' Resolve the channel stream redirect WITH Bearer and return the Location
        ' (the final stream url), or "" on failure. Since M-ROKU-15 this is
        ' DETERMINISTIC: resolveLocation disables the firmware auto-follow, so a
        ' 3xx surfaces as a 3xx and its Location is readable - the old era where
        ' an auto-following firmware returned a 200 with no Location is gone. The
        ' caller plays the returned url directly (Video carries no Bearer), and
        ' no credential is ever re-issued toward it.
        getChannelStreamUrl: function(channelId as String) as String
            return m.resolveLocation("/admin/livetv/channels/" + UrlEncode(channelId) + "/stream")
        end function

        ' Issue a GET and return the 3xx Location header WITHOUT following the
        ' redirect - GUARANTEED by EnableRedirects(false) (M-ROKU-15 custody: the
        ' Bearer-carrying transfer stops at the 3xx; nothing re-issues toward the
        ' Location, whatever host it names). Mirrors sendRaw's roUrlTransfer +
        ' roMessagePort + bounded wait, but reads headers instead of the body.
        ' Sends the same device + Bearer headers.
        resolveLocation: function(path as String) as String
            url = m.baseUrl + "/api/v1" + path

            port = CreateObject("roMessagePort")
            http = CreateObject("roUrlTransfer")
            http.SetPort(port)
            http.SetUrl(url)
            http.RetainBodyOnError(true)
            http.SetTimeout(30000)
            http.EnableEncodings(true)
            http.EnableRedirects(false)

            http.AddHeader("X-Phlix-Device-ID", m.deviceId)
            http.AddHeader("X-Phlix-Device-Name", m.deviceName)
            http.AddHeader("X-Phlix-Device-Type", m.deviceType)
            http.AddHeader("X-Phlix-Client-Version", m.clientVersion)
            if m.token <> "" then http.AddHeader("Authorization", "Bearer " + m.token)
            if m.sessionId <> "" then http.AddHeader("X-Phlix-Session-ID", m.sessionId)

            if Left(url, 6) = "https:" then
                http.SetCertificatesFile("common:/certs/ca-bundle.crt")
                http.InitClientCertificates()
            end if

            if not http.AsyncGetToString() then return ""

            location = ""
            event = wait(35000, port)
            if type(event) = "roUrlEvent" then
                code = event.GetResponseCode()
                if code >= 300 and code < 400 then
                    headers = event.GetResponseHeaders()
                    if headers <> invalid then
                        if headers.DoesExist("Location") then
                            location = headers.Location
                        else if headers.DoesExist("location") then
                            location = headers.location
                        end if
                    end if
                end if
            else
                http.AsyncCancel()
            end if

            if location = invalid then location = ""
            ' MN-24 (review roku__qa): the tuner lane commonly answers with a
            ' RELATIVE Location ("/streams/x.m3u8"). Returning it raw hands the
            ' Video node a scheme-less string it cannot fetch (silent live-TV
            ' breakage). Absolutize against the url that produced the 3xx - the
            ' same ResolveRedirectTarget law sendRaw obeys at :370/:622.
            if location <> "" then location = ResolveRedirectTarget(url, location)
            return location
        end function

        ' ---------------------------------------------------------------------
        ' Health probe (F12a connect flow). Hits {baseUrl}/health DIRECTLY (the
        ' public, unauthenticated health endpoint - NOT /api/v1/health, so it does
        ' NOT go through sendRaw's "/api/v1" concat). Used on first-run connect to
        ' confirm a typed URL is reachable. The caller constructs a fresh
        ' ApiClient(candidateUrl) so this probes the CANDIDATE origin (the shared
        ' client is bound to the old/absent server_url at first run). Uses a short
        ' SYNC GetToString with an ~8s timeout so an unreachable host fails fast;
        ' it runs on the ApiTask thread so a sync wait is safe here. Returns the
        ' parsed JSON body, or invalid on empty/parse-fail/transport error.
        ' ---------------------------------------------------------------------
        ' Probe {baseUrl}/health. M-ROKU-04: returns a CLASSIFIED verdict
        ' instead of invalid-on-any-failure:
        '   { state: "ok", code }                      - healthy Phlix host
        '   { state: "http", code }                   - reachable, but /health
        '       answered non-2xx or a body that is not a healthy Phlix JSON
        '       (the "some servers block /health" class - Connect-anyway rides
        '       on this distinction)
        '   { state: <transport bucket>, code: 0 }    - dns/refused/tls/...
        ' Async + bounded like sendRaw, so the task thread never blocks on an
        ' absent network forever.
        ' RT-040 (review roku__secnet #4): the firmware auto-follow is left
        ' ON here DELIBERATELY, and CHECK48 R1 enforces the exemption — it
        ' convicts if this probe ever grows redirect-off mode. Benign by
        ' construction: this request carries ZERO credentials; the URL that
        ' gets persisted and drives every later send is the user-typed one,
        ' never a Location hop, so no 3xx can re-bind the credentialed lane;
        ' those later sends all ride the M-ROKU-15 manual-hop law. An
        ' http->https /health redirect must keep probing green on a
        ' TLS-fronted host — auto-follow is what makes that true. Codes
        ' outside the arms above (1xx/3xx after following completed) still
        ' land on "unreachable" through ClassifyUrlFailure with started=true
        ' and no fail text. If redirect-off mode is ever added, classify
        ' 1xx/3xx explicitly here and rotate the CHECK48 R1 leg with it.
        probeHealth: function() as Object
            url = m.baseUrl + "/health"

            port = CreateObject("roMessagePort")
            http = CreateObject("roUrlTransfer")
            http.SetPort(port)
            http.SetUrl(url)
            http.RetainBodyOnError(true)
            http.SetTimeout(8000)
            http.EnableEncodings(true)

            if Left(url, 6) = "https:" then
                http.SetCertificatesFile("common:/certs/ca-bundle.crt")
                http.InitClientCertificates()
            end if

            started = http.AsyncGetToString()
            if not started then
                return { state: "bad_url", code: 0 }
            end if

            event = wait(10000, port)
            if type(event) <> "roUrlEvent" then
                http.AsyncCancel()
                return { state: "timeout", code: 0 }
            end if

            code = event.GetResponseCode()
            if code >= 200 and code <= 299 then
                ' RT-034: same cap law as the credential send sites; an
                ' oversized /health body answers "reachable, not healthy" -
                ' the exact bucket malformed JSON already lands in, so no new
                ' state and no new codes.
                if ResponseBodyExceedsCap(event.GetContentLength(), -1) then
                    return { state: "http", code: code }
                end if
                body = event.GetString()
                if body <> invalid and ResponseBodyExceedsCap(-1, Len(body)) then
                    return { state: "http", code: code }
                end if
                parsed = ParseJSON(body)
                if HealthOk(parsed) then
                    return { state: "ok", code: code }
                end if
                return { state: "http", code: code }
            else if code >= 400 then
                ' Reachable and answering - just not healthy. Honest label.
                return { state: "http", code: code }
            end if
            return { state: ClassifyUrlFailure(event.GetFailureReason(), true), code: code }
        end function

        ' Live TV read-only lists (F9b). All return the TRANSPORT envelope;
        ' scenes read the unwrapped payload's programs / recordings / rules
        ' (resp.data.<key> after the ApiTask choke - ENVELOPE LAW).
        getGuide: function() as Object
            return m.request("GET", "/admin/livetv/guide", invalid)
        end function

        getRecordings: function() as Object
            return m.request("GET", "/admin/livetv/recordings", invalid)
        end function

        getSeriesRules: function() as Object
            return m.request("GET", "/admin/livetv/series-rules", invalid)
        end function

        ' [S-roku-39c phlix-roku-043] Windowed guide query for the record-now
        ' chain. GET /admin/livetv/guide accepts channel_id/from/to (Unix
        ' seconds; AdminLiveTvController::listGuide defaults from=time(),
        ' to=+7d), so the PARAMLESS getGuide above starts its window at now
        ' and can never contain the program that is ALREADY airing (its
        ' start_time is in the past). Record-now therefore needs a
        ' query-bearing fetch: the radius comes from the LiveTvGuideWindow
        ' law (a SEARCH window, never a recording duration) and the query
        ' string is concatenated into the path - the photo-album/dashboard
        ' precedent (?library_id=UrlEncode / ?limit=str().trim()).
        getGuideWindow: function(channelId as String, fromTime as Object, toTime as Object) as Object
            query = "/admin/livetv/guide?channel_id=" + UrlEncode(channelId) + "&from=" + str(Int(fromTime)).trim() + "&to=" + str(Int(toTime)).trim()
            return m.request("GET", query, invalid)
        end function

        ' -----------------------------------------------------------------
        ' [S-roku-39 phlix-roku-043/-073] Live TV WRITE surfaces, manifest
        ' pairs verified in tests/fixtures/server-route-manifest.json:
        '   POST   /api/v1/admin/livetv/recordings
        '   DELETE /api/v1/admin/livetv/recordings/{id}
        '   POST   /api/v1/admin/livetv/series-rules
        '   DELETE /api/v1/admin/livetv/series-rules/{id}
        ' (src/Server/Http/Controllers/Admin/AdminLiveTvController.php;
        ' Recorder::deleteRecording keys the recording_id UUID, not the
        ' internal int id.) PLAYBACK TRUTH: completed recordings are
        ' registered as media_items rows (RecordingMediaRegistrar), so
        ' watching a recording rides the existing getItem/
        ' getItemPlaybackInfo chain - the /livetv/recording/{id}/stream
        ' route is Bearer/signed-only (SignedUrlMiddleware) and the Roku
        ' Video component cannot carry a Bearer header, so NOTHING here
        ' resolveLocation's that path. Bodies arrive pre-validated from
        ' source/lib/LiveTvLaws.brs; the task-thread shape law refuses
        ' anything inadmissible BEFORE these methods ever run.
        ' -----------------------------------------------------------------

        ' Schedule one recording. Body shape (server createRecording):
        ' {channel_id string, start_time numeric, end_time numeric,
        '  title?, program_id?, priority?} -> {success, recording}.
        createRecording: function(body as Object) as Object
            return m.request("POST", "/admin/livetv/recordings", body)
        end function

        ' Delete/cancel one recording BY ITS recording_id UUID (Recorder::
        ' deleteRecording(string $recordingId)); 204/JSON success envelope.
        deleteRecording: function(id as String) as Object
            return m.request("DELETE", "/admin/livetv/recordings/" + UrlEncode(id), invalid)
        end function

        ' Add a series rule. Body shape (server createSeriesRule):
        ' {series_id string, channel_id string, title?, priority?,
        '  pre_padding_seconds?, post_padding_seconds?, max_recordings?,
        '  days_ahead?} -> {success, rule}.
        createSeriesRule: function(body as Object) as Object
            return m.request("POST", "/admin/livetv/series-rules", body)
        end function

        ' Delete one series rule by id. (Surface built for the continuation
        ' wave; the guide only ADDS rules today.)
        deleteSeriesRule: function(id as String) as Object
            return m.request("DELETE", "/admin/livetv/series-rules/" + UrlEncode(id), invalid)
        end function

        ' ---------------------------------------------------------------------
        ' SyncPlay (F13 / P8-S4). REST endpoints for group management.
        '
        ' Source citations (phlix-server):
        '   SyncPlayController.php  - HTTP entry points (lines noted below)
        '   SyncPlaySnapshotService.php - listGroups response shape (lines 127-160)
        '   SyncPlayManager.php     - createGroup/joinGroup/leaveGroup return values
        '   GroupState.php          - getState() / serialize() field names
        '   SyncPlay.d.ts (phlix-contracts) - intended contract shapes
        '
        ' Route 1: GET /api/v1/syncplay/groups
        '   -> {groups:[{id, name, member_count, has_password, current_media, is_playing}]}
        '   Source: SyncPlayController.php:65 (listGroups)
        '           SyncPlaySnapshotService.php:127-160 (listGroups returns snake_case)
        '           Contract: SyncPlayGroupListItem (SyncPlay.d.ts:45-52)
        '
        ' Route 2: POST /api/v1/syncplay/groups {name, is_public}
        '   Body: {name:string, is_public?:bool} -- is_public is IGNORED by server
        '   <- {success:true, group:{group_id,group_name,member_count,members:{...},
        '               host_id,current_media_id,current_media_duration,
        '               playback_position,playback_state,queue,created_at,last_activity_at}}
        '   Source: SyncPlayController.php:81-108 (createGroup reads body['name'],body['password'] only)
        '           SyncPlayManager.php:325-373 (createGroup returns $group->getState())
        '           GroupState.php:677-703 (getState() field names)
        '   NOTE: server does NOT return roomId/sessionId/serverUrl at top level.
        '         is_public sent by client is NOT read by server controller.
        '
        ' Route 3: POST /api/v1/syncplay/groups/{id}/join
        '   Body: {password?:string, memberId?:string, memberName?:string}
        '   <- {success:true, group:{group_id,group_name,member_count,members:{...},...}}
        '   Source: SyncPlayController.php:148-175 (joinGroup)
        '           SyncPlayManager.php:396-453 (joinGroup)
        '   NOTE: server does NOT return sessionId or currentState at top level.
        '         Playback state fields are inside group (playback_position,playback_state).
        '
        ' Route 4: POST /api/v1/syncplay/groups/{id}/leave
        '   Body: {memberId?:string}
        '   <- {success:true, message?:string}
        '   Source: SyncPlayController.php:187-211 (leaveGroup)
        '           SyncPlayManager.php:471-509 (leaveGroup)
        '
        ' Route 5: GET /api/v1/syncplay/groups/{id}
        '   <- {group:{group_id,group_name,member_count,members:{...},...}}
        '   Source: SyncPlayController.php:121-136 (getGroup)
        '           SyncPlaySnapshotService.php:171-200 (getGroupState)
        '
        ' WebSocket: ws://{host}:8097/syncplay
        '   (serverUrl is derived client-side from ApiClient baseUrl, not returned by
        '   server; the room itself is joined via wire frames, not the path)
        '   Carrier: the bearer JWT rides the TWO-ENTRY bearer subprotocol handshake
        '   header `Sec-WebSocket-Protocol: bearer, <jwt>` (scheme entry + separate
        '   token entry, not dotted 'bearer.<jwt>'). Estate policy
        '   WEBSOCKET_URL_QUERY_REFUSED is retired for this client by phlix-server
        '   424c14d0 (:8097 now reads both carriers; the legacy ?token= query is
        '   accepted TRANSITIONALLY only while older builds roll out, and a
        '   handshake whose carriers disagree is refused pre-101). An accepted
        '   offered handshake gets a `Sec-WebSocket-Protocol: bearer` echo.
        '   Canonical wording: PlayerScene.BuildSyncPlayWsParts and
        '   phlix-ui src/api/syncplay.ts buildWsUrl.
        '
        ' Contract disagreements to report for phlix-contracts:
        '   1. is_public is NOT tracked by server — not returned in listGroups, not stored
        '   2. createGroup/joinGroup do NOT return sessionId or serverUrl
        '   3. joinGroup response has no top-level currentState; playback state is inside group
        '   4. Contract SyncPlayGroupListItem has no is_public field (correct — server doesn't store it)
        '   5. members is a dict/object (associative array keyed by memberId), not SyncPlayMember[]
        ' ---------------------------------------------------------------------

        ' GET /syncplay/groups -> {groups:[...]}
        getSyncPlayGroups: function() as Object
            return m.request("GET", "/syncplay/groups", invalid)
        end function

        ' POST /syncplay/groups {name,is_public} -> {success,group:{group_id,...}}
        ' NOTE: is_public is sent but NOT read by the server (controller only reads name/password).
        createSyncPlayGroup: function(name as String, isPublic as Boolean) as Object
            return m.request("POST", "/syncplay/groups", { name: name, is_public: isPublic })
        end function

        ' POST /syncplay/groups/{id}/join -> {sessionId,members,currentState}
        joinSyncPlayGroup: function(roomId as String) as Object
            return m.request("POST", "/syncplay/groups/" + UrlEncode(roomId) + "/join", invalid)
        end function

        ' POST /syncplay/groups/{id}/leave -> {message}
        leaveSyncPlayGroup: function(roomId as String) as Object
            return m.request("POST", "/syncplay/groups/" + UrlEncode(roomId) + "/leave", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Parental Controls (P5-S5). Access schedules, tags, and stream limits.
        ' profileId is stringified by the caller before passing here (an Integer
        ' in the path would CRASH). All return the WHOLE json.
        ' ---------------------------------------------------------------------

        ' GET /profiles/{id}/schedules -> {schedules:[...]}
        getProfileSchedules: function(profileId as String) as Object
            return m.request("GET", "/profiles/" + UrlEncode(profileId) + "/schedules", invalid)
        end function

        ' POST /profiles/{id}/schedules {name,start_time,end_time,days_of_week,is_active}
        ' -> {schedule} (the created schedule) or {error}
        createProfileSchedule: function(profileId as String, schedule as Object) as Object
            return m.request("POST", "/profiles/" + UrlEncode(profileId) + "/schedules", schedule)
        end function

        ' DELETE /profiles/{id}/schedules/{scheduleId} -> {message}
        deleteProfileSchedule: function(profileId as String, scheduleId as String) as Object
            return m.request("DELETE", "/profiles/" + UrlEncode(profileId) + "/schedules/" + UrlEncode(scheduleId), invalid)
        end function

        ' GET /profiles/{id}/tags -> {tags:[...]}
        getProfileTags: function(profileId as String) as Object
            return m.request("GET", "/profiles/" + UrlEncode(profileId) + "/tags", invalid)
        end function

        ' POST /profiles/{id}/tags {tag,tag_type} -> {tag} (the created tag)
        createProfileTag: function(profileId as String, tag as Object) as Object
            return m.request("POST", "/profiles/" + UrlEncode(profileId) + "/tags", tag)
        end function

        ' DELETE /profiles/{id}/tags/{tagId} -> {message}
        deleteProfileTag: function(profileId as String, tagId as String) as Object
            return m.request("DELETE", "/profiles/" + UrlEncode(profileId) + "/tags/" + UrlEncode(tagId), invalid)
        end function

        ' GET /profiles/{id}/stream-limits -> {stream_limit:{...}} (whole envelope)
        getProfileStreamLimits: function(profileId as String) as Object
            return m.request("GET", "/profiles/" + UrlEncode(profileId) + "/stream-limits", invalid)
        end function

        ' PUT /profiles/{id}/stream-limits {maxConcurrentStreams} -> {message}
        updateProfileStreamLimits: function(profileId as String, limits as Object) as Object
            return m.request("PUT", "/profiles/" + UrlEncode(profileId) + "/stream-limits", limits)
        end function

        ' ---------------------------------------------------------------------
        ' Playback preferences (R7.1). GET /me/playback/preferences ->
        ' {preferences:{...}} (server: WebPortalRouter::getPlaybackPreferences,
        ' route 'GET /api/v1/me/playback/preferences'; @requires Authentication).
        ' Returns the transport envelope; the ApiTask getPlaybackPreferences op
        ' unwraps .data so the scene reads resp.data.preferences.
        ' ---------------------------------------------------------------------
        getPlaybackPreferences: function() as Object
            return m.request("GET", "/me/playback/preferences", invalid)
        end function

        ' PUT /me/playback/preferences {preferences} -> {message}
        updatePlaybackPreferences: function(preferences as Object) as Object
            return m.request("PUT", "/me/playback/preferences", preferences)
        end function

        ' ---------------------------------------------------------------------
        ' Per-user settings + theme selection (S-roku-41, phlix-roku-038 part
        ' 1). GET /api/v1/users/me/settings -> {settings:{...}} (server:
        ' WebPortalRouter::getUserSettings; @requires Authentication; 401
        ' without a session). The `theme` key rides the same map and is
        ' OMITTED while the user has never chosen one (NULL posture - the
        ' server reads user_profiles.active_theme_id). Returns the transport
        ' envelope; the ApiTask getUserSettings op unwraps .data.
        ' ---------------------------------------------------------------------
        getUserSettings: function() as Object
            return m.request("GET", "/users/me/settings", invalid)
        end function

        ' PUT /api/v1/users/me/settings - the body is the FLAT allowed-key
        ' map (NO {settings:...} wrapper): the server admits only
        ' max_streams, max_bitrate, preferred_audio_language,
        ' preferred_subtitle_language, subtitle_mode, default_content_rating,
        ' transcoding_preferences and theme; unknown keys are silently
        ' dropped, a non-object body answers 400 'The submitted settings
        ' are not valid', and an unknown/invalid theme 400s BEFORE any
        ' write (UserRepository::updateSettings + ThemeSourceRegistry
        ' validation). Success answers {message:'Settings updated.'}.
        ' Clearing is not supported (v1 law), so callers never PUT null.
        ' Mutation - callers MUST run it on the ApiTask thread.
        updateUserSettings: function(settings as Object) as Object
            return m.request("PUT", "/users/me/settings", settings)
        end function

        ' GET /api/v1/themes -> {themes:[{id,name,dark,extends,tokens,
        ' source,builtIn},...]} (server: ThemesController::index,
        ' auth-gated). Built-ins first in colors.css declaration order,
        ' then plugin themes sorted by id - deterministic, so the picker
        ' renders the catalogue without sorting (S-roku-41).
        getThemes: function() as Object
            return m.request("GET", "/themes", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' S280 REMOVED: getNotificationPreferences / updateNotificationPreferences
        ' (GET|PUT /users/me/notifications). The route exists on NEITHER registry —
        ' not phlix-server's ROUTE_MANIFEST (all 400 rails checked via
        ' `make validate-routes`) nor the hub — and the functions had ZERO
        ' callers in source, tests, or docs. A client can call a URL that has
        ' never existed and nothing reddened: that is the S280 gap, closed for
        ' roku by this gate, and this surface died in it rather than being
        ' pinned as a permanent exception (same verdict s280ui/S285 reached for
        ' the no-op send-state placeholders).
        ' ---------------------------------------------------------------------

        ' ---------------------------------------------------------------------
        ' Watch history (R7.1). DELETE /api/v1/users/me/history -> {message}.
        ' Server: WebPortalRouter::clearHistory (route
        ' 'DELETE /api/v1/users/me/history'; @requires Authentication; 401
        ' without a session, 503 when history/profile manager is unconfigured).
        ' Mutation - callers MUST run it on the ApiTask thread (op
        ' 'clearWatchHistory'), never on the render thread.
        ' ---------------------------------------------------------------------
        clearWatchHistory: function() as Object
            return m.request("DELETE", "/users/me/history", invalid)
        end function

        ' ---------------------------------------------------------------------
        ' Detail enrichment (R7.4). Fetch additional data after main item loads:
        ' similar items, trailers, and extras; cast/crew ride the detail
        ' payload (see the getItemCast note below).
        ' ---------------------------------------------------------------------

        ' GET /media/{id}/similar -> {items:[{id,title,posterUrl,year,score,reason}]}
        ' ; the live enrichment wire (CR-1: its only consumer is the DetailScene
        ' "More Like This" overlay). Sibling status after [S-roku-43]: the CR-1
        ' cure (4316872) deleted the getItemTrailers / getItemExtras /
        ' getItemRatings builders for a mix of true and false reasons; this
        ' block now recites the truth. TRUE then and now: the old docblocks
        ' promised shapes the server never sent (trailers/extras as
        ' {items:[{name,url,thumbnail_url}]}, ratings as {ratings:{...}}), the
        ' DetailScene display side fabricated rows from those shapes, and the
        ' ratings read had no UI consumer — fetching live data to render
        ' nothing was dead chrome. FALSE, corrected: the routes ARE registered
        ' (vendored tests/fixtures/server-route-manifest.json @ serverSha
        ' 413765b6, 418 routes: GET /api/v1/media/{id}/trailers, /extras,
        ' /extras/other, /ratings; server Router.php:947-951 extras() family),
        ' and the real DTOs are quoted on the restored builders below. Trailer/
        ' extras PLAYBACK remains url-scheme-bound (local rows ship file://
        ' paths, TMDB rows provider links — neither is a Roku Video source
        ' here), so these reads serve the listing/surface parity other clients
        ' ship (phlix-ui MediaDetail.vue lists /trailers; console surfaces cast
        ' from the detail payload); the DetailScene display halves belong to
        ' the S-roku-43c chain, not to this file.
        getItemSimilar: function(mediaItemId as String) as Object
            return m.request("GET", "/media/" + UrlEncode(mediaItemId) + "/similar", invalid)
        end function

        ' [S-roku-43] RESTORED (CR-1 over-removal tail; finding phlix-roku-044
        ' parity). GET /media/{id}/trailers -> {trailers:[Trailer::toArray...],
        ' count}. Server: ExtrasController::getTrailers (Router.php:947-951
        ' registers the getExtras/getTrailers/getOtherExtras family). Row keys
        ' as shipped: id, media_item_id, title, source ("local"|"tmdb"), url
        ' (local rows are file:// paths — TrailerResolver.php:202 — TMDB rows
        ' provider links), duration (int seconds, 0 = unknown), quality (int
        ' 480/720/1080/2160, 0 = unknown), is_local, file_path ("" for TMDB
        ' rows). Whole-envelope pass-through: callers read resp.data.trailers
        ' after the ApiTask choke (envelope law).
        getItemTrailers: function(mediaItemId as String) as Object
            return m.request("GET", "/media/" + UrlEncode(mediaItemId) + "/trailers", invalid)
        end function

        ' [S-roku-43] RESTORED (same cure as getItemTrailers above).
        ' GET /media/{id}/extras -> {extras:[...], count}: the server-merged
        ' Trailer+Extra set (ExtrasController::getExtras via
        ' TrailerResolver::getAllExtras — array_merge ordered by type priority
        ' then title). Row keys as shipped: the Trailer::toArray set above,
        ' plus "type" on Extra rows ("featurette"|"behind_the_scenes"|
        ' "interview"|"clip"|"deleted_scene"|"trailer"). /extras/other
        ' (Extra-only rows) stays unbuilt until a consumer needs the split.
        getItemExtras: function(mediaItemId as String) as Object
            return m.request("GET", "/media/" + UrlEncode(mediaItemId) + "/extras", invalid)
        end function

        ' getItemRatings stays REMOVED: GET /media/{id}/ratings actually ships
        ' a PLAIN ARRAY of {id, mediaItemId (camelCase on the wire), source,
        ' type, score, votes} (MediaRatingsController::getRatings) — not the
        ' {ratings:{...}} the deleted docblock promised — and the Roku still
        ' has no external-ratings display. setRating/clearRating (the
        ' PUT/DELETE /media/{id}/rating pair above) remain live: the writes
        ' have a consumer, the read does not.

        ' ---------------------------------------------------------------------
        ' R7.4: Detail enrichment.
        ' ---------------------------------------------------------------------

        ' S280 REMOVED, [S-roku-43] DOC-CURRENCY: getItemCast (GET /media/
        ' {id}/cast) stays gone — a credits ROUTE is still unregistered (the
        ' vendored manifest carries only /cast/devices* casting-session routes,
        ' never a per-item credits leg). The old rationale overclaimed: "the
        ' server's HTTP layer emits no `cast` key at any endpoint" is false-
        ' to-disk. GET /media/{id} (server MediaItemController::get ->
        ' MediaItemShaper::shapeDetail; server MediaItemShaper.php:370-371,
        ' :422-424) ships cast:[{name,role,profile_url}], crew:[{name,job,
        ' profile_url}] and trailer_url/trailer_key/trailer_site right on the
        ' detail payload the scene already holds. What S280 lawfully deleted
        ' was the separate 404-fetch and its DisplayCast/DisplayCrew chrome;
        ' the DATA never needed a fetch. Restoring cast/crew/trailer display
        ' on the detail screen therefore rides the existing getItem response
        ' (S-roku-43c chain reads the named keys client-side) — no ApiClient
        ' builder is owed for cast, and if a credits route ever ships
        ' (W19 routes-or-removal audit), re-add from git history against the
        ' manifest entry, never from the old URL.
        ' Audiobooks (R7.6). All /audiobooks/* JSON routes are Bearer-gated and
        ' return the WHOLE envelope; the scene reads the named key.
        ' ---------------------------------------------------------------------

        ' GET /audiobooks?limit&offset -> {audiobooks:[...],total,limit,offset}
        ' Returns the whole {items,total,limit,offset} envelope (managers read .items).
        getAudiobooks: function(options = {} as Object) as Object
            limit = 50
            offset = 0
            if options.DoesExist("limit") then limit = options.limit
            if options.DoesExist("offset") then offset = options.offset
            if options.DoesExist("startIndex") then offset = options.startIndex

            params = []
            params.push("limit=" + str(limit).trim())
            params.push("offset=" + str(offset).trim())

            query = "?" + JoinStrings(params, "&")
            return m.request("GET", "/audiobooks" + query, invalid)
        end function

        ' GET /audiobooks/{id} -> server payload {audiobook:{...}} ; returns the
        ' UNWRAPPED audiobook (invalid on failure). ENVELOPE LAW: the payload
        ' rides at .data. The payload also carries signer-minted stream_url /
        ' read_url (AudiobookController) that the player scene consumes.
        getAudiobook: function(audiobookId as String) as Object
            env = m.request("GET", "/audiobooks/" + UrlEncode(audiobookId), invalid)
            if env = invalid or not env.ok then return invalid
            payload = UnwrapApiEnvelope(env)
            if payload <> invalid and payload.audiobook <> invalid then
                return payload.audiobook
            end if
            return invalid
        end function

        ' GET /audiobooks/{id}/chapters -> {chapters:[...]} ; returns whole json.
        getAudiobookChapters: function(audiobookId as String) as Object
            return m.request("GET", "/audiobooks/" + UrlEncode(audiobookId) + "/chapters", invalid)
        end function

        ' GET /audiobooks/{id}/progress -> {position_ms,current_chapter_index} ; whole json.
        getAudiobookProgress: function(audiobookId as String) as Object
            return m.request("GET", "/audiobooks/" + UrlEncode(audiobookId) + "/progress", invalid)
        end function

        ' POST /audiobooks/{id}/progress {position_ms,current_chapter_index} -> {message}
        saveAudiobookProgress: function(audiobookId as String, positionMs as LongInteger, currentChapterIndex as Integer) as Object
            return m.request("POST", "/audiobooks/" + UrlEncode(audiobookId) + "/progress", {
                position_ms: positionMs
                current_chapter_index: currentChapterIndex
            })
        end function
    }

    ' roDeviceInfo provides device identification per the ifDeviceInfo interface
    ' See: https://developer.roku.com/dev/docs/ifdeviceinfo
    deviceInfo = CreateObject("roDeviceInfo")

    ' Use GetChannelClientId() for stable per-device, per-channel identifier
    ' This replaces the old Rnd-based ID that collided on factory-reset devices
    ' Clear any stale Rnd-based device_id (migration for never-shipped channel)
    obj.deviceId = deviceInfo.GetChannelClientId()
    GetStorage().set("device_id", obj.deviceId)

    ' Use real device name from firmware (e.g., "Roku 2 XD", "Roku Ultra")
    obj.deviceName = deviceInfo.GetModelDisplayName()

    ' M-ROKU-11: channel identity is firmware-derived (roAppInfo via
    ' ChannelInfo() in AppContext.brs) — never a client-side literal. The
    ' three sendRaw sites stamp it as X-Phlix-Client-Version.
    obj.clientVersion = GetChannelVersion()

    return obj
end function