' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/ApiTask.brs

' copyright 2026 Joe Huss
'
'
'
' ===========================================
' ApiTask - generic SceneGraph Task node
' Runs ONE API operation on its own task thread so the blocking wait() in
' ApiClient.sendRaw no longer runs on the render thread. Scenes set the
' `request` assocarray, set control="run", and observe `response`.
'
' THREAD RULE: this function runs on the task thread; it may ONLY read its own
' m.top.request and write m.top.response. It must NOT touch UI/parent nodes.
' Only assocarray/string/number data crosses the thread boundary (ApiClient
' returns parsed-JSON assocarrays - safe).
'
' ENVELOPE LAW (docs/api-envelope.md): this task is THE single choke where a
' transport envelope {status,ok,data,error} from ApiClient.request()/login()
' is unwrapped - exactly once, via ApplyEnvelope below - before crossing to
' the render thread. Every branch answers with
'     { op, ok, data = SERVER PAYLOAD (or the documented key inside it),
'       error, requestId? }
' so scenes consume `resp.ok` + `resp.data.<serverKey>` and never touch
' transport framing. A branch that leaks the raw envelope re-introduces the
' silent-empty-render bug class 2c119f9 created; CHECK 26 reddens it.
' ===========================================

' R5.9: Response cache constants (Bounded LRU cache scoped to Task's m.api).
' TTL of 60 seconds reduces re-fetching when re-entering a library within a
' short window. Server does NOT send ETag/Last-Modified on API endpoints, so
' conditional requests (If-None-Match) are not possible — cache is TTL-only.

sub Init()
    m.top.functionName = "ExecRequest"
end sub

' ---------------------------------------------
' R5.9: Endpoints excluded from caching
' ---------------------------------------------
' Playback info: highly dynamic, changes with position, user seek, etc.
' Session endpoints: createSession, reportProgress, completeSession — these
'   mutate server-side state and should never be cached.
' Health probe: used for connectivity checks, must always reflect current state.
' Auth check: session validation must reflect current server state.
' ---------------------------------------------
function CacheShouldSkip(op as String) as Boolean
    if op = "getItemPlaybackInfo" return true
    if op = "createSession" return true
    if op = "reportProgress" return true
    if op = "completeSession" return true
    if op = "probeHealth" return true
    if op = "checkAuth" return true
    if op = "checkAuthHub" return true
    if op = "login" return true
    if op = "logout" return true
    ' [S-roku-09] Quick Connect pairing state is one-shot and server-side:
    ' an initiate mint, every status tick, and the token exchange must all
    ' hit the network fresh — a cached "pending" would freeze a pairing, and
    ' a cached exchange response would replay a spent secret.
    if op = "quickConnectInitiate" return true
    if op = "quickConnectStatus" return true
    if op = "quickConnectToken" return true
    if op = "saveAudiobookProgress" return true
    ' Settings mutations must never be cached: the preferences read must reflect
    ' the freshest server state after a PUT, and clearWatchHistory is a mutation
    ' whose success the user must see confirmed on every press.
    if op = "getPlaybackPreferences" return true
    if op = "clearWatchHistory" return true
    ' [S-roku-10 phlix-roku-010] Self-service profile switch is a state
    ' machine, never a cacheable read: the list's is_active flags mark the
    ' profile the CURRENT token is bound to (they move the instant a switch
    ' re-mints the pair, so a cached list would show a stale active row);
    ' the switch itself re-mints session state and must hit the network;
    ' and a cached PIN-verify would replay a verdict past the server's own
    ' 5-per-300s limiter, silently bypassing the ceremony every time.
    if op = "listUserProfiles" return true
    if op = "switchProfile" return true
    if op = "verifyProfilePin" return true
    if op = "setProfilePin" return true
    ' [S-roku-47 phlix-roku-077] The marker write pair is mutation, never a
    ' cacheable read: a cached create would replay a save toast over a request
    ' that never hit the server, and the list read must reflect the freshest
    ' post-write state every time the panel opens.
    if op = "createMarker" return true
    if op = "deleteMarker" return true
    if op = "getItemMarkers" return true
    ' [S-roku-45b phlix-roku-075] Self device-session state: a successful
    ' revoke RE-LISTS for server truth, so a cached list would keep showing
    ' the spent row; and a cached revoke would replay a spent revocation as
    ' a fresh success toast. Both ops never cached.
    if op = "listAuthSessions" return true
    if op = "revokeAuthSession" return true
    ' [S-roku-41 phlix-roku-038 part 1] The per-user settings ceremony: the
    ' theme-carrying read must reflect the freshest server state after a PUT
    ' (last-write-wins is ratified estate-wide), a cached updateUserSettings
    ' would replay a spent save as a fresh success toast, and the catalogue
    ' read rides the picker-open — a cached theme list could offer an id the
    ' server has since uninstalled. All three never cached.
    if op = "getUserSettings" return true
    if op = "updateUserSettings" return true
    if op = "getThemes" return true
    ' [S-roku-39 phlix-roku-043/-073] The live-tv write surfaces are
    ' MUTATIONS: a cached replay would answer a ghost success over a request
    ' that never hit the server, and a cached DELETE would tombstone a fresh
    ' row the next schedule re-mints. Never cached.
    if op = "createLiveTvRecording" return true
    if op = "deleteLiveTvRecording" return true
    if op = "createLiveTvSeriesRule" return true
    if op = "deleteLiveTvSeriesRule" return true
    return false
end function

' ---------------------------------------------
' R5.9: LRU cache helpers (operate on m.api.m_responseCache)
' Each entry: { data: <response>, expiresAt: <epoch seconds> }
'
' S-roku-32 [phlix-roku-034] STRICT-MIRROR LAW: m_responseCacheOrder is a
' deduplicated recency list over m_responseCache — a key appears in it at most
' once, and every path that removes a key from the map removes it from the
' order list too. CacheOrderRemove/CacheOrderTouch are the only sanctioned
' mutators of the order array; the old blind push/delete paths let the list
' grow unboundedly with duplicates and retain keys already gone from the map.
' ---------------------------------------------

' Current Unix epoch seconds — the cache clock leaf.
' [S-roku-32] AsSeconds() is the documented roDateTime epoch-seconds API
' (Roku docs type it Integer; consumed numerically here, boxed width
' irrelevant) and the headless brs interpreter implements it — so the 60s
' TTL and LRU laws now carry real headless pins
' (tests/unit/ContentIdGuard.test.brs). The former SinceEpochTime()
' appears in no Roku docs and throws unimplemented in brs (measured): the
' old lines could never run headless, and moving to a documented API is
' exactly what made these pins possible. Declared Dynamic because every
' consumer only compares/adds the value as a number.
function CacheNowSeconds() as Dynamic
    dateTime = CreateObject("roDateTime")
    return dateTime.AsSeconds()
end function

' Removes every occurrence of key from the order array. Reverse walk:
' delete(i) shifts later elements left, so scanning backwards never skips
' a duplicate.
sub CacheOrderRemove(client as Object, key as String)
    order = client.m_responseCacheOrder
    if order = invalid then return
    i = order.count() - 1
    while i >= 0
        if order[i] = key then order.delete(i)
        i = i - 1
    end while
end sub

' Marks key as most-recently-used: removes any existing occurrence first,
' then pushes exactly once, so the order array never accumulates duplicates.
sub CacheOrderTouch(client as Object, key as String)
    CacheOrderRemove(client, key)
    if client.m_responseCacheOrder = invalid then client.m_responseCacheOrder = []
    client.m_responseCacheOrder.push(key)
end sub

