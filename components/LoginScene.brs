' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' source/components/LoginScene.brs

' copyright 2026 Joe Huss
'


sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Login + the /me/servers probe ALWAYS target the bare connect endpoint
    ' (the hub or direct server the user connected to), NEVER the relay base:
    ' a hub access token is minted by the HUB, so re-login while a hub server is
    ' still selected (kind="hub" + active_server_id set, e.g. after the hourly
    ' hub token expires) must hit the hub directly. GetApiClient would return the
    ' relay base in that state and the proxy's own AuthMiddleware would 401 the
    ' expired token before it ever tunnels. GetHubApiClient binds to the bare
    ' server_url, which is the correct login target in BOTH hub and direct mode.
    m.api = GetHubApiClient()
    m.auth = AuthManager(m.api)

    ' UI nodes
    m.usernameInput = m.top.FindNode("usernameInput")
    m.passwordInput = m.top.FindNode("passwordInput")
    m.loginButton = m.top.FindNode("loginButton")
    m.statusLabel = m.top.FindNode("statusLabel")
    m.errorLabel = m.top.FindNode("errorLabel")
    ' [S-roku-09 phlix-roku-011] Quick Connect pair-by-code nodes.
    m.quickCodeLabel = m.top.FindNode("quickCodeLabel")
    m.quickConnectButton = m.top.FindNode("quickConnectButton")

    ' ApiTask for async login + getMyServers (prevents render-thread freeze)
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnLoginResponse")
    m.top.Append(m.apiTask)

    ' [S-roku-09] The pairing poll timer rides the LibraryAdminActionsScene
    ' RT-047 CreateChild idiom (invisible to Check 107's CreateObject census
    ' by design - CreateChild self-attaches). ONE-SHOT: repeat stays false
    ' and every live verdict re-arms the next tick explicitly, which is how
    ' the retry backoff changes cadence without a stop/start race in one
    ' handler. NO observer teardown happens anywhere here BY DESIGN [r1 m3]:
    ' the 'fire' observer is Init-paired for the SCENE's lifetime - the node
    ' is a scene child (CreateChild), every terminal route drives
    ' control="stop", and OnQuickConnectTimer is gated on qcActive/qcPending,
    ' so a late or duplicate tick is inert. Truth for whoever moves this: if
    ' the timer ever becomes a pooled or recreated node, THIS is where an
    ' UnObserveField("fire")+RemoveChild pair must be added (the
    ' LibraryAdminActionsScene RT-047 teardown is that pattern).
    m.qcTimer = m.top.CreateChild("Timer")
    if m.qcTimer <> invalid then
        m.qcTimer.duration = 2
        m.qcTimer.repeat = false
        m.qcTimer.ObserveField("fire", "OnQuickConnectTimer")
    end if

    ' [S-roku-09] Pairing state. m.qcPending names the ONE outstanding
    ' quick-connect frame ("" idle); m.qcSeq numbers them so a response
    ' that lands after a restart is discarded; the secret lives only as
    ' long as an open pairing (cleared on every terminal route).
    m.qcActive = false
    m.qcPending = ""
    m.qcAwaiting = false
    m.qcSeq = 0
    m.qcCode = ""
    m.qcSecret = ""
    m.qcFailures = 0
    m.qcDelayMs = 0

    ' Set up button handlers
    if m.loginButton <> invalid then
        m.loginButton.ObserveField("buttonSelected", "OnLoginPressed")
    end if
    if m.quickConnectButton <> invalid then
        m.quickConnectButton.ObserveField("buttonSelected", "OnQuickConnectPressed")
    end if
    ' [S-roku-09] Belt: a scene close while a pairing poll is armed must
    ' stop the tick and drop the credential the TV holds (PhlixApp owns the
    ' field; this only unwinds OUR state).
    m.top.ObserveField("requestClose", "OnRequestClose")

    ' Load saved credentials
    savedUsername = GetStorage().get("username")
    if savedUsername <> "" and savedUsername <> invalid then
        if m.usernameInput <> invalid then
            m.usernameInput.text = savedUsername
        end if
    end if

    ' [S-roku-04 phlix-roku-004] Focus doctrine: a scene must hand focus to one
    ' of its interactive children - m.top alone receives no item-selection
    ' events, so the grid/button wiring below would never fire from the keyboard.
    ' The username field is the natural landing spot on a login screen.
    if m.usernameInput <> invalid then
        m.usernameInput.SetFocus(true)
    end if
end sub

' OnLoginPressed - fires login on ApiTask and returns immediately.
' The render thread stays responsive while the network call runs off-thread.
' Immediate feedback: button disabled + "Signing in..." status shown.
sub OnLoginPressed()
    username = ""
    password = ""

    if m.usernameInput <> invalid then
        username = m.usernameInput.text
    end if

    if m.passwordInput <> invalid then
        password = m.passwordInput.text
    end if

    ' [S-roku-09] Refuse a password login while a pairing owns the task
    ' node - one outstanding op on the shared ApiTask at a time.
    if m.qcActive then
        return
    end if

    ' Validate inputs (fail fast before any async work)
    if username = "" or password = "" then
        ShowError(Translate("login_err_no_inputs"))
        return
    end if

    ' Save username (server_url is owned by the Connect screen now)
    GetStorage().set("username", username)

    ' Immediate UI feedback: disable button + show status
    if m.loginButton <> invalid then
        m.loginButton.disabled = true
    end if
    ' [S-roku-09] The pairing entry goes dark for the duration of the
    ' login too - both buttons re-appear together on every failure path.
    if m.quickConnectButton <> invalid then
        m.quickConnectButton.disabled = true
    end if
    ShowStatus(Translate("login_status_signing_in"))

    ' Fire login on ApiTask (off render thread) and return immediately.
    ' The task will call GetHubApiClient() + ApiClient.login() internally
    ' (transport envelope in, unwrapped payload out at result.data).
    m.apiTask.request = { op: "login", username: username, password: password }
    m.apiTask.control = "run"
end sub

' OnLoginResponse - single handler for both login and getMyServers responses.
' Distinguished by result.op. Serializes login -> getMyServers so they never
' run concurrently on the same task node.
'
' Failure outcomes (M-ROKU-04: every message is a catalog literal; transport
' failures are named per cause through the bucket ladder):
'   1. Wrong credentials (401)       -> login_err_bad_credentials
'   2. Transport failure             -> TranslateTransportReason(bucket)
'      (dns / refused / tls / timeout / unreachable / bad_url /
'      redirect_refused - the causes
'      the server never got the chance to name)
'   3. Server error (5xx, other 4xx) -> login_err_server ({detail} token)
'   4. Login ok but getMyServers fails -> login_err_servers
sub OnLoginResponse(event as Object)
    result = event.GetData()
    ' Fail fast on a malformed task frame before any member access.
    if result = invalid then
        ' [S-roku-09 r1 m1] Mid-pairing, a malformed frame IS the pairing's
        ' terminal status failure: FailQuickConnect stops the tick, wipes the
        ' code and the secret, clears qcActive/qcPending/qcAwaiting and
        ' restores BOTH buttons - the era's bare ReEnableButton would leave
        ' the pairing flags set and both entries inert forever. The password
        ' path keeps its verbatim behavior below.
        if m.qcActive then
            FailQuickConnect(Translate("quickconnect_err_status"))
            return
        end if
        ReEnableButton()
        HideStatus()
        ShowError(Translate("login_err_failed"))
        return
    end if

    ' Stop any stale task state
    if m.apiTask <> invalid then
        m.apiTask.control = "stop"
    end if

    if result.op = "login" then
        ' ---- LOGIN RESPONSE ----
        ' ENVELOPE LAW: ApiTask answered with {op, ok, data = SERVER PAYLOAD,
        ' error}. The server/hub /auth/login body carries NO "success" key -
        ' the HTTP status behind ok is the verdict. The pre-fix
        ' `data.success = true` compare was therefore false on EVERY
        ' response and no login could ever succeed.
        ' Cases 1 & 2 & 3: login failed
        if result.ok <> true then
            ReEnableButton()
            HideStatus()

            ' Distinguish the failure cases. M-ROKU-04: transport failures
            ' carry a reason BUCKET (dns/refused/tls/timeout/unreachable/
            ' bad_url/redirect_refused - the ClassifyUrlFailure law), so each cause renders
            ' its own honest, cataloged sentence. The pre-fix test was
            ' `error = "connect" or error = "timeout"` — two labels produced
            ' by guessing, both pointing at one fake network accusation.
            ' M-ROKU-12 (review roku__exploiter M1): result.data is the
            ' SERVER PAYLOAD (envelope law) - a hostile {"error":{"code":1}}
            ' body used to reach lcase()/instr() and the {detail} substitution
            ' here as a raw Object and raised a type mismatch ON THIS RENDER
            ' THREAD. Every wire-sourced candidate now rides SafeErrorMessage.
            detail = ""
            if result.data <> invalid and type(result.data) = "roAssociativeArray" then
                detail = SafeErrorMessage(result.data.error, "")
            end if
            envelopeError = SafeErrorMessage(result.error, "")
            if detail = "" and envelopeError <> "" and not IsTransportReason(envelopeError) then
                detail = envelopeError
            end if

            if IsTransportReason(envelopeError) then
                ' Case 2 (now per-cause): the named bucket's message
                ShowError(TranslateTransportReason(envelopeError))
            else if instr(1, lcase(detail), "invalid") > 0 or instr(1, lcase(detail), "credential") > 0 or instr(1, lcase(detail), "unauthorized") > 0 or instr(1, lcase(detail), "401") > 0 then
                ' Case 1: wrong credentials (common error strings from server)
                ShowError(Translate("login_err_bad_credentials"))
            else if detail <> "" then
                ' Case 3: server error with detail (token law: {detail}
                ' rides TranslateWithParams - CHECK24 pins the substitution)
                ShowError(TranslateWithParams("login_err_server", { detail: detail }))
            else
                ' Generic fallback
                ShowError(Translate("login_err_failed"))
            end if
            return
        end if

        ' Login succeeded. Clear errors and proceed to getMyServers (serialized).
        HideError()
        ShowStatus(Translate("login_status_loading"))

        m.apiTask.request = { op: "getMyServers" }
        m.apiTask.control = "run"

    else if result.op = "quickConnectInitiate" then
        HandleQuickConnectInitiate(result)
    else if result.op = "quickConnectStatus" then
        HandleQuickConnectStatus(result)
    else if result.op = "quickConnectToken" then
        HandleQuickConnectToken(result)
    else if result.op = "getMyServers" then
        ' ---- GETMYSEVERS RESPONSE ----
        HideStatus()

        ' Case 4: getMyServers failed
        if result = invalid or result.ok <> true or result.data = invalid then
            ReEnableButton()
            ShowError(Translate("login_err_servers"))
            return
        end if

        ' Hub detection (docs/api-envelope.md): the ApiTask getMyServers
        ' branch answers with the UNWRAPPED payload - {servers:[...]} on a
        ' hub, {} for a DIRECT server (its 404 is the expected "no such
        ' route" signal, translated to ok=true + empty payload at the choke),
        ' and ok=false only on genuine failures (handled as Case 4 above).
        serversResp = result.data
        if serversResp <> invalid and serversResp.DoesExist("servers") and type(serversResp.servers) = "roArray" and serversResp.servers.count() > 0 then
            ' It's a hub -> let PhlixApp show the server picker.
            GetStorage().set("connection_kind", "hub")
            GetStorage().flush()  ' R1.6: persist before scene transition to ServerPicker
            m.top.hubDetected = true
        else
            ' Direct server -> go straight to Home.
            GetStorage().set("connection_kind", "direct")
            GetStorage().flush()  ' R1.6: persist before scene transition to Home
            m.top.loginSucceeded = true
        end if
    end if