' Returns cached response data if valid (not expired), otherwise invalid.
' On valid hit, moves key to end of m_responseCacheOrder (most recently used).
' On expiry, prunes the dead key from the order array too (strict mirror).
function CacheTryGet(client as Object, method as String, path as String) as Object
    if client.m_responseCache = invalid then return invalid

    key = method + ":" + path
    if not client.m_responseCache.DoesExist(key) then return invalid

    entry = client.m_responseCache[key]
    now = CacheNowSeconds()
    if now >= entry.expiresAt then
        ' Expired — evict from map AND order array, return invalid.
        client.m_responseCache.delete(key)
        CacheOrderRemove(client, key)
        return invalid
    end if

    ' Valid hit: update LRU order (deduped — a hit never grows the list).
    CacheOrderTouch(client, key)
    return entry.data
end function

' Stores response in cache with TTL. Evicts LRU entry if at capacity.
' Only call this AFTER a successful API response.
sub CacheStore(client as Object, method as String, path as String, data as Object)
    if client.m_responseCache = invalid then
        client.m_responseCache = {}
        client.m_responseCacheOrder = []
    end if

    key = method + ":" + path
    now = CacheNowSeconds()

    ' Evict LRU entry if at capacity (skip if key already exists — refresh).
    ' Bounded LRU cache: capacity of 50 entries, 60s TTL.
    ' [S-roku-32] Eviction pops until it finds a live map key: dead keys
    ' (expired/invalidated while still sitting in the order list) are consumed
    ' and skipped, so the map can never exceed capacity.
    if client.m_responseCache.count() >= 50 and not client.m_responseCache.DoesExist(key) then
        order = client.m_responseCacheOrder
        while client.m_responseCache.count() >= 50
            if order = invalid or order.count() = 0 then exit while
            oldest = order.shift()
            if client.m_responseCache.DoesExist(oldest) then
                client.m_responseCache.delete(oldest)
            end if
        end while
    end if

    client.m_responseCache[key] = {
        data: data
        expiresAt: now + 60
    }
    CacheOrderTouch(client, key)
end sub

' ---------------------------------------------
' R5.9: Cache invalidation by mutation type
' ---------------------------------------------

    ' Invalidate list endpoints that may change after favorite/rating mutations.
    ' itemId is optional — if provided, also invalidate that specific item.
    sub CacheInvalidateItem(client as Object, itemId as String)
        if client.m_responseCache = invalid then return

        toDelete = []

        ' Invalidate library items lists (they include user_data with favorite/rating).
        for each key in client.m_responseCache
            if Instr(1, key, "GET:/media") > 0 or Instr(1, key, "GET:/libraries") > 0 then
                toDelete.push(key)
            end if
        end for

        ' R5.4: Invalidate favorites list when items are added/removed.
        ' Without this, the stale cache returns the old list causing index-shift bugs
        ' where items appear "lost" after unfavorite (client has old ContentNode with
        ' more children than m.results).
        for each key in client.m_responseCache
            if Instr(1, key, "GET:/users/me/favorites") > 0 then
                toDelete.push(key)
            end if
        end for

    ' Invalidate specific item if provided.
    if itemId <> invalid and itemId <> "" then
        ' [RT-093 W16L5] Encoded to the same shape ApiTask caches under and
        ' ApiClient requests: identity for every id the law admits, and the
        ' hostile SURVIVOR shapes (a delimiter-bearing key that reached the
        ' cache before this era) can never collide with a reshaped path.
        toDelete.push("GET:/media/" + UrlEncode(itemId))
        ' Invalidate playback info too (changes with user state).
        toDelete.push("GET:/media/" + UrlEncode(itemId) + "/playback-info")
    end if

    for each key in toDelete
        ' Strict mirror: a map delete also prunes the order array (S-roku-32).
        client.m_responseCache.delete(key)
        CacheOrderRemove(client, key)
    end for
end sub

' Invalidate scan-affected endpoints: library items and continue-watching.
sub CacheInvalidateScan(client as Object)
    if client.m_responseCache = invalid then return

    toDelete = []

    ' Invalidate media lists and library lists.
    for each key in client.m_responseCache
        if Instr(1, key, "GET:/media") > 0 or Instr(1, key, "GET:/libraries") > 0 then
            toDelete.push(key)
        end if
    end for

    ' Invalidate continue-watching (scan may mark items as fully watched).
    for each key in client.m_responseCache
        if Instr(1, key, "GET:/me/continue-watching") > 0 then
            toDelete.push(key)
        end if
    end for

    for each key in toDelete
        ' Strict mirror: a map delete also prunes the order array (S-roku-32).
        client.m_responseCache.delete(key)
        CacheOrderRemove(client, key)
    end for
end sub

' Derives the ok flag from an ApiClient response.
' ENVELOPE LAW (see header): the canonical inputs are transport envelopes.
' - Wrapped helpers return the full {status,ok,data,error} envelope from
'   request()/login(). In this case data.ok is the HTTP-level ok (true for
'   200-299).
' - Unwrapped helpers return just the extracted data (array or object). We infer
'   ok from whether data is present and, for objects, whether data.success is false.
' - Arrays are always "ok" (a valid empty [] means success).
function DeriveResponseOk(data as Object) as Boolean
    if data = invalid then return false

    ' Wrapped helper: data is the full envelope from request() with .ok field
    if type(data) = "roAssociativeArray" and data.DoesExist("ok") then
        if data.ok = false then return false
        ' HTTP ok - now check for API-level {success: false} OR {error: ...} in data.data
        if type(data.data) = "roAssociativeArray" then
            if data.data.DoesExist("success") then
                return (data.data.success <> false)
            end if
            ' Admin actions return {error: "..."} on failure (no success key)
            ' M-ROKU-12: never `data.data.error <> ""` on the raw value - a
            ' hostile {"error":{...}} body makes that compare raise on the
            ' task thread. WireErrorPresent classifies without touching a
            ' String operator on a non-String.
            if data.data.DoesExist("error") and WireErrorPresent(data.data.error) then
                return false
            end if
        end if
        return true
    end if

    ' Unwrapped helper: data is the extracted payload (array or object)
    if type(data) = "roArray" then return true   ' arrays are valid data

    if type(data) = "roAssociativeArray" then
        ' Object payload - check for API-level success flag
        if data.DoesExist("success") then
            return (data.success <> false)
        end if
        return true
    end if

    return false
end function

' Extracts the error STRING from an ApiClient response envelope.
' For wrapped helpers, error is at data.error; API-level
' {success:false,message:"..."} / {error:"..."} bodies carry it at
' data.data.message / data.data.error.
' M-ROKU-12 (review roku__exploiter M1): this is THE task-thread choke - every
' scene-facing envelope error rides its return value, so the function is
' only honest if the return is guaranteed String. The wire key may legally be
' ANY JSON type when the server is hostile ({"error":123} / {"error":{...}});
' the old raw `data.error <> ""` compare + `return data.error` raised a type
' mismatch on the task thread, bricking the task. SafeErrorMessage() types
' every candidate; a malformed (non-String) value degrades to "" so scenes
' show their cataloged generic failure text instead of dying.
function DeriveResponseError(data as Object) as String
    if data = invalid then return ""
    if type(data) = "roAssociativeArray" and data.DoesExist("ok") then
        ' Wrapped helper - error is in the envelope
        candidate = SafeErrorMessage(data.error, "")
        if candidate <> "" then
            return candidate
        end if
        ' Check for API-level {success:false,message:"..."} / {error:"..."} in data.data
        if type(data.data) = "roAssociativeArray" then
            candidate = SafeErrorMessage(data.data.message, "")
            if candidate <> "" then
                return candidate
            end if
            candidate = SafeErrorMessage(data.data.error, "")
            if candidate <> "" then
                return candidate
            end if
        end if
    end if
    return ""
end function