end sub

' =====================================================================
' [S-roku-09 phlix-roku-011] Quick Connect (pair-by-code) — TV half.
' The scene opens a pairing, displays the short code, polls status on a
' one-shot re-armed timer, and on "approved" performs the ONE-SHOT token
' exchange whose persisted session is identical to a password login's
' (the ApiClient.quickConnectToken custody). Every judgement is a pinned
' pure function in source/lib/QuickConnectLaws.brs; these handlers only
' sequence frames, paint copy, and never touch the password form on a
' pairing failure (the typed input belongs to the user, not the flow).
' =====================================================================

sub OnQuickConnectPressed()
    ' One pairing at a time; a login owns the task node while in flight
    ' (its buttons are disabled, the check below is the belt).
    if m.qcActive then
        return
    end if
    if m.loginButton <> invalid and m.loginButton.disabled then
        return
    end if

    HideError()
    if m.loginButton <> invalid then
        m.loginButton.disabled = true
    end if
    if m.quickConnectButton <> invalid then
        m.quickConnectButton.disabled = true
    end if
    ShowStatus(Translate("quickconnect_status_starting"))

    m.qcActive = true
    m.qcAwaiting = false
    m.qcFailures = 0
    m.qcDelayMs = QuickConnectNextDelayMs(0, "wait")
    m.qcSeq = m.qcSeq + 1
    m.qcPending = "initiate"
    m.apiTask.request = { op: "quickConnectInitiate", requestId: m.qcSeq }
    m.apiTask.control = "run"
end sub