' Presence test for a wire error value that never performs a String
' operator on a non-String (M-ROKU-12 crash class). A malformed
' (non-String, non-invalid) error value still counts as a failure signal -
' it must never count as success.
function WireErrorPresent(value as Object) as Boolean
    if value = invalid then return false
    t = type(value)
    if t = "roString" or t = "String" then
        return value.Trim() <> ""
    end if
    return true
end function

' ENVELOPE LAW choke (docs/api-envelope.md): record one transport envelope
' onto the scene-facing task response, unwrapping the server payload
' EXACTLY ONCE. Every op branch that receives the full
' {status,ok,data,error} envelope from ApiClient MUST go through here
' instead of assigning result.data/ok/error by hand.
' Unwrapped-helper pass-through (getMe-style: the method already returned
' the payload or invalid) keeps working: UnwrapApiEnvelope hands non-
' envelopes through untouched and DeriveResponseOk infers ok from
' presence, as before.
sub ApplyEnvelope(result as Object, env as Object)
    result.data = UnwrapApiEnvelope(env)
    result.ok = DeriveResponseOk(env)
    result.error = DeriveResponseError(env)
    ' S-roku-56 [phlix-roku-083]: mirror the HTTP status across the
    ' task boundary so failure branches can tell an answered 401/403
    ' (a verdict on the token) from a transport bucket or a 5xx (a
    ' verdict on the server). Guarded on the transport-envelope
    ' predicate UnwrapApiEnvelope itself uses (status AND ok both
    ' present), nested because `and` is not short-circuit and a
    ' method call must not share a condition line with its own
    ' existence test. status is deliberately ABSENT-by-default, not
    ' 0 at the :435 init: the early-refusal paths (ContentIdRequest-
    ' Refused, checkAuth's direct field writes) never sent HTTP, and
    ' a blanket status:0 would lie "transport failed" for them -
    ' absent keeps "no HTTP answer" distinct and routes readers to
    ' the fail-safe keep branch. Additive for every existing
    ' consumer: key only ever appears when an envelope carried it.
    if type(env) = "roAssociativeArray"
        if env.DoesExist("status") and env.DoesExist("ok")
            result.status = env.status
        end if
    end if
end sub

' =============================================
' RT-093 [W16L5, review roku__exploiter #2] Request-dict content-id law.
'
' Server-RETURNED ids travel inside request dicts: scenes copy them out of
' API payloads (grid rows, rail rows, similar lists, the deep-link getItem
' response, the up-next wrapper). The scene gates judge them at routing
' time; this is the TRANSPORT choke every dispatch passes anyway, so an id
' that somehow slipped a producer gate still cannot (a) reshape the wire
' path, (b) poison the cache-custody key built from the same value, or
' (c) raise the task-thread Type Mismatch — the String + non-String
' concat at "/media/" + req.itemId that fires BEFORE m.top.response is
' written, leaving every caller-side mutationPending/playPending guard
' latched forever with no response to unhitch it.
'
' Pure by law (headless-pinned in tests/unit/ContentIdGuard.test.brs
' through the harness door — the RT-092 helper-family precedent): no
' m.top, no network, no storage. The refusal is DATA (ok stays false +
' a token), never prose: GetErrorMessage suppresses unknown tokens to
' the generic catalog caption (M-ROKU-03), so no user-visible string is
' minted here and no new wire code crosses the contract boundary (this
' result never leaves the task node).
' =============================================

' True for the ops whose request dict carries an id that interpolates into
' a server path. Field naming: every gated op uses itemId except
' reportProgress (mediaItemId), getCollection (collectionId) and the two
' collection writes (collectionId AND itemId).
function OpCarriesContentId(op as Dynamic) as Boolean
    if type(op) <> "roString" and type(op) <> "String" then return false
    o = op
    return o = "getItem" or o = "getItemPlaybackInfo" or o = "getTrickplay" or o = "getItemSimilar" or o = "startTranscode" or o = "favorite" or o = "unfavorite" or o = "setRating" or o = "clearRating" or o = "markWatched" or o = "markUnwatched" or o = "like" or o = "reportProgress" or o = "getCollection" or o = "addToCollection" or o = "removeFromCollection" or o = "createMarker" or o = "deleteMarker" or o = "getItemMarkers" or o = "getItemTrailers" or o = "getItemExtras" or o = "searchSubtitles" or o = "downloadSubtitle" or o = "updatePlaylist" or o = "deletePlaylist"
end function

' The refusal token is DATA, pinned behind a named pure getter exactly like
' the CHECK43-era WireErrorMessageMax() precedent: a bare string literal on
' a `.error` line is the scan shape this family convicts (no path
' exemptions, no comment escapes), and the honest cure for a PINNED token
' is the pinned getter, never a token-splitting dodge.
function InvalidContentIdReason() as String
    return "invalid_content_id"
end function

' True when the request carries an id op whose id field fails the shape
' law. Absence IS failure: an op that must carry an id but does not is
' hostile or broken and refuses as honestly as a delimiter-bearing one.
' Non-content-id ops are inert — the gate cannot over-convict the rest
' of the dispatch.
function ContentIdRequestRefused(req as Object) as Boolean
    if req = invalid or type(req) <> "roAssociativeArray" then return false
    if not OpCarriesContentId(req.op) then return false
    if req.op = "reportProgress" then
        return not IsSafeContentId(req.mediaItemId)
    end if
    if req.op = "getCollection" then
        return not IsSafeContentId(req.collectionId)
    end if
    if req.op = "updatePlaylist" or req.op = "deletePlaylist" then
        return not IsSafeContentId(req.collectionId)
    end if
    if req.op = "addToCollection" or req.op = "removeFromCollection" then
        if not IsSafeContentId(req.collectionId) then return true
    end if
    return not IsSafeContentId(req.itemId)
end function

sub ExecRequest()
    ' R1.6: Invalidate the Storage read cache so we re-read the freshest values
    ' from the registry. This is the ONLY ResetCachedStorage call per Task run —
    ' all subsequent GetStorage().get() calls within this execution (GetApiClient's
    ' three token reads, any other storage reads) hit the in-memory cache, not NVRAM.
    ResetCachedStorage(false)

    ' R1.6: Build the ApiClient ONCE and reuse it for all operations on this Task.
    ' Previously each if-branch called GetApiClient() fresh → 3 NVRAM reads per call.
    ' Caching it here means 3 reads total for the entire Task lifetime instead of
    ' 3 × number_of_operations.
    if m.api = invalid then
        m.api = GetApiClient()
        ' R5.9: Initialize response cache on the shared ApiClient. The cache is
        ' scoped to this Task node's lifetime (m.api lives across operations).
        m.api.m_responseCache = {}
        m.api.m_responseCacheOrder = []
    end if

    api = m.api
    req = m.top.request
    result = { op: "", ok: false, data: invalid, error: "" }

    if req <> invalid and req.op <> invalid then
        result.op = req.op
        ' Echo an optional caller-supplied request id so scenes that run
        ' one-shot task nodes in parallel (HomeScene/LibraryScene pattern) can
        ' discard stale responses that finish after a newer request replaced
        ' them. Pure data pass-through - no behavior change when absent.
        ' [S-roku-09 r1 M1] The predicate is shared law in
        ' source/lib/QuickConnectLaws.brs so the unit suite pins exactly what
        ' this arm evaluates (the pairing belt's stale-frame discard depends
        ' on this echo; Check 102 pins the arm and the write).
        if QuickConnectEchoCarries(req) then
            result.requestId = req.requestId
        end if

        if ContentIdRequestRefused(req) then
            ' [RT-093 W16L5] First arm: an id-carrying op whose id fails the
            ' shape law never reaches concat, cache custody or the network.
            ' result.ok stays at its initialised false; the single response
            ' sink at the foot of this sub still lands (that landing IS the
            ' cure for the latch-forever class) and every caller's !ok arm
            ' runs its existing honest failure path.
            result.error = InvalidContentIdReason()
            print "ApiTask: content-id shape law refused this request"
        else if QuickConnectRequestRefused(req) then
            ' [S-roku-09 phlix-roku-011] Quick Connect shape law: a status or
            ' token request whose code (or token secret) cannot be a pairing
            ' the server ever minted is refused here — no concat, no cache
            ' custody, no network. Same single-sink landing as the content-id
            ' arm above; result.ok stays false and the scene's failure arm
            ' speaks.
            result.error = QuickConnectInvalidReason()
            print "ApiTask: quick-connect shape law refused this request"
        else if ProfileSwitchRequestRefused(req) then
            ' [S-roku-10 phlix-roku-010] Self-service profile shape law: a
            ' switchProfile/verifyProfilePin/setProfilePin request without a
            ' non-empty string profileId (or, for the PIN legs, a pin the
            ' server could never accept) never reaches the URL concat or the
            ' network. Same single-sink landing as the arms above.
            result.error = ProfileSwitchInvalidReason()
            print "ApiTask: profile-switch shape law refused this request"
        else if DeviceSessionsRequestRefused(req) then
            ' [S-roku-45b phlix-roku-075] Device-session shape law: a
            ' revokeAuthSession request without a non-empty string sessionId
            ' never reaches the URL concat or the network (the id can be
            ' absent, boxed-wrong-typed, or whitespace - the 204-vs-404 wire
            ' asymmetry makes a garbage concat worth a refusal, not a
            ' request). Same single-sink landing as the arms above.
            result.error = DeviceSessionsInvalidReason()
            print "ApiTask: device-session shape law refused this request"
        else if LiveTvWriteRequestRefused(req) then
            ' [S-roku-39 phlix-roku-043/-073] Live-tv write shape law: a
            ' createRecording/createLiveTvSeriesRule without an admissible
            ' body, or a deleteLiveTvRecording/deleteLiveTvSeriesRule without
            ' a non-empty trimmed string id, never reaches the URL concat or
            ' the body send. Same single-sink landing as the arms above.
            result.error = LiveTvWriteInvalidReason()
            print "ApiTask: live-tv write shape law refused this request"
        else if req.op = "getLibraries" then
            ' R5.9: Cache at request level (full envelope, unwrap on both hit
            ' and miss). ENVELOPE LAW + scene contract: HomeScene/LibraryAdmin
            ' Scene consume result.data AS the libraries ARRAY, so after the
            ' single transport unwrap this branch drills one further level
            ' into the server payload {libraries:[...]} (documented op shape
            ' in docs/api-envelope.md).
            cachedResp = CacheTryGet(api, "GET", "/libraries")
            if cachedResp = invalid then
                cachedResp = api.request("GET", "/libraries", invalid)
                if DeriveResponseOk(cachedResp) then
                    CacheStore(api, "GET", "/libraries", cachedResp)
                end if
            end if
            ApplyEnvelope(result, cachedResp)
            if result.ok then
                if result.data <> invalid and result.data.libraries <> invalid then
                    result.data = result.data.libraries
                else
                    result.data = []
                end if
            end if
        else if req.op = "getLibraryItems" then
            ' R5.9: Cache at request level using same query-string logic as ApiClient.
            opts = req.options
            if opts = invalid then opts = {}
            limit = GetPageSize() ' ROK-S4
            offset = 0
            if opts.DoesExist("limit") then limit = opts.limit
            if opts.DoesExist("offset") then offset = opts.offset
            if opts.DoesExist("startIndex") then offset = opts.startIndex
            params = []
            if opts.DoesExist("parentId") then
                params.push("parentId=" + UrlEncode(opts.parentId))
            else
                params.push("libraryId=" + UrlEncode(req.libraryId))
                params.push("topLevel=1")
            end if
            params.push("limit=" + str(limit).trim())
            params.push("offset=" + str(offset).trim())
            if opts.DoesExist("sort") then params.push("sort=" + UrlEncode(opts.sort))
            if opts.DoesExist("order") then params.push("order=" + UrlEncode(opts.order))
            ' genres[]: the server reads this filter with is_array($query['genres'])
            ' (phlix-server src/Server/WebPortal/WebPortalRouter.php
            ' extractMediaQueryParams - a SCALAR `genres=` is silently dropped).
            ' Emit the PHP bracket-array form `genres%5B%5D=<value>` once per
            ' element - byte-identical to what phlix-ui's URLSearchParams sends -
            ' so $_GET/parse_str hydrate a real array on both HTTP stacks.
            if opts.DoesExist("genres") and opts.genres <> invalid
                genreList = opts.genres
                if type(genreList) = "roArray" then
                    for each g in genreList
                        if g <> invalid and g <> "" then
                            params.push("genres%5B%5D=" + UrlEncode(g))
                        end if
                    end for
                else
                    params.push("genres%5B%5D=" + UrlEncode(genreList))
                end if
            end if
            ' NOTE: there is deliberately NO `letter=` param here. GET /media
            ' accepts no letter filter (WebPortalRouter::extractMediaQueryParams);
            ' the old scalar `letter=` was ignored server-side, so A-Z jumps
            ' silently re-showed page 1. Letter navigation routes through the
            ' cumulative offsets of GET /media/letter-index (see getLetterIndex
            ' op + LibraryScene.OnLetterSelected).
            if opts.DoesExist("search") then params.push("search=" + UrlEncode(opts.search))
            cachePath = "/media?" + JoinStrings(params, "&")
            cachedResp = CacheTryGet(api, "GET", cachePath)
            if cachedResp <> invalid then
                ' ENVELOPE LAW: cachedResp is the {status,ok,data,error}
                ' transport envelope; ApplyEnvelope unwraps it once so scenes
                ' read the server payload at result.data level (resp.data.items).
                ApplyEnvelope(result, cachedResp)
            else
                resp = api.request("GET", cachePath, invalid)
                ApplyEnvelope(result, resp)
                if result.ok then
                    CacheStore(api, "GET", cachePath, resp)
                end if
            end if
        else if req.op = "getItem" then
            ' R5.9: Cache at request level. Scene contract (Home/Detail/Player/
            ' PhlixApp deep link): result.data IS the item OBJECT, so after the
            ' single transport unwrap this branch drills one further level into
            ' the server payload {item:{...}} (documented in docs/api-envelope.md).
            ' [RT-093 W16L5] UrlEncode is identity on every id the gate above
            ' admits; wrapping here keeps the cache-custody key in lockstep
            ' with the encoded request path ApiClient sends and the shape
            ' CacheInvalidateItem deletes (a missplit would strand entries).
            cachePath = "/media/" + UrlEncode(req.itemId)
            cachedResp = CacheTryGet(api, "GET", cachePath)
            if cachedResp = invalid then
                cachedResp = api.request("GET", cachePath, invalid)
                if DeriveResponseOk(cachedResp) then
                    CacheStore(api, "GET", cachePath, cachedResp)
                end if
            end if
            ApplyEnvelope(result, cachedResp)
            if result.ok then
                if result.data <> invalid and result.data.item <> invalid then
                    result.data = result.data.item
                else
                    result.data = invalid
                end if
            end if
        else if req.op = "getItemPlaybackInfo" then
            ApplyEnvelope(result, api.getItemPlaybackInfo(req.itemId))
        else if req.op = "getTrickplay" then
            ' [S-roku-12, phlix-roku-013] Trickplay scrub metadata. Deliberately
            ' UNCACHED unlike the item reads: the server signs these URLs per
            ' request and the .bif presence can flip between plays (a job
            ' completing), so a task-lifetime cache would strand a stale
            ' signed URL or a stale absence. The shape law above already
            ' refused any hostile itemId before this concat.
            ApplyEnvelope(result, api.getTrickplay(req.itemId))
        else if req.op = "getItemSimilar" then
            ApplyEnvelope(result, api.getItemSimilar(req.itemId))
        else if req.op = "getItemTrailers" then
            ' [S-roku-43c phlix-roku-044] Detail enrichment read (part 2/2 of
            ' S-roku-43; the ApiClient leg landed in part 1 f08175fe). GET
            ' /media/{id}/trailers is a registered route in the vendored
            ' manifest (@serverSha 413765b6); this is a FORWARDING arm — no new
            ' m.request site here, so the request-site census (CHECK_COUNTS
            ' 106/98/8, Check 102 R3 negative) stays UNMOVED. Uncached like
            ' getTrickplay/getItemSimilar: per-item enrichment rows can appear
            ' server-side between plays and a task-lifetime cache would strand
            ' the absence. The hostile-id shape law refused bad itemIds above.
            ApplyEnvelope(result, api.getItemTrailers(req.itemId))
        else if req.op = "getItemExtras" then
            ' [S-roku-43c phlix-roku-044] extras twin of the trailers arm above
            ' (GET /media/{id}/extras, same manifest era, same forwarding-arm
            ' and uncached laws).
            ApplyEnvelope(result, api.getItemExtras(req.itemId))
        else if req.op = "searchSubtitles" then
            ' [S-roku-42 phlix-roku-045] Server-proxied subtitle search read
            ' (GET /media/{id}/subtitles/search, both subtitle routes are
            ' registered in the vendored manifest). FORWARDING arm — no new
            ' m.request site here (op arms are not request sites; the legs
            ' landed in source/lib/ApiClient.brs), and UNCACHED like
            ' getTrickplay: candidates are provider-live results and a task-
            ' lifetime cache would replay stale hits against a re-opened
            ' menu. The languages array is passed through untouched — the
            ' leg stringifies/joins; the hostile-itemId shape law refused bad
            ' ids above before this dispatch.
            ApplyEnvelope(result, api.searchSubtitles(req.itemId, req.languages))
        else if req.op = "downloadSubtitle" then
            ' [S-roku-42 phlix-roku-045] The download half. provider/
            ' downloadId/language/format/releaseName/hearingImpaired are
            ' server-issued opaque values from the candidate list and ride
            ' the JSON body (never path-concatenated). A successful
            ' download changes the item's subtitle set server-side (the
            ' external stream row is created), so the item read-cache must
            ' drop — same CacheInvalidateItem law createMarker follows.
            ApplyEnvelope(result, api.downloadSubtitle(req.itemId, req.provider, req.downloadId, req.language, req.format, req.releaseName, req.hearingImpaired))
            if result.ok then CacheInvalidateItem(api, req.itemId)
        else if req.op = "startTranscode" then
            ApplyEnvelope(result, api.startTranscode(req.itemId))
        else if req.op = "getTranscodeStatus" then
            ApplyEnvelope(result, api.getTranscodeStatus(req.jobId))
        else if req.op = "createSession" then
            ApplyEnvelope(result, api.createSession())
        else if req.op = "reportProgress" then
            ApplyEnvelope(result, api.reportProgress(req.mediaItemId, req.positionTicks, req.durationTicks, req.isPaused))
        else if req.op = "completeSession" then
            ' [S-roku-004, phlix-roku-004] The scene names both wire fields:
            ' the item being completed and reached_end sent EXPLICITLY (the
            ' server defaults it true on an absent flag — the client must not
            ' let silence make that claim). The scene only arms this op at a
            ' natural end, so reachedEnd rides true.
            ApplyEnvelope(result, api.completeSession(req.mediaItemId, req.reachedEnd))
        else if req.op = "getContinueWatching" then
            ' R5.9: Cache at request level.
            cachedResp = CacheTryGet(api, "GET", "/me/continue-watching")
            if cachedResp <> invalid then
                ApplyEnvelope(result, cachedResp)
            else
                resp = api.request("GET", "/me/continue-watching", invalid)
                ApplyEnvelope(result, resp)
                if result.ok then
                    CacheStore(api, "GET", "/me/continue-watching", resp)
                end if
            end if
        else if req.op = "getNextUp" then
            ' R7.2: Fetch the next episode/item for autoplay card and Up Next rail.
            ' Endpoint: GET /api/v1/users/me/next-up
            ' [RT-090 review roku__gameux C1] Response: WRAPPER object
            ' {items: [...]} - rows carry media_item_id (the same envelope law
            ' as /me/continue-watching). An empty items array means nothing up
            ' next. Consumers must unwrap .items; the pre-fix docblock promised
            ' the bare item as the response body — a contract that never
            ' existed, and both of its readers inherited the phantom.
            cachedResp = CacheTryGet(api, "GET", "/users/me/next-up")
            if cachedResp <> invalid then
                ApplyEnvelope(result, cachedResp)
            else
                resp = api.request("GET", "/users/me/next-up", invalid)
                ApplyEnvelope(result, resp)
                if result.ok then
                    CacheStore(api, "GET", "/users/me/next-up", resp)
                end if
            end if
        else if req.op = "getRecommendations" then
            ' R5.9: Cache at request level.
            opts = req.options
            if opts = invalid then opts = {}
            limit = 20
            if opts.DoesExist("limit") then limit = opts.limit
            cachePath = "/me/recommendations?limit=" + str(limit).trim()
            cachedResp = CacheTryGet(api, "GET", cachePath)
            if cachedResp <> invalid then
                ApplyEnvelope(result, cachedResp)
            else
                resp = api.request("GET", cachePath, invalid)
                ApplyEnvelope(result, resp)
                if result.ok then
                    CacheStore(api, "GET", cachePath, resp)
                end if
            end if
        else if req.op = "getMostWatched" then
            ' [S-roku-44] Home rail: the GLOBAL trending list. Forwarded to
            ' the typed ApiClient leg (the path lives there, manifest route
            ' GET /api/v1/media/most-watched) — the same forwarding idiom as
            ' getItemSimilar/getMarkersByType, so this file's request-site
            ' census is untouched. Uncached on purpose: trending rotates and
            ' the rail is a boot-time fetch, not a per-detail read.
            opts = req.options
            if opts = invalid then opts = {}
            ApplyEnvelope(result, api.getMostWatched(opts))
        else if req.op = "getRecentlyAdded" then
            ' [S-roku-44] Home rail: the all-libraries date-added feed
            ' (GET /media?sort=date_added&order=desc — sort family proven at
            ' phlix-server WebPortalRouter.php:1174; omitted libraryId is the
            ' documented all-libraries query). Forwarded to the typed
            ' ApiClient leg; uncached boot fetch, see the sibling arm.
            opts = req.options
            if opts = invalid then opts = {}
            ApplyEnvelope(result, api.getRecentlyAdded(opts))
        else if req.op = "search" then
            opts = req.options
            if opts = invalid then opts = {}
            ApplyEnvelope(result, api.search(req.query, opts))
        else if req.op = "favorite" then
            ApplyEnvelope(result, api.addFavorite(req.itemId))
            ' R5.9: Invalidate cache after favorite mutation (affects media items + lists).
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "unfavorite" then
            ApplyEnvelope(result, api.removeFavorite(req.itemId))
            ' R5.9: Invalidate cache after unfavorite mutation.
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "setRating" then
            ApplyEnvelope(result, api.setRating(req.itemId, req.rating))
            ' R5.9: Invalidate cache after rating mutation.
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "clearRating" then
            ApplyEnvelope(result, api.clearRating(req.itemId))
            ' R5.9: Invalidate cache after clear-rating mutation.
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "markWatched" then
            ApplyEnvelope(result, api.markWatched(req.itemId))
            ' R7.5: Invalidate cache after watched mutation.
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "markUnwatched" then
            ApplyEnvelope(result, api.markUnwatched(req.itemId))
            ' R7.5: Invalidate cache after unwatched mutation.
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "like" then
            ApplyEnvelope(result, api.like(req.itemId))
            ' R7.5: Invalidate cache after like mutation.
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "createMarker" then
            ' [S-roku-47] Marker create at the playhead; the upsert reply is
            ' the stored row. Invalidate the item cache so any playback-info
            ' re-read (which carries the marker seconds) sees fresh state.
            ApplyEnvelope(result, api.createMarker(req.itemId, req.markerType, req.startMs, req.endMs, req.label))
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "deleteMarker" then
            ' [S-roku-47] Marker delete; markerId already shape-gated by
            ' MarkerLaws before dispatch and rides the itemId field gate here.
            ApplyEnvelope(result, api.deleteMarker(req.itemId, req.markerId))
            if result.ok then
                CacheInvalidateItem(api, req.itemId)
            end if
        else if req.op = "getItemMarkers" then
            ' [S-roku-47] One leg of the per-type marker listing (the scene
            ' fans the five server MarkerType values and merges).
            ApplyEnvelope(result, api.getMarkersByType(req.itemId, req.markerType))
        else if req.op = "getFavorites" then
            ' R5.9: Cache at request level.
            opts = req.options
            if opts = invalid then opts = {}
            limit = GetPageSize() ' ROK-S4
            offset = 0
            if opts.DoesExist("limit") then limit = opts.limit
            if opts.DoesExist("offset") then offset = opts.offset
            cachePath = "/users/me/favorites?limit=" + str(limit).trim() + "&offset=" + str(offset).trim()
            cachedResp = CacheTryGet(api, "GET", cachePath)
            if cachedResp <> invalid then
                ApplyEnvelope(result, cachedResp)
            else
                resp = api.request("GET", cachePath, invalid)
                ApplyEnvelope(result, resp)
                if result.ok then
                    CacheStore(api, "GET", cachePath, resp)
                end if
            end if
        else if req.op = "getArtists" then
            ApplyEnvelope(result, api.getArtists())
        else if req.op = "getAudiobooks" then
            opts = req.options
            if opts = invalid then opts = {}
            ApplyEnvelope(result, api.getAudiobooks(opts))
        else if req.op = "getAudiobook" then
            ApplyEnvelope(result, api.getAudiobook(req.audiobookId))
        else if req.op = "getAudiobookChapters" then
            ApplyEnvelope(result, api.getAudiobookChapters(req.audiobookId))
        else if req.op = "getAudiobookProgress" then
            ApplyEnvelope(result, api.getAudiobookProgress(req.audiobookId))
        else if req.op = "saveAudiobookProgress" then
            ApplyEnvelope(result, api.saveAudiobookProgress(req.audiobookId, req.positionMs, req.currentChapterIndex))
        else if req.op = "getAlbums" then
            ApplyEnvelope(result, api.getAlbums())
        else if req.op = "getAlbum" then
            ApplyEnvelope(result, api.getAlbum(req.albumName))
        else if req.op = "getTracks" then
            opts = req.options
            if opts = invalid then opts = {}
            ApplyEnvelope(result, api.getTracks(opts))
        else if req.op = "getPhotoAlbums" then
            ApplyEnvelope(result, api.getPhotoAlbums(req.libraryId))
        else if req.op = "getPhotoAlbum" then
            ' [S-roku-013 cure] Forward the scene's bound onto the wire - the
            ' dispatch AA carries limit (PhotoAlbumScene.brs) and without this
            ' leg req.limit is unread, making PHOTO_REQUEST_LIMIT() decorative.
            ' Same DoesExist/invalid belt as the getAdminActivity family above.
            limit = 100 ' ApiClient.getPhotoAlbum's own default
            if req.DoesExist("limit") and req.limit <> invalid then limit = req.limit
            ApplyEnvelope(result, api.getPhotoAlbum(req.albumId, req.libraryId, limit))
        else if req.op = "getCollections" then
            ApplyEnvelope(result, api.getCollections())
        else if req.op = "getCollection" then
            ApplyEnvelope(result, api.getCollection(req.collectionId))
        else if req.op = "addToCollection" then
            ApplyEnvelope(result, api.addToCollection(req.collectionId, req.itemId))
        else if req.op = "removeFromCollection" then
            ApplyEnvelope(result, api.removeFromCollection(req.collectionId, req.itemId))
        else if req.op = "createPlaylist" then
            ' Playlist writers are the collections aliases (S-roku-40):
            ' POST /playlists is the server's collection-creator alias and
            ' rename/delete ride PUT/DELETE /collections/{id}. createPlaylist
            ' carries no path id (name + libraryId go in the body; the server
            ' 400-blanks a missing library_id); the other two are id-gated
            ' below like their collection siblings.
            ApplyEnvelope(result, api.createPlaylist(req.name, req.libraryId))
        else if req.op = "updatePlaylist" then
            ApplyEnvelope(result, api.updatePlaylist(req.collectionId, req.name))
        else if req.op = "deletePlaylist" then
            ApplyEnvelope(result, api.deletePlaylist(req.collectionId))
        else if req.op = "getMe" then
            ApplyEnvelope(result, api.getMe())
        else if req.op = "checkAuth" then
            ' Session restore + /auth/me validation on the task thread (not render).
            ' Runs on GetApiClient (relay base in hub mode, direct base in direct mode).
            ' M-ROKU-04: result.error carries the restore REASON (bucket law in
            ' Utilities.brs / restoreSession docblock) so the boot handler can
            ' tell "never logged in" from "server unreachable" from "token dead"
            ' instead of misreading an absent user as a network accusation.
            result.ok = api.restoreSession()
            result.data = api.user
            if not result.ok then result.error = api.restoreReason
        else if req.op = "checkAuthHub" then
            ' Hub boot auth: uses GetHubApiClient (bare hub url) so /auth/me hits
            ' the hub directly, not through the relay (where hub-user /auth/me is
            ' unreliable). Follows same restoreSession pattern as checkAuth.
            hubApi = GetHubApiClient()
            result.ok = hubApi.restoreSession()
            result.data = hubApi.user
            if not result.ok then result.error = hubApi.restoreReason
        else if req.op = "login" then
            ' Login on the task thread so the render thread never blocks.
            ' Uses GetHubApiClient (bare hub url) so login hits the hub directly,
            ' matching the original LoginScene login target.
            ' ApiClient.login returns the TRANSPORT ENVELOPE now: neither the
            ' server nor the hub /auth/login body carries a "success" key
            ' (verified: AuthManager::createAuthResponse / hub AuthController),
            ' so the HTTP status via env.ok is the verdict. Tokens + api.user
            ' are persisted inside login() itself on success. The scene gets
            ' {access_token, refresh_token, token_type, expires_in, user} at
            ' result.data on success and {error} (with the message also lifted
            ' to result.error) on failure.
            hubApi = GetHubApiClient()
            ApplyEnvelope(result, hubApi.login(req.username, req.password))
        else if req.op = "quickConnectInitiate" then
            ' [S-roku-09 phlix-roku-011] Pair-by-code sign-in, TV half.
            ' Rides the bare hub url exactly like login above (a direct
            ' server answers the same routes; the pairing is public either
            ' way). result.data on success carries {code, secret,
            ' expiresIn} - QuickConnectInitiatePayloadValid judges it in
            ' the scene; nothing is cached, nothing is persisted here.
            hubApi = GetHubApiClient()
            ApplyEnvelope(result, hubApi.quickConnectInitiate())
        else if req.op = "quickConnectStatus" then
            ' Poll one tick. 404 pairing_not_found / 429 arrive as !ok
            ' envelopes; the scene's QuickConnectPollDecision reads the
            ' structural data.code FIRST (the envelope .error on 429 is
            ' human prose, never a token to branch on).
            hubApi = GetHubApiClient()
            ApplyEnvelope(result, hubApi.quickConnectStatus(req.code))
        else if req.op = "quickConnectToken" then
            ' One-shot exchange. Persistence (token/refresh/user) happens
            ' INSIDE quickConnectToken() on a shaped-success payload, the
            ' login() law verbatim - the scene only judges result.ok +
            ' result.data's accessToken.
            hubApi = GetHubApiClient()
            ApplyEnvelope(result, hubApi.quickConnectToken(req.code, req.secret))
        else if req.op = "getMyServers" then
            ' Hub detection / server list. At pick-time active_server_id is empty,
            ' so GetApiClient binds to the bare hub url -> this hits the hub.
            ' A DIRECT server has no /me/servers route: its 404 IS the expected
            ' "direct" signal, not a failure, so it answers ok=true with an empty
            ' payload (the scenes' .servers checks then route to direct). Only a
            ' transport error or a non-404 failure fails the response - Login
            ' must never dead-end on a perfectly healthy plain server.
            env = api.getMyServers()
            if env <> invalid and not env.ok and env.status = 404 then
                result.ok = true
                result.data = {}
            else
                ApplyEnvelope(result, env)
            end if
        else if req.op = "getAdminNowPlaying" then
            ApplyEnvelope(result, api.getAdminNowPlaying())
        else if req.op = "getAdminStorage" then
            ApplyEnvelope(result, api.getAdminStorage())
        else if req.op = "getAdminActivity" then
            limit = GetPageSize() ' ROK-S4
            if req.DoesExist("limit") and req.limit <> invalid then limit = req.limit
            ApplyEnvelope(result, api.getAdminActivity(limit))
        else if req.op = "getAdminTopMedia" then
            limit = GetPageSize() ' ROK-S4
            if req.DoesExist("limit") and req.limit <> invalid then limit = req.limit
            ApplyEnvelope(result, api.getAdminTopMedia(limit))
        else if req.op = "getAdminTopUsers" then
            limit = GetPageSize() ' ROK-S4
            if req.DoesExist("limit") and req.limit <> invalid then limit = req.limit
            ApplyEnvelope(result, api.getAdminTopUsers(limit))
        else if req.op = "scanLibrary" then
            ApplyEnvelope(result, api.scanLibrary(req.libraryId))
            ' R5.9: Invalidate cache after scan (library content may change).
            if result.ok then
                CacheInvalidateScan(api)
            end if
        else if req.op = "rescanLibrary" then
            ApplyEnvelope(result, api.rescanLibrary(req.libraryId))
            ' R5.9: Invalidate cache after rescan.
            if result.ok then
                CacheInvalidateScan(api)
            end if
        else if req.op = "matchLibraryMetadata" then
            ApplyEnvelope(result, api.matchLibraryMetadata(req.libraryId))
            ' R5.9: Invalidate cache after metadata match (item metadata may change).
            if result.ok then
                CacheInvalidateScan(api)
            end if
        else if req.op = "getLibraryScanStatus" then
            ApplyEnvelope(result, api.getLibraryScanStatus(req.libraryId))
        else if req.op = "getAdminUsers" then
            status = ""
            if req.DoesExist("status") and req.status <> invalid then status = req.status
            ApplyEnvelope(result, api.getAdminUsers(status))
        else if req.op = "getAdminUser" then
            ApplyEnvelope(result, api.getAdminUser(req.userId))
        else if req.op = "approveUser" then
            ApplyEnvelope(result, api.approveUser(req.userId))
        else if req.op = "disableUser" then
            ApplyEnvelope(result, api.disableUser(req.userId))
        else if req.op = "setUserAdmin" then
            ApplyEnvelope(result, api.setUserAdmin(req.userId, req.isAdmin))
        else if req.op = "resetUserPassword" then
            ApplyEnvelope(result, api.resetUserPassword(req.userId))
        else if req.op = "getUserProfiles" then
            ApplyEnvelope(result, api.getUserProfiles(req.userId))
        else if req.op = "getProfile" then
            ApplyEnvelope(result, api.getProfile(req.profileId))
        else if req.op = "setProfileRating" then
            ApplyEnvelope(result, api.setProfileRating(req.profileId, req.rating))
        else if req.op = "clearProfilePin" then
            ApplyEnvelope(result, api.clearProfilePin(req.profileId))
        else if req.op = "listUserProfiles" then
            ' [S-roku-10 phlix-roku-010] Self-service list: GET /profiles
            ' returns the WHOLE {profiles:[...]} (same drill-your-own-reads
            ' contract as the admin getter above; AuthMiddleware-scoped to
            ' the CALLER, so the envelope carries exactly the signed-in
            ' user's rows and is_active marks the profile the current token
            ' is bound to).
            ApplyEnvelope(result, api.listUserProfiles())
        else if req.op = "switchProfile" then
            ' A success RE-MINTS the token pair (profile claim lives in the
            ' JWT) and the persistence happens INSIDE switchProfile() on a
            ' shaped payload, the login() law verbatim. A 403
            ' PasswordChangeRequired can arrive AFTER the switch committed -
            ' it still rides as a plain !ok envelope with the server word;
            ' the scene keeps the old session honestly and re-lists.
            ApplyEnvelope(result, api.switchProfile(req.profileId))
        else if req.op = "verifyProfilePin" then
            ' Ceremony gate. The verdict table (verified/mismatch/no-pin/
            ' throttled) lives in ProfileSwitchLaws.ProfileVerifyOutcome -
            ' the scene reads result.status + result.data there, never the
            ' human prose in result.error.
            ApplyEnvelope(result, api.verifyProfilePin(req.profileId, req.pin))
        else if req.op = "setProfilePin" then
            ' Pin SET (4-or-6 digits; empty string REMOVES server-side). The
            ' shape law convicts anything the server could never accept
            ' before this arm is reached.
            ApplyEnvelope(result, api.setProfilePin(req.profileId, req.pin))
        else if req.op = "listAuthSessions" then
            ' [S-roku-45b phlix-roku-075] Self device-session list. Auth
            ' middleware-scoped (the caller's token names its own session
            ' family; there is no admin shape on this route); the WHOLE
            ' {sessions:[...]} envelope rides back and the scene drills
            ' .data.sessions per the CHECK26 envelope law.
            ApplyEnvelope(result, api.listAuthSessions())
        else if req.op = "revokeAuthSession" then
            ' [S-roku-45b phlix-roku-075] Revoke one listed session. The
            ' shape law convicted malformed ids before this arm is reached;
            ' 204 rides back ok with an empty data body - the scene re-lists
            ' for server truth instead of deleting the row locally.
            ApplyEnvelope(result, api.revokeAuthSession(req.sessionId))
        else if req.op = "getChannels" then
            ApplyEnvelope(result, api.getChannels())
        else if req.op = "getChannelStreamUrl" then
            streamUrl = api.getChannelStreamUrl(req.channelId)
            result.data = { stream_url: streamUrl }
            result.ok = (streamUrl <> invalid and streamUrl <> "")
        else if req.op = "getGuide" then
            ApplyEnvelope(result, api.getGuide())
        else if req.op = "getRecordings" then
            ApplyEnvelope(result, api.getRecordings())
        else if req.op = "getSeriesRules" then
            ApplyEnvelope(result, api.getSeriesRules())
        ' [S-roku-39c phlix-roku-043] Windowed guide read for record-now.
        ' Deliberately NOT cached: "is something airing this second" must be
        ' answered from the server at select-time, never from a stale TTL
        ' window - a cached hit could schedule a recording against a program
        ' that already ended. Plain envelope passthrough, family idiom.
        else if req.op = "getGuideWindow" then
            ApplyEnvelope(result, api.getGuideWindow(req.channelId, req.from, req.to))
        ' [S-roku-39 phlix-roku-043/-073] Live-tv write surfaces: the shape
        ' law above already convicted inadmissible bodies/ids; the mutations
        ' ride the single sink and the standard envelope unwrap. POST/DELETE
        ' /api/v1/admin/livetv/recordings(/{id}) and /series-rules are all
        ' manifest-present (tests/fixtures/server-route-manifest.json).
        else if req.op = "createLiveTvRecording" then
            ApplyEnvelope(result, api.createRecording(req.body))
        else if req.op = "deleteLiveTvRecording" then
            ApplyEnvelope(result, api.deleteRecording(req.id))
        else if req.op = "createLiveTvSeriesRule" then
            ApplyEnvelope(result, api.createSeriesRule(req.body))
        else if req.op = "deleteLiveTvSeriesRule" then
            ApplyEnvelope(result, api.deleteSeriesRule(req.id))
        else if req.op = "getSyncPlayGroups" then
            ApplyEnvelope(result, api.getSyncPlayGroups())
        else if req.op = "createSyncPlayGroup" then
            ApplyEnvelope(result, api.createSyncPlayGroup(req.name, req.isPublic))
        else if req.op = "joinSyncPlayGroup" then
            ApplyEnvelope(result, api.joinSyncPlayGroup(req.roomId))
        else if req.op = "leaveSyncPlayGroup" then
            ApplyEnvelope(result, api.leaveSyncPlayGroup(req.roomId))
        else if req.op = "probeHealth" then
            ' Probe the CANDIDATE url, not the shared GetApiClient (which is bound
            ' to the old/absent server_url at first run). Build a fresh client.
            ' M-ROKU-04: ApiClient.probeHealth now answers a classified verdict
            ' { state: ok|http|<transport bucket>, code } instead of invalid-on-
            ' everything; the data crosses untouched (this op's documented
            ' pass-through shape - not a transport envelope) and the scene
            ' selects the user-facing message from the bucket.
            api2 = ApiClient(req.url)
            result.data = api2.probeHealth()
            result.ok = (result.data <> invalid and result.data.state = "ok")
        else if req.op = "getProfileSchedules" then
            ApplyEnvelope(result, api.getProfileSchedules(req.profileId))
        else if req.op = "createProfileSchedule" then
            ApplyEnvelope(result, api.createProfileSchedule(req.profileId, req.schedule))
        else if req.op = "deleteProfileSchedule" then
            ApplyEnvelope(result, api.deleteProfileSchedule(req.profileId, req.scheduleId))
        else if req.op = "getProfileTags" then
            ApplyEnvelope(result, api.getProfileTags(req.profileId))
        else if req.op = "createProfileTag" then
            ApplyEnvelope(result, api.createProfileTag(req.profileId, req.tag))
        else if req.op = "deleteProfileTag" then
            ApplyEnvelope(result, api.deleteProfileTag(req.profileId, req.tagId))
        else if req.op = "getProfileStreamLimits" then
            ApplyEnvelope(result, api.getProfileStreamLimits(req.profileId))
        else if req.op = "updateProfileStreamLimits" then
            ApplyEnvelope(result, api.updateProfileStreamLimits(req.profileId, req.limits))
        else if req.op = "getMediaFacets" then
            libraryId = ""
            if req.DoesExist("libraryId") and req.libraryId <> invalid then
                libraryId = req.libraryId
            end if
            env = api.getMediaFacets(libraryId)
            ' Unwrap the transport envelope (see getLibraryItems above): the
            ' server returns {genres:[...]} at .data; scenes read resp.data.genres.
            ApplyEnvelope(result, env)
        else if req.op = "getLetterIndex" then
            ' GET /media/letter-index - phlix-server WebPortalRouter route
            ' 'GET /api/v1/media/letter-index' (registerRoutes) -> getLetterIndex():
            ' accepts the SAME filters as /media (genres%5B%5D etc.) + libraryId,
            ' has NO `letter` parameter, and returns
            ' {letters:[{letter,offset,count}], total} with CUMULATIVE offsets
            ' ('#' first, then A-Z) valid for a name-asc sorted /media query.
            ' The caller jumps the grid by requesting /media at the bucket offset.
            libraryId = ""
            if req.DoesExist("libraryId") and req.libraryId <> invalid then
                libraryId = req.libraryId
            end if
            genres = invalid
            if req.DoesExist("genres") and req.genres <> invalid then
                genres = req.genres
            end if
            env = api.getLetterIndex(libraryId, genres)
            ApplyEnvelope(result, env)
        else if req.op = "getPlaybackPreferences" then
            ' GET /me/playback/preferences - server payload {preferences:{...}}
            ' at .data (unwrapped here so the scene reads resp.data.preferences).
            env = api.getPlaybackPreferences()
            ApplyEnvelope(result, env)
        else if req.op = "clearWatchHistory" then
            ' DELETE /users/me/history - server payload {message} at .data.
            ' Mutation: dispatched here (task thread) so the 35s-blocking
            ' transport never runs on the render thread.
            env = api.clearWatchHistory()
            ApplyEnvelope(result, env)
        else if req.op = "getUserSettings" then
            ' GET /users/me/settings - server payload {settings:{...}} at
            ' .data; the theme key is omitted while never chosen (S-roku-41).
            env = api.getUserSettings()
            ApplyEnvelope(result, env)
        else if req.op = "updateUserSettings" then
            ' PUT /users/me/settings - the FLAT allowed-key map rides on the
            ' request as `settings` (S-roku-41: the headless ApiClient suite
            ' owns the shape custody, the server owns key admission).
            env = api.updateUserSettings(req.settings)
            ApplyEnvelope(result, env)
        else if req.op = "getThemes" then
            ' GET /themes - server payload {themes:[...]} at .data (S-roku-41).
            env = api.getThemes()
            ApplyEnvelope(result, env)
        else if req.op = "logout" then
            ' Fire-and-forget server-side session teardown.
            ' M-ROKU-03: the credentials arrive ON the request. OnLogout
            ' captures base/token/session BEFORE wiping the registry and
            ' dispatches this task afterwards; the pre-fix branch re-read
            ' session_id from the already-wiped storage, so the DELETE was
            ' skipped on every logout (silent no-op since it shipped).
            ' Direct member assignment (not setToken) because setToken writes
            ' auth_token back into the registry we have just cleared. The
            ' Bearer header is required: the server enforces session
            ' ownership, so an unauthenticated teardown would 401.
            ' result.ok stays true regardless of server reachability - local
            ' logout is already complete; this is best-effort cleanup.
            logoutBase = ""
            if req.base_url <> invalid and Type(req.base_url) = "String" then logoutBase = req.base_url
            sessionId = ""
            if req.session_id <> invalid and Type(req.session_id) = "String" then sessionId = req.session_id
            if logoutBase <> "" and sessionId <> "" then
                logoutApi = ApiClient(logoutBase)
                if req.auth_token <> invalid and Type(req.auth_token) = "String" then logoutApi.token = req.auth_token
                logoutApi.request("DELETE", "/sessions/" + UrlEncode(sessionId), invalid)
            end if
            result.ok = true
        end if
    end if

    m.top.response = result
end sub