' The code/secret are minted server-side; only a payload that COULD be a
' real pairing (shape law) proceeds. A malformed-but-2xx answer is a
' start failure, never a half-trusted pairing.
sub HandleQuickConnectInitiate(result as Object)
    if m.qcPending <> "initiate" then return
    if result.requestId <> m.qcSeq then return
    m.qcPending = ""

    if result.ok <> true or not QuickConnectInitiatePayloadValid(result.data) then
        FailQuickConnect(Translate("quickconnect_err_start"))
        return
    end if

    m.qcCode = result.data.code
    m.qcSecret = result.data.secret
    if m.quickCodeLabel <> invalid then
        m.quickCodeLabel.text = TranslateWithParams("quickconnect_code", { code: m.qcCode })
        m.quickCodeLabel.visible = true
    end if
    ShowStatus(Translate("quickconnect_status_waiting"))

    ' Arm the first poll tick.
    m.qcPending = "status"
    m.qcAwaiting = false
    StartQuickConnectPoll(m.qcDelayMs)
end sub

' One status verdict drives the whole machine (see QuickConnectPollDecision
' for the table). "wait" and "retry" re-arm the one-shot timer; every
' terminal verdict stops pairing state and speaks through the catalog.
sub HandleQuickConnectStatus(result as Object)
    if not m.qcActive or m.qcPending <> "status" then return
    if result.requestId <> m.qcSeq then return
    m.qcAwaiting = false

    envelopeError = SafeErrorMessage(result.error, "")
    decision = QuickConnectPollDecision(result.ok = true, result.data, envelopeError, IsTransportReason(envelopeError))

    if decision = "exchange" then
        m.qcPending = "token"
        m.qcSeq = m.qcSeq + 1
        m.apiTask.request = { op: "quickConnectToken", code: m.qcCode, secret: m.qcSecret, requestId: m.qcSeq }
        m.apiTask.control = "run"
    else if decision = "wait" or decision = "retry" then
        if decision = "retry" then
            m.qcFailures = m.qcFailures + 1
            if QuickConnectShouldGiveUp(m.qcFailures) then
                FailQuickConnect(Translate("quickconnect_err_unavailable"))
                return
            end if
            m.qcDelayMs = QuickConnectNextDelayMs(m.qcDelayMs, "retry")
        else
            m.qcFailures = 0
        end if
        StartQuickConnectPoll(m.qcDelayMs)
    else if decision = "deny" then
        FailQuickConnect(Translate("quickconnect_err_denied"))
    else if decision = "expire" then
        FailQuickConnect(Translate("quickconnect_err_expired"))
    else
        FailQuickConnect(Translate("quickconnect_err_status"))
    end if
end sub

' The exchange is the money frame: on success the session is ALREADY
' persisted inside ApiClient.quickConnectToken (login() law), so the tail
' is the login-success tail verbatim. Every failure route drops the
' secret first - it is either spent, wrong, or never working again.
sub HandleQuickConnectToken(result as Object)
    if m.qcPending <> "token" then return
    if result.requestId <> m.qcSeq then return
    m.qcPending = ""
    m.qcSecret = ""

    if result.ok <> true or not QuickConnectTokenPayloadValid(result.data) then
        ' The token endpoint collapses unknown/spent/wrong-secret/expired
        ' to ONE 404 pairing_not_found; transport buckets keep their own
        ' honest sentence; anything else is a plain exchange failure.
        ' [S-roku-09b] The structural read rides the boxed-String law in
        ' source/lib/QuickConnectLaws.brs (Check 108): the device boxes
        ' payload strings as "roString", the headless interpreter answers
        ' "String" - a read admitting only one spelling is live on device
        ' and blind in the battery, so IsQuickConnectString owns the gate.
        code = ""
        if result.data <> invalid and type(result.data) = "roAssociativeArray" then
            if result.data.DoesExist("code") and IsQuickConnectString(result.data.code) then
                code = result.data.code
            end if
        end if
        envelopeError = SafeErrorMessage(result.error, "")
        if code = "pairing_not_found" or envelopeError = "pairing_not_found" then
            FailQuickConnect(Translate("quickconnect_err_expired"))
        else if IsTransportReason(envelopeError) then
            FailQuickConnect(TranslateTransportReason(envelopeError))
        else
            FailQuickConnect(Translate("quickconnect_err_exchange"))
        end if
        return
    end if

    ' Signed in. The code on screen has been consumed - pull it down, then
    ' ride the exact password-login tail (serialized getMyServers probe).
    m.qcActive = false
    if m.quickCodeLabel <> invalid then
        m.quickCodeLabel.text = ""
        m.quickCodeLabel.visible = false
    end if
    HideError()
    ShowStatus(Translate("login_status_loading"))

    m.apiTask.request = { op: "getMyServers" }
    m.apiTask.control = "run"
end sub

' One-shot re-arm: the tick just fired (timer is stopped), so a plain
' start with the wanted cadence arms the next poll. No state probing -
' the intent flags own truth, per the RT-047 idiom's law.
sub StartQuickConnectPoll(delayMs as Integer)
    if m.qcTimer = invalid then return
    seconds = Int(delayMs / 1000)
    if seconds < 1 then seconds = 1
    m.qcTimer.duration = seconds
    m.qcTimer.control = "start"
end sub

sub StopQuickConnectPoll()
    if m.qcTimer <> invalid then
        m.qcTimer.control = "stop"
    end if
end sub

' Terminal pairing route: stop the tick, wipe the secret from memory and
' the code from screen, restore BOTH entries, speak the failure. The
' username/password fields are deliberately untouched.
sub FailQuickConnect(message as String)
    StopQuickConnectPoll()
    m.qcActive = false
    m.qcPending = ""
    m.qcAwaiting = false
    m.qcSecret = ""
    if m.quickCodeLabel <> invalid then
        m.quickCodeLabel.text = ""
        m.quickCodeLabel.visible = false
    end if
    HideStatus()
    ShowError(message)
    ReEnableButton()
end sub

' Timer tick: fire ONE status frame per pairing step; an unanswered frame
' in flight swallows the tick (the response re-arms the next one).
sub OnQuickConnectTimer(event as Object)
    if not m.qcActive or m.qcPending <> "status" then return
    if m.qcAwaiting then return
    m.qcAwaiting = true
    m.qcSeq = m.qcSeq + 1
    m.apiTask.request = { op: "quickConnectStatus", code: m.qcCode, requestId: m.qcSeq }
    m.apiTask.control = "run"
end sub

sub OnRequestClose(event as Object)
    ' Scene close mid-pairing: stop the tick, drop the secret.
    StopQuickConnectPoll()
    m.qcActive = false
    m.qcPending = ""
    m.qcAwaiting = false
    m.qcSecret = ""
end sub

' ReEnableButton - re-enables the login button on every failure path.
' [S-roku-09] It now speaks for BOTH entries: the password path disabled
' the quick-connect button too while a login was in flight, so every
' failure route must restore both - one choke, no half-dark form.
sub ReEnableButton()
    if m.loginButton <> invalid then
        m.loginButton.disabled = false
    end if
    if m.quickConnectButton <> invalid then
        m.quickConnectButton.disabled = false
    end if
end sub

sub ShowError(message as String)
    if m.errorLabel <> invalid then
        m.errorLabel.text = message
        m.errorLabel.visible = true
    end if
end sub

sub HideError()
    if m.errorLabel <> invalid then
        m.errorLabel.visible = false
    end if
end sub

sub ShowStatus(message as String)
    if m.statusLabel <> invalid then
        m.statusLabel.text = message
        m.statusLabel.visible = true
    end if
end sub

sub HideStatus()
    if m.statusLabel <> invalid then
        m.statusLabel.visible = false
    end if
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    ' M-ROKU-16 (review roku__gameux M1): Back is never disabled here. The old
    ' arm swallowed the press, so a user on the login screen could not leave
    ' the channel except via Home/power — a certification violation and a
    ' contradiction of docs/navigation.md, whose root-back law already covers
    ' every bootstrap screen. Returning false bubbles the press to
    ' PhlixApp.OnKeyEvent: at the empty stack it raises exitChannel and
    ' main.brs exits cleanly, no black dead-screen in between (CHECK31).
    ' Pinned by CHECK47 R1 (bootstrap OnKeyEvent must not consume back).
    return false
end function

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("usernameLabel")
    if n <> invalid then n.text = Translate("login_username")
    n = m.top.findNode("passwordLabel")
    if n <> invalid then n.text = Translate("login_password")
    ' [MJ-15] hintText is the real TextEditBox field; the old `hint=` never
    ' existed, so these placeholders rendered nothing and were invisible to
    ' the CHECK25 translate net (fixed by CHECK74). English XML values are
    ' the fallback; the same catalog keys as the labels above speak them.
    n = m.top.findNode("usernameInput")
    if n <> invalid then n.hintText = Translate("login_username")
    n = m.top.findNode("passwordInput")
    if n <> invalid then n.hintText = Translate("login_password")
    n = m.top.findNode("loginButton")
    if n <> invalid then n.text = Translate("login_button")
    ' [S-roku-09] The pairing entry's chrome (CHECK25 override path).
    n = m.top.findNode("quickConnectButton")
    if n <> invalid then n.text = Translate("quickconnect_button")
end sub
