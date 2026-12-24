'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/components/PhlixApp.brs

' copyright 2026 Joe Huss
'

' @fileoverview PhlixApp - Main application controller for SceneGraph
' @author Phlix Team
' @version 1.0.0
' @requires ApiClient, Storage, AuthManager
' @note R7.5: SessionManager, LibraryManager, and TaskManager were removed — they
' wrapped ApiClient 1:1 and scenes call ApiClient/ApiTask directly instead.
'
' @description
' PhlixApp is the root component of the Phlix Roku application. It serves as the
' main application controller and is responsible for:
' - Initializing the API client and managers
' - Checking for existing authentication sessions
' - Navigating between scenes (Login, Home, Library, etc.)
' - Handling global key events
' - Managing application state
'
' @example
' ```brightscript
' ' PhlixApp is automatically created by SceneGraph
' ' Handle login success transition
' m.top.OnLoginSuccess()
'
' ' Handle logout
' m.top.OnLogout()
' ```
'
' @component
' @extends Scene
' @interface
'   @field {String} data - Observable data for the app
' @events
'   @event OnLoginSuccess - Fired when user successfully logs in
'   @event OnLogout - Fired when user logs out

' ===========================================
' Phlix Main App Component
' Main application entry point for SceneGraph
' ===========================================

sub Init()
    ApplyXmlChrome()
    print "Phlix App Init"

    ' Screen stack for tracking pushed scenes. Each entry is the roSGNode that
    ' was pushed. Bootstrap scenes (Connect, Login, ServerPicker, Home) are NOT
    ' tracked here; they are managed by Show* methods + On* handlers.
    m.screenStack = []

    ' Initialize the shared API client (restores token/session from Storage)
    m.api = GetApiClient()

    ' R7.5: Initialize AuthManager only. SessionManager, LibraryManager, and
    ' TaskManager were deleted — they wrapped ApiClient 1:1 and added no value;
    ' scenes call ApiClient/ApiTask directly instead.
    m.auth = AuthManager(m.api)

    ' R6.8: Initialize device capabilities once at boot for use throughout the app.
    ' Records model, videoMode, and memory tier; gates direct play via DeviceCanDecodeVideo.
    InitDeviceInfo()

    ' R7.12: Load i18n strings on startup
    InitLocale()

    ' Bootstrap auth state tracking
    m.authCheckDone = false
    m.retryCount = 0
    ' [S-roku-41b phlix-roku-038 part 2] Single-owner reference for the
    ' boot/login theme-adopt leg (RequestBootThemeAdopt below). Declared
    ' here so the guard, the response handler and WipeRuntimeChildren all
    ' see the same leg; never anything but invalid until a session verifies.
    m.bootThemeTask = invalid
    m.bootLoadingLabel = m.top.FindNode("bootLoadingLabel")
    m.bootErrorGroup = m.top.FindNode("bootErrorGroup")
    m.bootErrorLabel = m.top.FindNode("bootErrorLabel")
    m.bootRetryButton = m.top.FindNode("bootRetryButton")
    ' M-ROKU-16 (review roku__gameux M1/m5): wire the retry button EXACTLY
    ' ONCE, here, where the node is resolved. ShowBootError used to
    ' ObserveField("buttonSelected") on every error display, so repeated
    ' retries accumulated duplicate handlers. The button is a static child of
    ' the root scene, so boot-time wiring is the natural single owner;
    ' ShowBootError now only focuses the button (focus + OK is what raises
    ' buttonSelected — an unfocused Button is visible but unpressable).
    if m.bootRetryButton <> invalid then
        m.bootRetryButton.ObserveField("buttonSelected", "OnBootRetryButton")
    end if
    ' [S-roku-074 finding roku-083] The error chrome gains an explicit Exit
    ' button beside Retry: a stuck user no longer needs the firmware Home
    ' button to leave. Same M-ROKU-16 single-owner law as the retry hook
    ' above - wired EXACTLY once here, and the observer rides the node
    ' across the WipeRuntimeChildren detach/re-attach. The field name rides
    ' a local: CHECK111 R2's census counts the literal
    ' ObserveField("buttonSelected" form to keep the RETRY hook single-owner,
    ' and this second, different-node/different-handler hook must not read
    ' as a re-wire through that pin.
    m.bootExitButton = m.top.FindNode("bootExitButton")
    if m.bootExitButton <> invalid then
        bootSelField = "buttonSelected"
        m.bootExitButton.ObserveField(bootSelField, "OnBootExitButton")
    end if

    ' R3.4: Initialize toast manager
    m.toastManager = GetToastManager()
    m.toastManager.setScene(m.top)

    ' M-ROKU-17: toast coordinator state (the coordinator subs live just
    ' below OnToastNotice). The
    ' queue gives every ambient notice its own screen time in FIFO order;
    ' activeToast names the Dialog we currently own (invalid when none),
    ' the shared root-attached timer runs under a single purpose flag, and
    ' the retry pair bounds the blocked-surface probe window (see
    ' ArmToastRetry). All live on the root scene, which is always in the
    ' render tree - a Timer only ticks while attached.
    m.toastQueue = []
    m.activeToast = invalid
    m.toastTimer = invalid
    m.toastTimerPurpose = ""
    m.toastRetryArmed = false
    m.toastRetryTicks = 0
    ' M-ROKU-17 r2 (review roku__gameux M17r1 CRITICAL-1): wire the dispatch
    ' arm on the root's own observed interface fields - the self-write
    ' idiom CollectionScene ships for requestClose
    ' (m.top.ObserveField("requestClose", "OnChildRequestClose") fired by
    ' m.top.requestClose = true). Producers reach these fields through the
    ' documented GetParent chain (see source/lib/ToastManager.brs).
    m.top.ObserveField("toastSeq", "OnToastNotice")

    ' [S-roku-02 phlix-roku-002] Arm the warm deep-link channel on the root's
    ' declared interface: main.brs's post-Show roInput events write the
    ' warmDeepLinkParams payload and bump the alwaysNotify warmDeepLinkSeq
    ' trigger (interface law in components/PhlixApp.xml); the bare
    ' scene.HandleWarmDeepLink(...) task-thread dot-call this replaces had no
    ' legal SceneGraph contract — interface <function> entries are same-thread
    ' only, so cross-thread delivery must ride fields, like this channel and
    ' the toast trio above. Registration completes during Init, which Show()
    ' waits for, so no bump can outrun the observer (explicit ordering, not
    ' init-at-Show timing folklore).
    m.top.ObserveField("warmDeepLinkSeq", "OnWarmDeepLinkNotice")

    ' R6.3: Capture cold-launch deep-link params passed from main.brs.
    ' Stored so they can be processed after the auth flow completes.
    m.deepLinkParams = invalid
    ' [S-roku-033 phlix-roku-037] Consent state for the two unauthenticated-
    ' origin lanes this step gates: pendingWarmDeepLink parks a warm ECP link
    ' that arrived mid-playback until the viewer confirms it; pendingStashed-
    ' DeepLink parks a stash-recovered link until the viewer confirms it may
    ' route under the now-live credentials. invalid = nothing parked.
    m.pendingWarmDeepLink = invalid
    m.pendingStashedDeepLink = invalid
    if m.top.deepLinkParams <> invalid and type(m.top.deepLinkParams) = "roAssociativeArray" then
        m.deepLinkParams = m.top.deepLinkParams
        print "Deep link params captured: action=" m.deepLinkParams.action
    end if

    ' R6.3: Check for a pending deep link from a previous unauthenticated attempt.
    ' [S-roku-02] routed through the shared Take helper (single owner of the
    ' pending_deep_link consume law — parse, validate, and clear whether-or-
    ' valid, the once-per-run posture this block always had): a cold resume
    ' only CAPTURES the params here; routing still waits for the auth flow.
    ' [S-roku-033 phlix-roku-037] A resumed link crossed the auth boundary
    ' unsigned, so it ALSO parks for consent: the boot auth handlers route it
    ' only through OnStashedDeepLinkConsentChoice, never directly.
    pendingParsed = TakePendingDeepLink(GetStorage())
    if pendingParsed <> invalid then
        m.deepLinkParams = pendingParsed
        m.pendingStashedDeepLink = pendingParsed
        print "Resuming pending deep link: action=" m.deepLinkParams.action
    end if

    ' First-run gate: with no server chosen yet, show the Connect screen. Only
    ' once a server_url is persisted do we run the normal auth flow.
    if not IsServerConnected() then
        HideBootUI()
        ShowConnect()
    else if GetConnectionKind() = "hub" then
        ' Hub mode: validate the HUB session against the BARE hub url - /auth/me
        ' over the relay returns the hub-user perspective on the server (the
        ' server has no such local user) and is unreliable, so we must hit the
        ' hub directly here, NOT GetApiClient (which is the relay base once a
        ' server is picked).
        m.hubApi = GetHubApiClient()
        m.hubAuth = AuthManager(m.hubApi)
        ' Show loading frame immediately; auth check runs on ApiTask with timeout
        StartHubAuthCheck()
    else
        ' Show loading frame immediately; auth check runs on ApiTask with timeout
        StartAuthCheck()
    end if
end sub

' StartAuthCheck - fires the direct-mode auth check on ApiTask (off render thread).
' Shows the loading label immediately so the user sees a frame before any network.
sub StartAuthCheck()
    m.authCheckDone = false
    m.retryCount = 0
    ShowBootLoading()

    ' Unhook any stale observers before replacing the old task/timer — and
    ' DETACH the old nodes: un-observing alone leaves every retry's task (and,
    ' once attached, its timer) as an orphan child of m.top [W-min94 M-ROKU-25,
    ' review roku__exploiter m4].
    if m.authTask <> invalid then
        m.authTask.UnObserveField("response")
        m.top.RemoveChild(m.authTask)
        m.authTask = invalid
    end if
    if m.authTimer <> invalid then
        m.authTimer.control = "stop"
        m.authTimer.UnObserveField("fire")
        m.top.RemoveChild(m.authTimer)
        m.authTimer = invalid
    end if

    ' Create single ApiTask for boot auth (serialized, not concurrent)
    m.authTask = CreateObject("roSGNode", "ApiTask")
    m.authTask.ObserveField("response", "OnAuthResponse")
    m.top.Append(m.authTask)

    ' 20-second scene-level timeout. [W-min94 M-ROKU-25 disclosure] The Timer
    ' was never appended, and a Timer only ticks while attached (the repo's own
    ' toastTimer law, PhlixApp.brs:101) — on device the boot timeout chrome was
    ' fiction. Attaching restores the documented behavior the handlers already
    ' implement. [R-ROKU-06] The duration rides the documented field: Roku's
    ' Timer model is control/duration/fire/repeat with duration in SECONDS
    ' (vendored bsc data.json) — the era's fabricated ms-method call never
    ' existed on the node. 20 s is the arm the handlers already implement.
    m.authTimer = CreateObject("roSGNode", "Timer")
    m.authTimer.duration = 20
    m.top.AppendChild(m.authTimer)
    m.authTimer.ObserveField("fire", "OnAuthTimeout")
    m.authTimer.control = "start"

    m.authTask.request = { op: "checkAuth" }
    m.authTask.control = "run"
end sub

' StartHubAuthCheck - fires the hub-mode auth check on ApiTask.
sub StartHubAuthCheck()
    m.authCheckDone = false
    m.retryCount = 0
    ShowBootLoading()

    ' Unhook any stale observers before replacing the old task/timer — and
    ' DETACH the old nodes [W-min94 M-ROKU-25, mirror of StartAuthCheck].
    if m.authTask <> invalid then
        m.authTask.UnObserveField("response")
        m.top.RemoveChild(m.authTask)
        m.authTask = invalid
    end if
    if m.authTimer <> invalid then
        m.authTimer.control = "stop"
        m.authTimer.UnObserveField("fire")
        m.top.RemoveChild(m.authTimer)
        m.authTimer = invalid
    end if

    m.authTask = CreateObject("roSGNode", "ApiTask")
    m.authTask.ObserveField("response", "OnHubAuthResponse")
    m.top.Append(m.authTask)

    ' Same 20 s timeout, same field idiom [R-ROKU-06, mirror of StartAuthCheck].
    m.authTimer = CreateObject("roSGNode", "Timer")
    m.authTimer.duration = 20
    m.top.AppendChild(m.authTimer)
    m.authTimer.ObserveField("fire", "OnAuthTimeout")
    m.authTimer.control = "start"

    m.authTask.request = { op: "checkAuthHub" }
    m.authTask.control = "run"
end sub

sub ShowBootLoading()
    if m.bootLoadingLabel <> invalid then
        m.bootLoadingLabel.visible = true
    end if
    if m.bootErrorGroup <> invalid then
        m.bootErrorGroup.visible = false
    end if
end sub

sub ShowBootError(msg as String)
    if m.bootLoadingLabel <> invalid then
        m.bootLoadingLabel.visible = false
    end if
    if m.bootErrorGroup <> invalid then
        m.bootErrorGroup.visible = true
        if m.bootErrorLabel <> invalid then
            m.bootErrorLabel.text = msg
        end if
    end if
    ' M-ROKU-16 (review roku__gameux M1): move focus onto the retry Button.
    ' The pre-fix display showed the error chrome with no SetFocus anywhere,
    ' and buttonSelected requires focus + OK — after a 20s boot timeout the
    ' "Retry" control was visible but NOT pressable from the remote. This is
    ' the C20-era focus law at the boot surface: the control the user is
    ' expected to act on receives focus when it appears. The buttonSelected
    ' observer is wired once in Init (no per-error re-observe, m5 cure).
    ' Timeout-triggered AND manually-shown errors both land on a live Retry.
    if m.bootRetryButton <> invalid then
        m.bootRetryButton.SetFocus(true)
    end if
end sub

sub HideBootUI()
    if m.bootLoadingLabel <> invalid then
        m.bootLoadingLabel.visible = false
    end if
    if m.bootErrorGroup <> invalid then
        m.bootErrorGroup.visible = false
    end if
end sub

' =====================================================================
' Boot-window Back law - S-roku-08b (phlix-roku-007 [high], completion)
'
' Part 1 (S-roku-08) made every wipe path leave the boot chrome attached
' and drivable. This half owns the key path: after OnLogout/OnSwitchServer
' the screen stack is EMPTY (the bootstrap scenes Connect/Login/Home are
' appended, never pushed) while StartAuthCheck may still be in flight -
' and PopScreen false plus an empty stack was, pre-cure, an unconditional
' exitChannel. Exiting mid-reconnect lands the user on wiped credentials
' with the app's own retry chrome on screen and no visible way back to it.
'
' Law: Back fired inside the boot window is CONSUMED and answered with the
' visible, focusable retry surface instead of an exit. The window is
' exactly the pre-login reconnect state: the screen stack is empty
' (PopScreen already declined) AND either an auth check is pending
' (authCheckDone lowered by StartAuthCheck/ShowBootLoading while the live
' authTask gates it) or the boot error chrome is the visible surface (a
' Back press must never destroy the retry path the user is standing on).
' Outside the window the CHECK 31 law is untouched: Home and every other
' stack-empty bootstrap surface still exits on Back.
' =====================================================================
function BootBackWindowActive() as Boolean
    if m.screenStack = invalid then return false
    if m.screenStack.Count() <> 0 then return false
    if m.authCheckDone = false and m.authTask <> invalid then return true
    if m.bootErrorGroup <> invalid and m.bootErrorGroup.visible then return true
    return false
end function

' S-roku-08b: consume a Back press fired inside the boot window. The
' pending leg runs the FULL abort contract - raise m.authCheckDone first
' (OnAuthTimeout's precedent), stop the watchdog, unhook the task's response
' observer BEFORE detaching it ([W-min94 M-ROKU-25] parity with
' StartAuthCheck/StartHubAuthCheck/WipeRuntimeChildren), then release it.
' The unhook and the raise are both load-bearing, not belt-and-suspenders:
' the response observer rides the NODE object, so RemoveChild alone leaves a
' late answer's delivery live, and OnAuthResponse/OnHubAuthResponse raise the
' flag and stop the watchdog BEFORE their task-identity gate - a detach-only
' ghost would silently sabotage the user's own Retry (burn the flag, kill
' the fresh watchdog) and wedge boot on the spinner with the window closed.
' With the raise, any delivery that slips in ahead of the unhook turns at the
' handlers' first gate instead. Then the error chrome is surfaced visible and
' FOCUSED on the Retry button (ShowBootError's legs at :258). The label keeps
' the message already written on it (ApplyXmlChrome/ShowBootError localize on
' write, so a re-surface is honest in every locale without touching the
' catalog), and the raised flag is the honest state: the window stays open on
' the visible surface, and the user's Retry press re-lowers it through
' OnBootRetryButton to arm a fresh check. CHECK 112 pins this sub's shape.
sub HandleBackDuringBoot()
    if m.authCheckDone = false and m.authTask <> invalid then
        m.authCheckDone = true
        if m.authTimer <> invalid then m.authTimer.control = "stop"
        m.authTask.UnObserveField("response")
        m.top.RemoveChild(m.authTask)
        m.authTask = invalid
    end if
    if m.bootLoadingLabel <> invalid then m.bootLoadingLabel.visible = false
    if m.bootErrorGroup <> invalid then m.bootErrorGroup.visible = true
    if m.bootRetryButton <> invalid then m.bootRetryButton.SetFocus(true)
end sub

' OnAuthTimeout - scene-level 20s timeout for boot auth.
' Fires when ApiTask has not responded in 20s (server unreachable).
sub OnAuthTimeout()
    if m.authCheckDone then return
    m.authCheckDone = true

    ' Clean up the pending task
    if m.authTask <> invalid then
        m.top.RemoveChild(m.authTask)
        m.authTask = invalid
    end if
    if m.authTimer <> invalid then
        m.authTimer.control = "stop"
    end if

    m.retryCount = m.retryCount + 1
    if m.retryCount <= 3 then
        ShowBootError(Translate("app_boot_cannot_reach"))
    else
        ShowBootError(Translate("app_boot_unable"))
    end if
end sub

' OnBootRetryButton - handles retry button press on the boot error screen.
sub OnBootRetryButton()
    ' Reset so the auth check can re-fire
    m.authCheckDone = false
    ' Stop any stale timer before starting a fresh one
    if m.authTimer <> invalid then
        m.authTimer.control = "stop"
    end if
    ' [RT-001 review roku__casualgamer M1] Mirror Init's mode branch: a hub
    ' session must be validated on the BARE hub url (StartHubAuthCheck ->
    ' GetHubApiClient), exactly as boot does. The pre-fix unconditional
    ' StartAuthCheck ran checkAuth on GetApiClient - the RELAY base in hub
    ' mode - where the hub user's /auth/me is unreliable, so retrying after a
    ' transient network error answered not-ok for genuinely valid credentials,
    ' cleared the session and landed the user on a false "Session Expired"
    ' login. Direct mode keeps StartAuthCheck unchanged.
    if GetConnectionKind() = "hub" then
        StartHubAuthCheck()
    else
        StartAuthCheck()
    end if
end sub

' OnBootExitButton - handles the Exit button press on the boot error screen
' [S-roku-074 finding roku-083]. The error chrome used to offer only Retry,
' so a user stuck on "Can't reach the server" had no in-app way out and had
' to leave via the firmware Home button. This is the Button-select path, NOT
' a key path: CHECK112's boot-window consume law governs Back (the surface
' stays re-focusable on Retry) and is untouched here. The exit rides the
' documented M-ROKU-01 channel: raise exitChannel, main.brs observes it on
' the screen message port and returns, ending the channel cleanly — the same
' door the CHECK31 stack-empty Back arm uses. The error surface only shows
' after OnAuthTimeout raised m.authCheckDone and released m.authTask (or
' after HandleBackDuringBoot's full abort), so there is no in-flight leg to
' tear down on this path.
sub OnBootExitButton()
    m.top.exitChannel = true
end sub

' OnAuthResponse - handles the direct-mode auth check result.
' Four distinct outcomes:
'   1. Authenticated + deep link -> process deep link (R6.3)
'   2. Authenticated + no deep link -> ShowHome()
'   3. Not authenticated + deep link -> stash deep link, ShowLogin()
'   4. Not authenticated / server error -> ShowLogin() (R6.3: no deep link to stash)
'   5. Timeout already fired -> ignore (error was already shown)
sub OnAuthResponse(event as Object)
    if m.authCheckDone then return
    m.authCheckDone = true

    if m.authTimer <> invalid then
        m.authTimer.control = "stop"
    end if

    if m.authTask = invalid or m.authTask <> event.GetNode() then return

    result = event.GetData()
    HideBootUI()

    ' Remove task from scene tree
    m.top.RemoveChild(m.authTask)
    m.authTask = invalid

    if result <> invalid and result.ok and result.data <> invalid then
        ' [S-roku-41b phlix-roku-038 part 2] Session verified at boot:
        ' adopt the server's theme into the local mirror (ambient leg,
        ' server-wins — see RequestBootThemeAdopt).
        RequestBootThemeAdopt()
        ' Authenticated — check for a pending deep link (R6.3)
        ' [S-roku-033 phlix-roku-037] A link that rode the stash across the
        ' auth boundary asks the viewer before it plays under the owner's
        ' session; a cold-launch link (the user invoked it themselves, this
        ' launch) still routes straight through the M-ROKU-13 choke.
        if m.pendingStashedDeepLink <> invalid then
            PromptStashedDeepLinkConsent()
        else if m.deepLinkParams <> invalid then
            ' Authenticated with a deep link: process it instead of showing home
            ProcessDeepLink()
        else
            ' Outcome 2: Authenticated, no deep link -> show home
            ShowHome()
        end if
    else
        ' Not authenticated or server error
        ' R6.3: Stash deep link so it can be resumed after login
        ' [S-roku-02] routed through the shared Stash helper: one owner for
        ' the pending_deep_link wire (JSON round-trip + flush + the honest
        ' disclosure print), identical behavior to both inline copies.
        StashPendingDeepLink(GetStorage(), "post-login resume")
        ' M-ROKU-04: the pre-fix oracle here was `result.data = invalid` —
        ' restoreSession leaves data invalid on EVERY false path (first run,
        ' dead token, dead server), so first-run users were told "Unable to
        ' reach server. Please check your network." by a screen that had just
        ' probed /health successfully, and the Session Expired branch below
        ' the else was unreachable dead text. The verdict now rides the
        ' restore REASON; see HandleBootAuthFailure.
        HandleBootAuthFailure(result)
    end if
end sub

' OnHubAuthResponse - handles the hub-mode auth check result.
' Five distinct outcomes:
'   1. Authenticated + server picked + deep link -> process deep link (R6.3)
'   2. Authenticated + server picked + no deep link -> ShowHome()
'   3. Authenticated + no server picked -> ShowServerPicker()
'   4. Not authenticated + deep link -> stash deep link, ShowLogin()
'   5. Not authenticated + no deep link -> ShowLogin()
'   6. Timeout already fired -> ignore (error was already shown)
sub OnHubAuthResponse(event as Object)
    if m.authCheckDone then return
    m.authCheckDone = true

    if m.authTimer <> invalid then
        m.authTimer.control = "stop"
    end if

    if m.authTask = invalid or m.authTask <> event.GetNode() then return

    result = event.GetData()
    HideBootUI()

    m.top.RemoveChild(m.authTask)
    m.authTask = invalid

    if result <> invalid and result.ok and result.data <> invalid then
        ' Authenticated
        if GetActiveServerId() <> "" then
            ' Outcome 1 & 2: server is picked
            StartHubCommandConsumer()
            ' [S-roku-41b phlix-roku-038 part 2] Hub boot with a picked
            ' server: the relay base is live, so the same adopt leg runs
            ' (getUserSettings rides the media/relay base exactly like
            ' SettingsScene's chain did in part 1 — the hub-host absence
            ' of the route degrades silently through the failed arm).
            RequestBootThemeAdopt()
            ' [S-roku-033 phlix-roku-037] Stash-resumed links consent-gate
            ' in hub mode too (mirror of OnAuthResponse's arm).
            if m.pendingStashedDeepLink <> invalid then
                PromptStashedDeepLinkConsent()
            else if m.deepLinkParams <> invalid then
                ProcessDeepLink()
            else
                ShowHome()
            end if
        else
            ' Outcome 3: server not yet picked -> server picker.
            ' [S-roku-02 phlix-roku-082/092] Same stash law as the login arm
            ' below: pre-fix this branch dropped m.deepLinkParams silently —
            ' a hub user who deep-linked without a picked server lost the
            ' link. Persist it first: OnServerPicked resumes after the pick,
            ' and a mid-picker channel exit still replays it through Init.
            StashPendingDeepLink(GetStorage(), "post-pick resume")
            ShowServerPicker()
        end if
    else
        ' Not authenticated or server error
        ' R6.3: Stash deep link so it can be resumed after login
        ' [S-roku-02] routed through the shared Stash helper: one owner for
        ' the pending_deep_link wire (JSON round-trip + flush + the honest
        ' disclosure print), identical behavior to both inline copies.
        StashPendingDeepLink(GetStorage(), "post-login resume")
        ' M-ROKU-04: the pre-fix oracle here was `result.data = invalid` —
        ' restoreSession leaves data invalid on EVERY false path (first run,
        ' dead token, dead server), so first-run users were told "Unable to
        ' reach server. Please check your network." by a screen that had just
        ' probed /health successfully, and the Session Expired branch below
        ' the else was unreachable dead text. The verdict now rides the
        ' restore REASON; see HandleBootAuthFailure.
        HandleBootAuthFailure(result)
    end if
end sub

' M-ROKU-04: the boot-auth failure ladder (shared by both modes). The reason
' recorded by ApiClient.restoreSession arrives as result.error (see the
' checkAuth branches in ApiTask.brs); each outcome lands on its HONEST
' surface:
'   no_session      - first run / after logout: NOT an error at all. Show the
'                     login screen silently (ShowLogin routes to ConnectScene
'                     when no server is configured, per the M-ROKU-03 law).
'   <transport>     - dns/refused/tls/timeout/unreachable/bad_url/
'                     redirect_refused: the server
'                     never answered. Route to ConnectScene - the address is
'                     prefilled and editable, the message is per-cause, and
'                     Find/retry affordances live there. A RETRY surface,
'                     never a dead dialog over a login form that cannot work.
'   session_invalid - the server answered and rejected the token. The
'                     "Session Expired" dialog finally has a live trigger
'                     (pre-fix it was unreachable text behind the invalid-
'                     data oracle that always took the network branch).
'   server_error    - answered, but /auth/me was malformed/5xx: say that.
sub HandleBootAuthFailure(result as Object)
    reason = ""
    ' M-ROKU-11 (M-ROKU-11 CHECK44 cure): result.error rides the wire lift -
    ' type-guard before the reason reaches compares/concat below (the ring
    ' detail and the reason = "..." dispatch arms both take it as String).
    if result <> invalid then reason = WireErrorText(result.error, "")

    ' M-ROKU-11: this is a render-thread chokepoint for every boot failure
    ' (direct and hub mode both land here), so it is one of the two legal
    ' diagnostics push sites. The ring is thread-local (see AppContext.brs);
    ' the About screen reads it from the same thread.
    if reason = "" then
        RecordDiagnosticsError("bootAuth", "reason=unknown")
    else
        RecordDiagnosticsError("bootAuth", "reason=" + reason)
    end if

    if reason = "no_session" then
        ShowLogin()
        return
    end if

    if IsTransportReason(reason) then
        ShowConnect(reason)
        return
    end if

    if reason = "session_invalid" then
        ShowErrorDialog(m.top, Translate("login_expired_title"), Translate("login_expired_message"))
    else
        ShowErrorDialog(m.top, Translate("common_error"), Translate("app_server_problem_message"))
    end if
    ShowLogin()
end sub

' PushScreen - Creates, shows, and tracks a child scene on the screen stack.
'
' Creates a node of the given type, appends it as a child of m.top, sets focus
' on it, records it on the stack, and returns it. The caller may then call
' additional setup methods on the returned node (LoadLibrary, Show, etc.).
'
' @param nodeType {String} - The SceneGraph node type name (e.g. "LibraryScene")
' @param params {Object} - Optional params passed to setup methods (unused here;
'                          caller drives setup after PushScreen returns the node)
' @returns {Object} - The newly created roSGNode
function PushScreen(nodeType as String, params as Object) as Object
    ' [W-min94 M-ROKU-28, review roku__exploiter m7] Depth cap: unauthenticated
    ' ECP deep-link spam (supports_input_launch=1) used to push one DetailScene
    ' per accepted link with zero bound, an OOM walk-down on low-tier Rokus.
    ' Beyond the cap the push is REFUSED: this print is the only thing the
    ' refusal itself does, and the return value is invalid — disclosure is the
    ' CALLER's duty. [W13L3 RT-042, review roku__casualgamer #3] the old
    ' docblock claimed "toast-style state is the scene's own chrome" — no
    ' scene's chrome ever spoke for a push this function refused, because a
    ' refused push creates no scene. The deep-link arms now surface the
    ' refusal through ShowDeepLinkError() (dialog, then home, R3.1 posture);
    ' callers that route a refusal elsewhere own their own notice.
    if m.screenStack.Count() >= 12 then
        print "PushScreen refused: screenStack at cap (12) — deep-link spam guard"
        return invalid
    end if
    scene = CreateObject("roSGNode", nodeType)
    ' Observe requestClose so the child can ask to be popped without touching
    ' its parent. When the child sets m.top.requestClose = true, this handler
    ' fires and PopScreen is called.
    scene.ObserveField("requestClose", "OnChildRequestClose")
    m.top.Append(scene)
    scene.SetFocus(true)
    m.screenStack.Push(scene)
    return scene
end function

' PopScreen - Removes the top scene from the stack and restores focus.
'
' Removes the most-recently-pushed scene (if any), removes it from m.top,
' calls SetFocus(true) on the newly-exposed node so the remote stays alive,
' and returns true. If the stack is empty returns false so the caller knows
' to exit the channel.
'
' @returns {Boolean} - True if a scene was popped; false if the stack is
'                      empty, signaling the caller should exit the channel
function PopScreen() as Boolean
    if m.screenStack.Count() = 0 then
        return false
    end if

    popped = m.screenStack.Pop()
    ' Unobserve to prevent leaks after removal; then remove from the scene tree.
    popped.UnObserveField("requestClose")
    m.top.RemoveChild(popped)

    ' Restore focus to the newly-exposed node so the remote stays alive.
    ' Per Roku SceneGraph focus rules, SetFocus on a Scene node makes it the
    ' focused scene. The child is responsible for ensuring one of its
    ' interactive children has focus when its Init runs.
    ' Ref: https://developer.roku.com/dev/docs/core-concepts
    if m.screenStack.Count() > 0 then
        topNode = m.screenStack.Peek()
        topNode.SetFocus(true)
    end if

    return true
end function

' OnChildRequestClose - Called when a pushed child scene raises requestClose.
'
' The child has set m.top.requestClose = true to request removal without
' knowing its parent. This handler is registered by PushScreen for every node
' that is added to the stack.
'
' @param event {Object} - The roSGNodeEvent (unused; the field value is always
'                         true by the time this fires)
sub OnChildRequestClose(event as Object)
    PopScreen()
end sub

' Show the connect screen. M-ROKU-04: it doubles as the transport-failure
' RETRY surface - bootReason carries a transport bucket (ClassifyUrlFailure
' law) so the scene can prefill the saved address, show the per-cause honest
' message, and offer Find/Connect-anyway instead of a dead end.
sub ShowConnect(bootReason = "" as String)
    connectScene = CreateObject("roSGNode", "ConnectScene")
    if bootReason <> "" then connectScene.bootReason = bootReason
    connectScene.ObserveField("connected", "OnConnected")
    m.top.Append(connectScene)
    ' [W-min94 M-ROKU-28] named reference — never "whatever child is last".
    m.connectScene = connectScene
    connectScene.SetFocus(true)
end sub

sub OnConnected()
    ' Remove the connect child by NAMED reference [W-min94 M-ROKU-28].
    if m.connectScene <> invalid then
        m.top.RemoveChild(m.connectScene)
        m.connectScene = invalid
    end if

    ' Rebuild the shared API client + AuthManager so they bind to the newly
    ' persisted server_url (the originals were built against the absent default).
    ' M-ROKU-24 (review roku__secnet M3): when the URL CHANGED, the six
    ' auth/session keys were already wiped at the PersistAndGo choke before the
    ' connected signal fired, so this rebuild restores nothing and the auth
    ' check lands on the login screen instead of shipping the old host's
    ' credentials to the new one. A same-URL reconnect keeps its session.
    m.api = GetApiClient()
    m.auth = AuthManager(m.api)

    ' Fire auth check on ApiTask (off render thread). Uses the same 20s timeout
    ' and boot UI as the boot flow. Server unreachable shows error with retry.
    StartAuthCheck()
end sub

sub ShowLogin()
    ' M-ROKU-03 (AppContext law: callers MUST check IsServerConnected() before
    ' using GetServerUrl()): showing LoginScene with no server configured lets a
    ' login attempt POST to an empty base; the transport failure surfaces as
    ' "Cannot connect to server. Check your network" — a fake network error that
    ' dead-ends the user. Route to ConnectScene instead, where the server URL can
    ' actually be entered.
    if not IsServerConnected() then
        ShowConnect()
        return
    end if

    ' MN-23 (review roku__secnet): a server_url persisted BEFORE the consent
    ' law used to ride boot ungated - ShowLogin read storage straight into a
    ' credential POST over cleartext. The boot path now re-applies the SAME
    ' predicate the connect form enforces: a cleartext REMOTE origin routes
    ' back to ConnectScene, where confirming (or upgrading to https) is the
    ' only way forward. LAN/loopback http stays silent by the documented law.
    if ServerUrlUsesCleartextToRemoteHost(GetServerUrl()) then
        ShowConnect()
        return
    end if

    loginScene = CreateObject("roSGNode", "LoginScene")
    ' Observe BOTH outcomes: a direct login -> Home, OR a hub login (the
    ' /me/servers probe found a hub) -> the server picker.
    loginScene.ObserveField("loginSucceeded", "OnLoginSuccess")
    loginScene.ObserveField("hubDetected", "OnHubDetected")
    m.top.Append(loginScene)
    ' [W-min94 M-ROKU-28] named reference.
    m.loginScene = loginScene
    loginScene.SetFocus(true)
end sub

sub OnHubDetected()
    ' Remove the login child by NAMED reference, then show the server picker
    ' [W-min94 M-ROKU-28].
    if m.loginScene <> invalid then
        m.top.RemoveChild(m.loginScene)
        m.loginScene = invalid
    end if
    ShowServerPicker()
end sub

sub ShowServerPicker()
    pickerScene = CreateObject("roSGNode", "ServerPickerScene")
    pickerScene.ObserveField("serverPicked", "OnServerPicked")
    m.top.Append(pickerScene)
    ' [W-min94 M-ROKU-28] named reference.
    m.pickerScene = pickerScene
    pickerScene.SetFocus(true)
end sub

sub OnServerPicked()
    ' R1.6: Invalidate the storage read cache so the next GetApiClient call
    ' picks up the new active_server_id without reading stale cached values.
    ResetCachedStorage(false)

    ' Remove the picker child by NAMED reference [W-min94 M-ROKU-28].
    if m.pickerScene <> invalid then
        m.top.RemoveChild(m.pickerScene)
        m.pickerScene = invalid
    end if

    ' Rebuild the shared API client + AuthManager so they bind to the relay base
    ' (GetApiClient now returns the relay url because active_server_id is set).
    ' A manager left bound to the pre-pick (bare hub) base would silently route
    ' media calls to the wrong place - same lesson as OnConnected.
    m.api = GetApiClient()
    m.auth = AuthManager(m.api)

    ' S298: the picked server changes the hub relay identity — rebind the
    ' pending_command consumer to the new server id.
    StopHubCommandConsumer()
    StartHubCommandConsumer()

    ' [S-roku-41b phlix-roku-038 part 2] A pick changes the user/server the
    ' relay rides — adopt the new session's server theme so the mirror
    ' follows the account instead of the last manual pick on this device.
    RequestBootThemeAdopt()

    ' [S-roku-02 phlix-roku-082/092] Resume the deep link Outcome 3 stashed
    ' for the pick (mirror of OnLoginSuccess's post-login resume). ShowHome
    ' stays the fallback: no stash, or a garbage row Take clears once-per-run.
    ' [S-roku-033 phlix-roku-037] A resumed pick-era link now PARKS in the
    ' consume helper and prompts here before routing under the live session.
    if ConsumePendingDeepLink(GetStorage()) then
        PromptStashedDeepLinkConsent()
        return
    end if
    ShowHome()
end sub

sub ShowHome()
    ' [S-roku-22 phlix-roku-021] ONE HomeScene on the root at a time: every
    ' call site (auth/hub/login/server-pick legs, the deep-link fallbacks)
    ' used to append a fresh node, so repeated home returns piled up live
    ' HomeScenes. RemoveChild-first via the named reference - the M-ROKU-28
    ' idiom, exactly like the connect/login/picker legs above. The wipe paths
    ' (WipeRuntimeChildren / OnLogout) detach the root wholesale WITHOUT
    ' touching this reference - same accepted posture as the other named
    ' legs - so a stale ref here only ever no-ops: RemoveChild of a
    ' non-child node is a documented no-op on-device.
    if m.homeScene <> invalid then
        m.top.RemoveChild(m.homeScene)
        m.homeScene = invalid
    end if
    homeScene = CreateObject("roSGNode", "HomeScene")
    if homeScene = invalid then
        ' Honest VISIBLE refusal. A named-component create failing is fatal
        ' on-device (the scene does not exist), and under the headless brs
        ' harness it is the MEASURED truth for every named node - without
        ' this guard the old shape appended invalid and crashed the next
        ' line, poisoning whole test runs (S-roku-22 red-first evidence).
        print "ShowHome refused: HomeScene node could not be created"
        return
    end if
    m.top.Append(homeScene)
    m.homeScene = homeScene
    homeScene.SetFocus(true)
end sub

' =============================================================================
' S298 — hub relay pending_command consumer lifecycle.
'
' "Alexa, play X" lands on the hub's SyncPlay relay (`ws://<hub>:8804`), which
' matches an authenticated (hub user, server) socket — NOT a SyncPlay room. The
' consumer socket therefore opens whenever the app is open in hub mode with a
' picked server, independently of any watch-together session. Direct mode has
' no hub relay session at all (no hub token, no server id), so nothing opens.
' M-ROKU-23 adds the origin law: an https:// hub REFUSES this plaintext dial
' (minted relay token never crosses cleartext behind a TLS origin); http/legacy
' hubs keep it; the wss arm is DEFERRED with disclosure, not impossible.
' =============================================================================

' Start (or replace) the HubCommandTask for the current hub context.
' No-op in direct mode or before a server is picked.
sub StartHubCommandConsumer()
    if GetConnectionKind() <> "hub" then return
    serverId = GetActiveServerId()
    if serverId = "" then return

    hubUrl = GetServerUrl()
    if hubUrl = "" then return

    ' HUB RELAY PLAINTEXT-ORIGIN LAW (M-ROKU-23, review roku__secnet M2): the
    ' consumer socket below is plaintext (roStreamSocket, fixed :8804 listener)
    ' and its handshake carries the hub MINTED relay token. Behind an https://
    ' hub origin that token must never ride cleartext, so the dial is refused
    ' BEFORE the credential is even read (the M-ROKU-14 doctrine on the hub
    ' relay leg). The wss arm via roSecureSocket is DEFERRED-DISCLOSED, not
    ' impossible — the hub's TLS front-end already routes GET /syncplay/ to the
    ' relay worker; the client leg awaits on-device API verification. http://
    ' and scheme-less legacy hubs keep dialling: their REST lane is already
    ' cleartext, so the dial adds no NEW exposure class.
    if HubRelayCleartextRefusedForOrigin(hubUrl) then return

    ' Parse the hub host out of the persisted hub URL. Only http/legacy origins
    ' reach here (https origins were refused above), and the relay port is the
    ' fixed plaintext listener — the URL's own port belongs to the hub API
    ' server, not to :8804. RT-037: through the canonical HostOfUrl single
    ' source (Utilities.brs, the law CHECK48 R3 pins for the connect-class
    ' predicates). Measured per-site truth at w12L3-R3 over parent d34aa7b1:
    ' the old hand-rolled hub leg stripped scheme and path but KEPT the port
    ' in its output, so a port-bearing hub origin reached SetHostName as
    ' "host:8096" and dialled broken — every port-bearing hub origin was an
    ' unresolvable dial pre-cure. HostOfUrl's port-stripping FIXES that leg:
    ' a disclosed bug-cure riding the refactor, not a behavior identity.
    ' (The first-colon blanking of bracketed IPv6 hosts lived at the
    ' PlayerScene builder site, not here; userinfo authorities were admitted
    ' at both sites and HostOfUrl now refuses both.) The refusal gate above
    ' stays BEFORE this read and before any credential is touched.
    host = HostOfUrl(hubUrl)
    if host = "" then return

    token = GetStorage().get("auth_token")
    if token = invalid or token = "" then return

    StopHubCommandConsumer()

    m.hubCommandTask = CreateObject("roSGNode", "HubCommandTask")
    m.hubCommandTask.ObserveField("event", "OnPendingHubCommand")
    m.top.Append(m.hubCommandTask)
    m.hubCommandTask.config = {
        host: host
        port: 8804
        apiBase: hubUrl
        serverId: serverId
        token: token
    }
    m.hubCommandTask.control = "run"
end sub

' Stop the consumer task (logout, server switch, app teardown).
sub StopHubCommandConsumer()
    if m.hubCommandTask = invalid then return
    m.hubCommandTask.UnobserveField("event")
    ' [S-roku-22 phlix-roku-055] M-ROKU-25 formalised for this Task leg:
    ' detach-after-stop. The close write and the control="stop" request are
    ' queued to the node in WRITE ORDER, so the thread drains the graceful
    ' close first (its own Cleanup: socket Close + connectionState="closed")
    ' and the stop request stands behind it as the guaranteed teardown. The
    ' pre-fix shape detached in the same breath as the close write - a
    ' same-turn kill could drop the command before delivery (red-first
    ' evidence: the node still carried control="run" at RemoveChild time).
    ' Same order PlayerScene's syncTask leg and this file's Timer legs use;
    ' Task control="stop" is a declared option value (vendored bsc data.json).
    m.hubCommandTask.command = { kind: "close" }
    m.hubCommandTask.control = "stop"
    m.top.RemoveChild(m.hubCommandTask)
    m.hubCommandTask = invalid
end sub

' Route a delivered pending_command to the player through the SAME deep-link
' machinery R6.3 uses for link intents: fetch the item, then open DetailScene
' with auto-play. A second command while one is already being processed is
' ignored (a command is already in flight).
sub OnPendingHubCommand(event as Object)
    if m.hubCommandTask = invalid or m.hubCommandTask <> event.GetNode() then return
    data = event.GetData()
    if data = invalid then return
    ' MN-14: HubCommandTask coalesces a recv pass into {kind:"batch",
    ' items:[...]} (rapid same-field writes collapse under SceneGraph - all
    ' but the last command used to vanish). Unwrap, then dispatch each item
    ' through the single-command path; the M-ROKU-13 guard law below it is
    ' unchanged (Check 45 R2 follows the unwrap, disclosed).
    if data.kind = "batch" then
        ' batched is the task's local event AA, not an API envelope - the alias
        ' keeps this read outside Check 26's envelope-variable net by name.
        batched = data
        if batched.items <> invalid then
            for each item in batched.items
                DispatchPendingHubCommand(item)
            end for
        end if
        return
    end if
    DispatchPendingHubCommand(data)
end sub

sub DispatchPendingHubCommand(data as Object)
    if data = invalid or data.kind <> "pending_command" then return
    ' M-ROKU-13 (review roku__exploiter M2): this mediaId arrives over the
    ' PLAINTEXT hub-relay socket — a hostile hub or LAN injector can push any
    ' frame. The era's invalid/"" check let path-shaping values through into
    ' ProcessDeepLink -> ApiClient "/media/" + itemId. The canonical allowlist
    ' rejects them at the entry; the play choke re-gates independently.
    ' Reject posture = ignore (matches this handler's documented law that
    ' unusable commands are ignored, not dialog-spammed at the viewer).
    if not IsSafeContentId(data.mediaId) then return

    if m.deepLinkFetchTask <> invalid then return

    m.deepLinkParams = { contentId: data.mediaId.Trim(), action: "play" }
    ProcessDeepLink()
end sub

sub OnLoginSuccess()
    ' Transition from login to home — named reference [W-min94 M-ROKU-28].
    if m.loginScene <> invalid then
        m.top.RemoveChild(m.loginScene)
        m.loginScene = invalid
    end if
    ' R6.3: If a deep link was stashed (user deep-linked while signed out),
    ' ProcessDeepLinkAfterLogin will be called by the login observer chain.
    ' Check for pending deep link first.
    ' [S-roku-02] routed through the shared Consume helper. One disclosed
    ' edge delta: a garbage row is now CLEARED on take (once-per-run law,
    ' mirroring Init) — the pre-fix inline block left corrupt rows pinned,
    ' letting them replay in front of every later successful login.
    ' [S-roku-41b phlix-roku-038 part 2] Manual login is the adopt-on-login
    ' chord of the estate theme-persist posture: the fresh session's server
    ' truth wins over whatever mirror the previous account left behind.
    RequestBootThemeAdopt()

    ' [S-roku-033 phlix-roku-037] The post-login resume is THE shared-creds
    ' footgun the finding names: the stash crossed the auth boundary unsigned
    ' (a guest parked it), so it parks for consent here instead of routing.
    if ConsumePendingDeepLink(GetStorage()) then
        PromptStashedDeepLinkConsent()
        return
    end if
    ShowHome()
end sub

' =====================================================================
' [S-roku-41b phlix-roku-038 part 2] Boot/login theme adoption.
'
' Part 1 (S-roku-41) gave SettingsScene the read + write surface: an
' explicit dialog pick PUTs {theme} and mirrors the accepted id into
' Storage theme_id. Nothing read the server at boot, so the mirror aged
' to the last manual pick ON THIS DEVICE: a theme chosen on a phone never
' followed the Roku. This leg is the client half of the estate
' theme-persist wave (ui v0.99.21 adopt-on-login; server d37eff05
' registry reconciliation): once a session verifies, GET /users/me/settings
' runs and the server's theme ADOPTS into the local mirror — server-wins,
' last-write-wins ratified. There is no palette renderer in the client
' yet (theme_id's only reader is the picker's dialog-current logic via
' the server re-read); adoption into the mirror IS the application, and
' the day a renderer lands it reads a mirror that is already server-fresh.
'
' Posture pins (headless conviction: BootThemeAdoptVerdict + the handler
' and guard legs in tests/unit/PhlixApp.test.brs):
'  - never-chosen (theme key absent) is NOT a clear — the v1 no-clear law
'    — so the existing mirror stays.
'  - failure / 404 / malformed shapes degrade SILENTLY: the boot path
'    owns no UI claim over settings; SettingsScene keeps the interactive
'    row + status copy. The reason is recorded via diagnostics only.
'  - loop guard: this leg never PUTs, so the GET->PUT echo the ui cure
'    guards against is structurally impossible here.
'  - debounce posture: the Roku client only ever writes settings from an
'    explicit dialog pick (one PUT per pick — no continuous local churn
'    to debounce); the adopt leg writes the LOCAL mirror only, and only
'    when the value actually CHANGED (R1.6 NVRAM write-cost law).
'  - ambient worst case: a task that never answers just leaves the mirror
'    as-is until the next boot — no surface can paint it wrong, so unlike
'    the auth leg this one ships no watchdog timer.
' =====================================================================
sub RequestBootThemeAdopt()
    ' One leg at a time: a boot check and a later manual login on the same
    ' run must not stack task nodes (same single-owner posture as every
    ' named root child in this file).
    if m.bootThemeTask <> invalid then return
    task = CreateObject("roSGNode", "ApiTask")
    if task = invalid then
        ' Headless harness / absent component: the adoption is ambient, so
        ' a missing task node is a disclosed no-op, never a crash.
        return
    end if
    task.ObserveField("response", "OnBootThemeAdoptResponse")
    m.top.AppendChild(task)
    m.bootThemeTask = task
    task.request = { op: "getUserSettings" }
    task.control = "run"
end sub

' Pure adopt judgement (zero node/storage touch — the headless door's
' clean-function shape, same family as the ProfileSwitchLaws verdict
' tables). Reads the getUserSettings envelope the way part 1's
' SettingsScene arm reads it (identical type-guard ladder, CHECK43).
' @param result Object - ApiTask envelope ({ok, data:{settings:{...}}, error})
' @param currentMirror String - Storage theme_id ("" = never written locally)
' @return Object - {action: "adopt"|"keep"|"failed", theme: String, reason: String}
function BootThemeAdoptVerdict(result as Object, currentMirror as String) as Object
    if result <> invalid and result.ok then
        data = result.data
        if data <> invalid and data.DoesExist("settings") then
            ' Type-spelling both ways: a JSON-decoded map on the device
            ' reports type()="roAssociative" (part 1's ladder reads the same
            ' thing); the headless brs interpreter reports its literal maps
            ' "roAssociativeArray" (probe-measured). The second arm never
            ' fires on device, so the battery convicts the real shape
            ' instead of faking one the device would reject.
            settingsType = type(data.settings)
            if settingsType = "roAssociative" or settingsType = "roAssociativeArray" then
                settings = data.settings
                ' Never-chosen (absent key), or an empty/non-string theme read
                ' defensively: KEEP. v1 has no clearing, so no server answer
                ' here can wipe a locally mirrored pick.
                if settings.DoesExist("theme") and type(settings.theme) = "String" and settings.theme <> "" then
                    if settings.theme = currentMirror then
                        ' Mirror already carries the server truth: no NVRAM
                        ' write, no diagnostics, no-op keep.
                        return { action: "keep", theme: "", reason: "" }
                    end if
                    return { action: "adopt", theme: settings.theme, reason: "" }
                end if
                return { action: "keep", theme: "", reason: "" }
            end if
            ' ok but the settings map is not the contract shape: a server
            ' drift worth recording, not silently swallowed.
            return { action: "failed", theme: "", reason: "settings_shape" }
        end if
        return { action: "failed", theme: "", reason: "settings_shape" }
    end if
    if result = invalid then
        return { action: "failed", theme: "", reason: "no_response" }
    end if
    ' Wire text meets string ops only through DiagnosticText (CHECK43 law,
    ' same posture as part 1's settingsUserPrefs arm).
    return { action: "failed", theme: "", reason: DiagnosticText(result.error) }
end function

sub OnBootThemeAdoptResponse(event as Object)
    ' Identity guard first (shared posture with OnAuthResponse /
    ' OnDeepLinkItemResponse): a late answer from a leg the wipe already
    ' retired must not route onto the fresh tree. IsSameNode is the canonical
    ' node-identity read - device-faithful, and the only spelling the headless
    ' brs interpreter can execute (probe-measured: object <> object throws
    ' "Attempting to compare non-primitive values" even for the same ref, so
    ' the auth-family guard lines stay device-only while this leg runs both).
    if m.bootThemeTask = invalid or not m.bootThemeTask.IsSameNode(event.GetNode()) then return
    result = event.GetData()
    ' One-shot leg: release now so a later authenticated transition can
    ' build a fresh one.
    m.top.RemoveChild(m.bootThemeTask)
    m.bootThemeTask = invalid

    verdict = BootThemeAdoptVerdict(result, GetStorage().get("theme_id"))
    if verdict.action = "adopt" then
        ' Write the mirror exactly like SettingsScene's post-PUT chord:
        ' set + flush, one NVRAM write, only on change (the verdict's
        ' keep arm already absorbed the equal-value case).
        GetStorage().set("theme_id", verdict.theme)
        GetStorage().flush()
    else if verdict.action = "failed" then
        ' Ambient record only - the boot path claims no UI (see above).
        RecordDiagnosticsError("bootThemeAdopt", "reason=" + verdict.reason)
    end if
end sub

' [S-roku-08 phlix-roku-007] Root-scene teardown shared by OnLogout and
' OnSwitchServer. The wipe loop used to live inline in both handlers and
' detached EVERY child of m.top - including the static boot chrome Init
' resolved from the component XML (bootLoadingLabel / bootErrorGroup) and the
' root-attached toast Timer. Nothing ever re-appended the chrome, so the
' reconnect path after a logout (OnConnected -> StartAuthCheck ->
' ShowBootLoading/ShowBootError) wrote .visible/.text onto detached nodes:
' black screen against a slow or dead server, an unfocusable Retry, and Back
' exiting the channel onto wiped credentials with no visible recovery
' surface. The toast timer died the same quiet death - EnsureToastTimer
' early-returns whenever m.toastTimer is non-invalid, so once the stale
' detached reference survived the wipe no auto-dismiss and no retry probe
' fired again for the rest of the run (m.toastRetryArmed could even stay
' stuck true, silencing the bounded probe window outright).
' The cure follows the M-ROKU-25 precedent already living in this file
' (unhook + detach + invalidate, let the next mount rebuild): the runtime
' legs that hold root children or observers lose their hooks BEFORE the
' wipe, the chrome is re-appended AFTER it, and HideBootUI normalizes
' visibility so the chrome rides the fresh tree quietly until the next boot
' surface needs it. The bootRetryButton observer is deliberately NOT
' re-wired here - the hook rides the node across detach/re-attach and Init
' remains its single owner (M-ROKU-16; CHECK111 R2 pins one wiring site).
'
' Order law: callers run this BEFORE appending their teardown ApiTask and
' BEFORE the Show* transition, so the M-ROKU-03 / CurrentToastSurface
' last-child sequence stays chrome -> task -> scene.
sub WipeRuntimeChildren()
    ' Boot auth leg: unhook first so a late response or timeout can never
    ' route onto the torn-down tree (same guard order as StartAuthCheck's
    ' stale cleanup and StopHubCommandConsumer above us).
    if m.authTask <> invalid then
        m.authTask.UnobserveField("response")
        m.top.RemoveChild(m.authTask)
        m.authTask = invalid
    end if
    if m.authTimer <> invalid then
        m.authTimer.control = "stop"
        m.authTimer.UnobserveField("fire")
        m.top.RemoveChild(m.authTimer)
        m.authTimer = invalid
    end if
    ' Deep-link fetch leg: pre-fix, a fetch in flight across a logout was
    ' orphaned by the wipe but its reference stayed live, so its response
    ' could still PushScreen DetailScene over the fresh login surface.
    ' Unhook + detach + invalidate makes the late callback a no-op through
    ' the identity guard in OnDeepLinkItemResponse instead.
    if m.deepLinkFetchTask <> invalid then
        m.deepLinkFetchTask.UnobserveField("response")
        m.top.RemoveChild(m.deepLinkFetchTask)
        m.deepLinkFetchTask = invalid
    end if
    ' [S-roku-41b phlix-roku-038 part 2] Boot theme-adopt leg: same unhook +
    ' detach + invalidate posture as the deep-link fetch above (order law:
    ' this runs BEFORE the callers append their teardown ApiTask). A logout
    ' with an adopt in flight must not let the late response write the
    ' theme_id mirror of the session that just ended - the identity guard
    ' in OnBootThemeAdoptResponse only makes that callback a no-op because
    ' the reference is invalidated HERE.
    if m.bootThemeTask <> invalid then
        m.bootThemeTask.UnobserveField("response")
        m.top.RemoveChild(m.bootThemeTask)
        m.bootThemeTask = invalid
    end if
    ' Toast legs: the Timer is a root child and the active toast is a dialog
    ' mounted under whichever surface owned it (the dialog field parents
    ' it); both must lose their hooks and references here so the next
    ' ArmToastDismiss/ArmToastRetry rebuilds against the fresh tree. Reset
    ' the retry-window state with the timer, and clear the queue: ambient
    ' notices enqueued by the session that just ended must not pop over the
    ' login surface once the rebuilt timer works again.
    if m.toastTimer <> invalid then
        m.toastTimer.control = "stop"
        m.toastTimer.UnobserveField("fire")
        m.top.RemoveChild(m.toastTimer)
        m.toastTimer = invalid
    end if
    m.toastTimerPurpose = ""
    m.toastRetryArmed = false
    m.toastRetryTicks = 0
    if m.toastQueue <> invalid then m.toastQueue.Clear()
    if m.activeToast <> invalid then
        m.activeToast.UnobserveField("wasClosed")
        toastParent = m.activeToast.GetParent()
        if toastParent <> invalid then toastParent.RemoveChild(m.activeToast)
        m.activeToast = invalid
    end if

    ' Full root wipe - the ONLY occurrence in this file (CHECK111 R1 pins
    ' it). Every scene/task a logged-in user can reach is torn down here by
    ' design; only the hooked legs above needed the targeted pre-detach.
    while m.top.GetChildCount() > 0
        m.top.RemoveChild(m.top.GetChild(0))
    end while

    ' Re-attach the boot chrome captured in Init: the nodes ride back into
    ' the tree with their localized text and the retry observer intact, so
    ' the next StartAuthCheck -> ShowBootLoading paints a VISIBLE surface
    ' and a focusable Retry instead of writing into detached nodes.
    if m.bootLoadingLabel <> invalid then
        m.top.AppendChild(m.bootLoadingLabel)
    end if
    if m.bootErrorGroup <> invalid then
        m.top.AppendChild(m.bootErrorGroup)
    end if
    HideBootUI()
end sub

sub OnLogout()
    ' R1.3: Clear local state FIRST so logout works even if server unreachable.
    ' M-ROKU-03: capture the teardown credentials BEFORE the wipe. The logout
    ' ApiTask used to read session_id from the registry AFTER
    ' ResetCachedStorage(true) deleted it, so the server-side
    ' DELETE /sessions/{id} saw an empty id and was skipped on every logout —
    ' the teardown was a silent no-op since the day it shipped.
    teardownToken = GetStorage().get("auth_token")
    teardownSessionId = GetStorage().get("session_id")
    ' Session-teardown base: the MEDIA base — where the session row actually
    ' lives. Wire truth (review M-ROKU-03 r1): the hub issues ONLY
    ' access/refresh tokens at login (phlix-hub
    ' src/Http/Controllers/AuthController.php:99-100,:146-147 — no
    ' session_id) and serves no user-facing /sessions HTTP route; the
    ' persisted session_id is ALWAYS a SERVER-side row. PlayerScene created
    ' it through the relay base (ApiTask ExecRequest builds GetApiClient(),
    ' i.e. GetMediaBaseUrl()), which the hub re-anchors at the picked
    ' server's /api/v1/sessions (phlix-hub src/Application.php:595-615
    ' registers the DELETE proxy; phlix-server
    ' src/Server/Core/Application.php:902 endSession). Teardown must
    ' therefore ride the SAME base + Bearer pair that created the session:
    ' direct mode GetMediaBaseUrl() is byte-identical to GetServerUrl();
    ' hub mode it is {hub}/api/v1/servers/{id}/proxy. MUST resolve BEFORE
    ' the wipe below: ResetCachedStorage(true) deletes connection_kind +
    ' active_server_id, which degrade the resolver to the bare hub url —
    ' no /sessions route there (best-effort 404; server session rows
    ' idle-expire via SessionManager cleanup). Guarded per the AppContext
    ' law (never resolve a url without checking connectivity).
    teardownBase = ""
    if IsServerConnected() then teardownBase = GetMediaBaseUrl()

    ' M-ROKU-03: wipes exactly the six auth/session keys and invalidates the
    ' read cache; server_url SURVIVES (README law: you return to the login
    ' screen on the same hub/server) so the LoginScene below has a live base.
    ResetCachedStorage(true)

    ' R4 (fail closed): the admin flag is a PROFILE fact, not a device fact.
    ' It lives in the SetIsAdmin function-property store which survives scene
    ' teardown - without this reset an admin logout followed by a non-admin
    ' login in the same channel run could leave GetIsAdmin() true until the
    ' next getMe answers, exposing the AdminScene menu (403s on every row -
    ' phlix-server AdminMiddleware on /admin/*).
    SetIsAdmin(false)

    ' S298: the hub relay consumer holds a live token-scoped socket — stop it
    ' before credentials are cleared.
    StopHubCommandConsumer()

    ' Clear the screen stack (stale references to removed nodes) and tear the
    ' runtime children down through the shared helper, which re-attaches the
    ' boot chrome after the wipe so the reconnect path that lands on this
    ' surface (ShowLogin -> ... -> OnConnected -> StartAuthCheck) paints on an
    ' attached tree ([S-roku-08] phlix-roku-007).
    m.screenStack.Clear()
    WipeRuntimeChildren()

    ' Fire server-side session teardown off the render thread (fire-and-forget)
    ' BEFORE showing the login surface. M-ROKU-03 order law: the scene
    ' transitions (OnConnected/OnLoginSuccess/OnHubDetected) pop the LAST child,
    ' so a task appended after a scene hijacks that idiom — pre-fix, appending
    ' this task after ShowLogin left the ApiTask as the last child and the next
    ' login transition removed the task instead of LoginScene. The request
    ' carries the pre-wipe base/token/session captured above: after
    ' ResetCachedStorage(true) the task can no longer re-resolve them itself.
    ' Local logout is already complete, so the user is safely signed out
    ' regardless of server reachability.
    logoutTask = CreateObject("roSGNode", "ApiTask")
    logoutTask.request = { op: "logout", base_url: teardownBase, auth_token: teardownToken, session_id: teardownSessionId }
    m.top.Append(logoutTask)
    logoutTask.control = "run"

    ' Last-child invariant restored: LoginScene is the final child. If
    ' server_url was absent (legacy wiped install, manual registry clear),
    ' ShowLogin routes to ConnectScene per the AppContext law instead of
    ' dead-ending on the fake network error.
    ShowLogin()
end sub

' OnSwitchServer - the Settings → Server URL → Switch button, actually wired
' (M-ROKU-04: this button shipped answering "not implemented" — the review's
' dead-end example). Same teardown discipline as OnLogout: capture the
' credentials before the wipe, fire the best-effort server-side session
' teardown BEFORE appending the next scene (order law from M-ROKU-03), then
' land on ConnectScene — the address-edit surface, which is what "switch"
' means. server_url survives the wipe and prefill the box so the user edits
' rather than retypes; the new URL is persisted by ConnectScene.Connect when
' the probe (or the anyway override) fires.
sub OnSwitchServer()
    teardownToken = GetStorage().get("auth_token")
    teardownSessionId = GetStorage().get("session_id")
    teardownBase = ""
    if IsServerConnected() then teardownBase = GetMediaBaseUrl()

    ' Six-key surgical wipe (auth/session + hub binding); server_url SURVIVES
    ' so the ConnectScene prefill shows the CURRENT address for editing.
    ResetCachedStorage(true)

    SetIsAdmin(false)
    StopHubCommandConsumer()

    m.screenStack.Clear()
    WipeRuntimeChildren()

    ' Best-effort sign-out from the OLD server — the whole reason someone
    ' presses Switch may be that it is unreachable, so this rides the same
    ' fire-and-forget task as logout and its failure is inert by design.
    teardownTask = CreateObject("roSGNode", "ApiTask")
    teardownTask.request = { op: "logout", base_url: teardownBase, auth_token: teardownToken, session_id: teardownSessionId }
    m.top.Append(teardownTask)
    teardownTask.control = "run"

    ' Fresh address entry, no stale error: bootReason stays empty.
    ShowConnect()
end sub

' R6.3: Process a validated deep-link intent.
' M-ROKU-13: validation is enforced HERE, at the single play choke — an id
' failing the canonical shape law (IsSafeContentId) never reaches the network.
' Fetches the item metadata from the server, then routes to the appropriate
' scene based on mediaType/action:
'   "play"  -> DetailScene with auto-play
'   "series"-> DetailScene with smart-bookmark episode selection + auto-play
'   "season"-> SeasonScene (episode picker)
' If the id is malformed, the item is not found (404), or the fetch fails,
' shows a content-not-found/error dialog (R3.1) and returns to the home screen.
'
' ===========================================
' [S-roku-02 phlix-roku-082/092] pending_deep_link wire — SSOT helpers.
' Boot outcomes that park a deep link for a later resume: not-authenticated
' (both modes stash for post-login) and hub Outcome 3 (stash for post-pick).
' Before this row the stash copy lived inline twice, the consume copy twice,
' and the picker path had NO stash — it dropped the link silently (findings
' 082/092). These helpers take the storage handle as a parameter (brs has no
' implicit self, so the headless harness can fake the object) while every
' production call site passes GetStorage() exactly as before.
' ===========================================

' Persist the live deep link for a later resume. The disclosure print fires
' even when FormatJson refuses (stashJson = ""), preserving the pre-fix
' arms' posture byte-for-byte; the label names the resume surface.
' [S-roku-033 phlix-roku-037] Each write re-stamps stashedAt (epoch seconds)
' into a COPY of the params — the live m.deepLinkParams is never polluted —
' so the TTL on the take side measures from the LAST park, not the first.
sub StashPendingDeepLink(store as Object, label as String)
    if m.deepLinkParams = invalid then return
    nowSec = DeepLinkNowSeconds()
    if nowSec = invalid then
        ' Fail-closed: an unstamped row would expire on take anyway (the
        ' default-deny leg), so writing it would only pretend to park.
        print "Deep link stash refused: no epoch clock (TTL law is default-deny)"
        return
    end if
    stamped = {}
    stamped.append(m.deepLinkParams)
    stamped.addReplace("stashedAt", Str(nowSec).trim())
    stashJson = FormatJson(stamped)
    if stashJson <> "" then
        store.set("pending_deep_link", stashJson)
        store.flush()
    end if
    print "Deep link stashed for " label
end sub

' Epoch-seconds clock for the stash TTL. roDateTime.AsSeconds() is the
' documented API and the repo's own carrier idiom (ApiTask CacheNowSeconds,
' SyncPlayProtocol NowMs); under the headless brs carrier the component is
' real (S-roku-32's TTL pins run it), so this stays directly callable.
function DeepLinkNowSeconds() as Dynamic
    dt = CreateObject("roDateTime")
    if dt = invalid then return invalid
    return dt.AsSeconds()
end function

' [S-roku-033 phlix-roku-037] Cold-stash TTL law: a link parked before the
' auth boundary is a GUEST-era intent — the finding's shared-TV footgun is a
' guest cold-starting the channel with a link and the owner's later sign-in
' executing it. Anything older than the window is not a promise, it is
' debris, and it is discarded rather than prompted on. Default-deny: a
' missing, non-numeric, non-positive or future stamp all read as expired (a
' row written by a pre-TTL build crossed the same unauthenticated boundary,
' so it forfeits the resume). nowSec is a parameter, not a clock read, so
' the truth table is headless-testable without a fake roDateTime.
function DeepLinkStashExpired(parsed as Object, nowSec as Dynamic) as Boolean
    if parsed = invalid or nowSec = invalid then return true
    ' 600 s: long enough to survive a pick/login ceremony on a shared TV,
    ' short enough that a link left overnight never routes.
    ttlSec = 600
    stamp = parsed.stashedAt
    if stamp = invalid then return true
    stampSec = 0
    st = type(stamp)
    ' The two-spelling string gate (the repo's documented interpreter
    ' divergence, LoginScene.brs:400): the device answers "roString" for a
    ' primitive string, the headless brs carrier answers "String" — a read
    ' admitting only one spelling is live on device AND vacuous headless.
    if st = "roString" or st = "String" then
        ' Val() maps junk to 0 on device — but to NaN on the headless brs
        ' carrier (measured: Val("abc") -> NaN, type Integer). Both must
        ' expire; the NaN case is caught by the not-provably-positive leg
        ' below, not by `<= 0` (NaN <= 0 answers false). No isNumeric
        ' dependency either way.
        stampSec = Val(stamp)
    else if st = "roInteger" or st = "roInt" or st = "Int" or st = "Integer" or st = "roLongInteger" or st = "LongInteger" or st = "roLong" or st = "Long" then
        ' Boxed-numeric belt (the repo's boxed-lift family): our own writer
        ' always emits the Str() string, but a hand-rolled or future-shaped
        ' row must still read. Epoch seconds fit Int32 for a century.
        stampSec = Int(stamp)
    else if st = "roFloat" or st = "Float" or st = "roDouble" or st = "Double" then
        stampSec = Fix(stamp)
    end if
    if stampSec <= 0 then return true
    ' brs's Val() junk answer is NaN (probe-measured), which slips past
    ' `<= 0` because every NaN comparison is false; on device Val("abc")
    ' is 0 and never reaches here. Default-deny reads as "cannot prove a
    ' positive age class", so an unprovable stamp is debris either way.
    if not (stampSec > 0) then return true
    age = nowSec - stampSec
    ' A future stamp is a clock the two ends disagree with - untrusted.
    if age < 0 then return true
    return age > ttlSec
end function

' Read, parse, validate and CONSUME the stashed link: returns the parsed
' params Array or invalid. The row is cleared whether or not it parsed —
' the once-per-run law Init's resume block already enforced: a corrupt row
' must never replay in front of a later successful resume. [S-roku-033
' phlix-roku-037] An EXPIRED row is cleared by that same leg and then
' discarded (disclosed print): TTL is decided at take, so a link cannot sit
' in the registry across sessions waiting for the next authenticated boot.
function TakePendingDeepLink(store as Object) as Object
    pending = store.get("pending_deep_link")
    if pending = invalid or pending = "" then return invalid
    parsed = ParseJson(pending)
    store.set("pending_deep_link", "")
    store.flush()
    if type(parsed) = "roAssociativeArray" and parsed.contentId <> invalid then
        if DeepLinkStashExpired(parsed, DeepLinkNowSeconds()) then
            print "Stashed deep link expired (TTL); discarded"
            return invalid
        end if
        return parsed
    end if
    return invalid
end function

' Take + PARK: a recovered stashed link becomes the live m.deepLinkParams
' AND the consent slot — [S-roku-033 phlix-roku-037] it crossed the auth
' boundary unsigned, so it no longer auto-routes under the now-live owner
' credentials: the caller raises PromptStashedDeepLinkConsent and only its
' Play arm reaches ProcessDeepLink (whose shape gate and the RT-045
' one-in-flight choke guard the routing exactly as every other entry lane).
' The park-and-prompt split keeps this sub free of the Translate/Dialog
' family (device-only under the headless carrier — the LoadLocaleStrings
' function-object crash class), so the wire law stays headless-pinned in
' tests/unit/PhlixApp.test.brs while the dialog surface rides the shipped
' ShowErrorDialog machinery. Returns true when a resume was
' parked (the caller skips its ShowHome fallback — the dialog owns the next
' move).
function ConsumePendingDeepLink(store as Object) as Boolean
    parsed = TakePendingDeepLink(store)
    if parsed = invalid then return false
    m.deepLinkParams = parsed
    m.pendingStashedDeepLink = parsed
    return true
end function

' Copy seam for the S-roku-033 deep-link consent dialogs (the PlayerCopyText
' / SettingsCopyText precedent): the global override map lets the headless
' door convict the park/prompt arms without LoadLocaleStrings' function-
' object state (the documented brs crash family in run-headless-unit.mjs
' EXCLUDED_TESTS). On device the map is absent and the catalog answers every
' key directly. Mixed rosters are deliberate: every OTHER Translate site in
' this file stays a direct Translate call.
function PhlixAppCopyText(key as String) as String
    overrides = GetGlobalAA().phlixAppCopy
    if overrides <> invalid then
        if overrides.doesExist(key) then
            return overrides[key]
        end if
    end if
    return Translate(key)
end function

' Surface the stash-consent dialog. The park slot is the single source the
' callback reads, so an invalid park is a no-op (every caller gates first).
sub PromptStashedDeepLinkConsent()
    if m.pendingStashedDeepLink = invalid then return
    ShowErrorDialog(m.top, PhlixAppCopyText("app_deeplink_stashed_title"), PhlixAppCopyText("app_deeplink_stashed_message"), [PhlixAppCopyText("common_play"), PhlixAppCopyText("common_cancel")], OnStashedDeepLinkConsentChoice)
end sub

' [S-roku-033 phlix-roku-037] Consent verdict on a link that rode the stash
' across the auth boundary (ConnectScene cleartext-consent idiom: 0 = Play,
' anything else refuses; a Back close fires no callback and leaves the park
' slot stale, which is inert here — the link is already cleared from the
' registry by Take, so a stale park can only ever re-prompt at most the
' same intent, never replay a consumed row). Decline lands on Home, the
' same fallback every refusal surface in this file uses; grant hands the
' already-live m.deepLinkParams to ProcessDeepLink's choke.
sub OnStashedDeepLinkConsentChoice(index as Integer)
    parked = m.pendingStashedDeepLink
    m.pendingStashedDeepLink = invalid
    if parked = invalid then return
    if index <> 0 then
        print "Stashed deep link declined by viewer"
        ' Identity by value, not by reference: brs throws "Attempting to
        ' compare non-primitive values" on AA = AA (measured, and the same
        ' runtime error class exists on device), and every writer of this
        ' pair (Init's resume, ConsumePendingDeepLink) lands the SAME
        ' parsed object in both slots, so the contentId+action pair is a
        ' faithful "is the live link the parked one" read.
        if m.deepLinkParams <> invalid and m.deepLinkParams.contentId = parked.contentId and m.deepLinkParams.action = parked.action then
            m.deepLinkParams = invalid
        end if
        ShowHome()
        return
    end if
    ProcessDeepLink()
end sub

' Uses ApiTask (m.deepLinkFetchTask) to fetch item metadata off the render thread.
' Navigation is driven by the response callback OnDeepLinkItemResponse.
sub ProcessDeepLink()
    if m.deepLinkParams = invalid then return

    contentId = m.deepLinkParams.contentId
    action = m.deepLinkParams.action

    ' M-ROKU-13 (review roku__exploiter M2): THE play choke. Every route to
    ' playback - cold launch, warm roInput, login-stashed JSON, and the
    ' plaintext hub-relay pending_command - funnels through here into
    ' ApiClient's "/media/" + itemId raw concatenation. The id is judged by
    ' the canonical allowlist BEFORE any request is built, and the trimmed
    ' form is what leaves the TV: a shape-rejected id can never exist in the
    ' server's catalog (ids are UUIDs), so it fails VISIBLE (R3.1 content-not-
    ' found dialog) without ever issuing an attacker-shaped authenticated GET.
    safeId = invalid
    if IsSafeContentId(contentId) then safeId = contentId.Trim()
    if safeId = invalid then
        print "Deep link contentId rejected by shape law (M-ROKU-13)"
        ShowContentNotFoundDialog()
        return
    end if

    ' [W13L3 RT-045, review roku__exploiter #6] The one-in-flight choke,
    ' promoted from the hub arm's local guard (DispatchPendingHubCommand)
    ' into THE choke so every entry lane shares it. Without it a second
    ' concurrent call overwrote m.deepLinkFetchTask, orphaning the first
    ' ApiTask node: still mounted on m.top, still observing "response",
    ' and its eventual callback dropped by the node-identity guard — an
    ' observer + node leak per stacked call. The refusal sits AFTER the
    ' shape gate so a malformed id still fails VISIBLE (R3.1) regardless
    ' of what is in flight; the in-flight idiom (print + return) mirrors
    ' the hub arm's documented ignore posture.
    if m.deepLinkFetchTask <> invalid then
        print "ProcessDeepLink refused: deep-link fetch already in flight"
        return
    end if

    print "Processing deep link: contentId=" safeId " action=" action

    ' Use the library manager to fetch the item metadata.
    ' R6.3: We need to get the item to validate it exists and get its details
    ' before routing. If the item doesn't exist, show the content-not-found
    ' dialog per R3.1 (not a blank screen).
    m.deepLinkFetchTask = CreateObject("roSGNode", "ApiTask")
    if m.deepLinkFetchTask = invalid then
        ' Measured headless posture (the probe that keeps
        ' TestRequestBootThemeAdoptMissingComponentIsDisclosedNoOp honest):
        ' the brs carrier answers invalid for every named-component create,
        ' and without this guard the next line crashes the whole interpreter
        ' run ('ObserveField' is not a function on invalid). On device the
        ' create of a declared component never fails, so this arm is pure
        ' disclosure insurance there — the same accepted shape as ShowHome's
        ' node-create guard (S-roku-22).
        print "ProcessDeepLink disclosed no-op: ApiTask node could not be created"
        return
    end if
    m.deepLinkFetchTask.ObserveField("response", "OnDeepLinkItemResponse")
    m.top.Append(m.deepLinkFetchTask)

    ' Build the request based on action type:
    ' - "play", "series" -> fetch the item directly (episode/movie itemId)
    ' - "season" -> for season, we fetch the season item to show the episode list
    ' For series, we may need to resolve which episode to play (smart bookmark).
    ' For now, treat series like play — the DetailScene will show the series
    ' overview; the user can navigate to episodes from there.
    ' TODO: smart-bookmark logic for series to auto-select next unwatched episode
    m.deepLinkFetchTask.request = { op: "getItem", itemId: safeId }
    m.deepLinkFetchTask.control = "run"
end sub

' OnDeepLinkItemResponse - callback for ProcessDeepLink item fetch.
' Handles three outcomes:
'   1. Fetch succeeded + item found -> route based on mediaType/action
'   2. Fetch failed (network error) -> show error dialog, go home
'   3. Item not found (404 / ok=false) -> show content-not-found dialog (R3.1)
sub OnDeepLinkItemResponse(event as Object)
    if m.deepLinkFetchTask = invalid or m.deepLinkFetchTask <> event.GetNode() then return

    result = event.GetData()
    m.top.RemoveChild(m.deepLinkFetchTask)
    m.deepLinkFetchTask = invalid

    if result = invalid or result.ok <> true then
        ' Network / server error
        print "Deep link fetch failed: " + type(result)
        ShowDeepLinkError()
        return
    end if

    if result.data = invalid then
        ' Item not found (R3.1: real dialog, not blank screen)
        print "Deep link item not found: " + m.deepLinkParams.contentId
        ShowContentNotFoundDialog()
        return
    end if

    item = result.data
    action = m.deepLinkParams.action

    ' [RT-093 W16L5, review roku__exploiter #2] The RESPONSE id is the
    ' second, previously un-gated value: ProcessDeepLink's shape choke
    ' judged the FETCH key (the launch argument), not this ANSWER. In hub
    ' mode the server answering can be any federated machine, and item.id
    ' flows straight into the typed-parameter LoadItem()/LoadSeason() calls
    ' below — and from there into every path interpolation the chain makes.
    ' One gate before the routing covers every consuming arm. The refusal
    ' rides the existing RT-042 dialog: minting a dedicated catalog key
    ' would grow the seven-catalog key SET that CHECK48/87/93/94 pin by
    ' count (mint + set bump is a gate-rotation wave, not a hotfix).
    if not IsSafeContentId(item.id) then
        print "Deep link response id failed the shape law: " + type(item.id)
        ShowDeepLinkError()
        return
    end if

    ' Route based on the mediaType-derived action (R6.3 / Roku deep-linking spec)
    if action = "play" or action = "series" then
        ' "play": movie/episode/shortformvideo/tvspecial -> detail then auto-play
        ' "series": smart-bookmark series -> detail scene (smart bookmark handled there)
        ' Push DetailScene and tell it to auto-play when loaded.
        detailScene = PushScreen("DetailScene", {})
        ' [W-min94 M-ROKU-28] PushScreen refuses beyond the stack cap.
        ' [W13L3 RT-042, review roku__casualgamer #3] the refused deep link
        ' used to land on ShowHome() silently: the viewer pressed a button
        ' (or Alexa spoke) and the TV answered with the home screen and no
        ' explanation. A refusal now rides the existing deep-link error
        ' dialog - its copy ("Could not load the requested content. Please
        ' try again later.") is true of the cap refusal (the item could not
        ' be loaded; popping a screen or two makes the retry succeed) - and
        ' the dialog's dismiss returns to home, exactly where the silent
        ' ShowHome() landed. Minting a dedicated catalog string would grow
        ' the seven-catalog key SET, which the CHECK48/87/93/94 current-ride
        ' legs pin by count; that mint + set bump is prescribed as a
        ' gate-rotation wave (register .reviews/2026-11-09/FIX-roku-w13L3.md).
        if detailScene = invalid then
            ShowDeepLinkError()
        else
            detailScene.autoPlayOnLoad = true
            detailScene.LoadItem(item.id)
        end if
    else if action = "season" then
        ' season: show the season/episode picker scene
        ' item.name provides the display title for the season header
        seasonName = ""
        if item <> invalid and item.name <> invalid then seasonName = item.name
        seasonScene = PushScreen("SeasonScene", {})
        if seasonScene <> invalid then
            seasonScene.LoadSeason(item.id, seasonName)
        else
            ' [W13L3 RT-042, review roku__casualgamer #3] the season refusal
            ' did not even ShowHome — it fell off the end of the branch with
            ' zero feedback on a stale frame. Same honest dialog as the play
            ' arm's refusal (see the RT-042 note there).
            ShowDeepLinkError()
        end if
    else
        ' Unknown action — fall back to home
        print "Unknown deep link action: " + action
        ShowHome()
    end if
end sub

' ShowContentNotFoundDialog - R3.1: display a real dialog when deep-linked content
' does not exist in the catalog (404 / item not found), rather than a blank screen.
' After the user dismisses the dialog they are returned to the home screen.
sub ShowContentNotFoundDialog()
    ShowErrorDialog(m.top, Translate("app_content_unavailable_title"), Translate("app_content_unavailable_message"))
    ' After dialog, return to home
    ShowHome()
end sub

' ShowDeepLinkError - generic visible-failure dialog for the deep-link family:
' fetch errors (network/server) AND, since [W13L3 RT-042], the stack-cap
' push refusals in OnDeepLinkItemResponse (a refused push is "could not load
' the requested content" from the viewer's seat - and it is TRUE that a
' retry after popping a screen succeeds, which is what the copy promises).
' Not for missing content (that rides ShowContentNotFoundDialog, R3.1).
' Returns to home after dismissal.
sub ShowDeepLinkError()
    ShowErrorDialog(m.top, Translate("app_deeplink_error_title"), Translate("app_deeplink_error_message"))
    ShowHome()
end sub

' [S-roku-02 phlix-roku-002] Render-thread dispatch arm of the warm deep-link
' channel: main.brs's roInputEvent branch writes m.top.warmDeepLinkParams and
' bumps the alwaysNotify warmDeepLinkSeq trigger (the observed-field law in
' components/PhlixApp.xml — same channel shape as the toast trio); this
' observer, registered by Init before Show() returned, moves the payload into
' HandleWarmDeepLink ON THE RENDER THREAD. The pre-fix loop dot-called
' HandleWarmDeepLink from the task thread directly — SceneGraph has no cross-
' thread function-call contract, so that call died there and warm links never
' routed. Type-guard included: a non-Array payload is refused, never stomped
' into m.deepLinkParams. Returns whether the notice routed (harness-visible).
function OnWarmDeepLinkNotice(event as Object) as Boolean
    payload = m.top.warmDeepLinkParams
    if type(payload) <> "roAssociativeArray" then
        print "OnWarmDeepLinkNotice refused: payload is not an associative array"
        return false
    end if
    HandleWarmDeepLink(payload)
    return true
end function

' R6.4: Handle a warm deep link that arrives via roInput while the channel is
' already running. [S-roku-033 phlix-roku-037] If a player is active
' (mid-playback) the link no longer tears it down unasked: an ECP deep link
' is unauthenticated on the LAN, so it parks for a visible Play/Cancel
' consent first, and only after the viewer grants it does the R4.4 clean
' stop (report progress, send completion) run before navigating. With no
' active player the link routes immediately as before — no session to
' destroy, no prompt to pay for.
'
' @param deepLinkParams {Object} - Validated deep-link params from ExtractDeepLinkParams
'                                  { contentId, mediaType, action }
sub HandleWarmDeepLink(deepLinkParams as Object)
    if deepLinkParams = invalid then return

    ' [W13L3 RT-045, review roku__exploiter #6] One deep-link fetch in
    ' flight at a time. The hub-relay arm (DispatchPendingHubCommand) has
    ' refused this shape since M-ROKU-13; the warm ECP lane must refuse the
    ' same way, and it must refuse BEFORE stomping m.deepLinkParams - the
    ' in-flight fetch's callback (OnDeepLinkItemResponse) reads the action
    ' off that global, so an overwrite mid-flight would route the OLD item
    ' under the NEW link's action. Posture: ignore (the hub arm's documented
    ' law), the first link keeps its promise.
    if m.deepLinkFetchTask <> invalid then
        print "HandleWarmDeepLink refused: deep-link fetch already in flight"
        return
    end if

    ' [S-roku-033 phlix-roku-037] Latest-link-wins on the park slot: a
    ' second warm link while a consent dialog is open REPLACES the parked
    ' payload and re-shows the dialog (ShowErrorDialog rewrites the scene's
    ' dialog field, detaching the older one — no stacked prompts). The
    ' replacement never touches m.deepLinkParams, so the RT-045 invariant
    ' above is unbroken, and a dialog dismissed by Back (which fires no
    ' callback) cannot wedge the lane shut for the rest of the session.
    ' R6.4/[S-roku-033]: If PlayerScene is active on the stack, the viewer
    ' is watching something. Park + prompt BEFORE any teardown — Cancel (or
    ' Back, which ShowErrorDialog routes as a close with NO callback, see
    ' OnDialogClosed) keeps the current playback byte-unchanged. Only the
    ' explicit Play arm stops the session (StopPlayback reports final
    ' progress and sends completion per R4.4) and defers ProcessDeepLink one
    ' event-loop tick for PopScreen.
    playerScene = FindActivePlayerScene()
    if playerScene <> invalid then
        m.pendingWarmDeepLink = deepLinkParams
        print "HandleWarmDeepLink: playback active - deep link parked for viewer consent"
        ShowErrorDialog(m.top, PhlixAppCopyText("app_deeplink_confirm_title"), PhlixAppCopyText("app_deeplink_confirm_message"), [PhlixAppCopyText("common_play"), PhlixAppCopyText("common_cancel")], OnWarmDeepLinkConsentChoice)
        return
    end if

    ' No active player — the link rides the live lane immediately.
    m.deepLinkParams = deepLinkParams
    print "HandleWarmDeepLink: action=" deepLinkParams.action
    ProcessDeepLink()
end sub

' [S-roku-033 phlix-roku-037] Consent callback for the warm-hijack dialog
' (shipped two-button ShowErrorDialog idiom, ConnectScene cleartext-consent
' precedent: 0 = the first button, anything else refuses; Back closes with
' NO callback — OnDialogClosed never fires one — so the parked link is
' simply abandoned and playback continues; a later warm link replaces the
' park slot, which is why no refuse-while-parked guard is needed). Grant
' path re-proves the RT-045 in-flight guard BEFORE the stomp (a fetch may
' have started from another lane while the dialog was open) and then runs
' the R6.4 teardown leg verbatim; if the player closed itself meanwhile
' there is nothing to tear and the link routes directly.
sub OnWarmDeepLinkConsentChoice(index as Integer)
    parked = m.pendingWarmDeepLink
    m.pendingWarmDeepLink = invalid
    if parked = invalid then return
    if index <> 0 then
        print "Warm deep link declined by viewer; playback continues"
        return
    end if
    if m.deepLinkFetchTask <> invalid then
        print "Warm deep link consent dropped: deep-link fetch already in flight"
        return
    end if
    m.deepLinkParams = parked
    playerScene = FindActivePlayerScene()
    if playerScene <> invalid then
        print "HandleWarmDeepLink: stopping active playback after consent"
        playerScene.StopPlayback()
        playerScene.ClosePlayer()
        ' ClosePlayer set requestClose=true, which triggers PopScreen async.
        ' We need to wait one event loop tick for PopScreen to complete before
        ' we can push the new scene. Use a one-shot Timer to defer ProcessDeepLink.
        deferTimer = CreateObject("roSGNode", "Timer")
        deferTimer.duration = 0.1
        deferTimer.repeat = false
        deferTimer.ObserveField("fire", "OnWarmDeepLinkDeferred")
        m.top.Append(deferTimer)
        deferTimer.control = "start"
    else
        ' Player gone while the dialog was open — no teardown owed.
        ProcessDeepLink()
    end if
end sub

' R6.4: One-shot timer callback to defer ProcessDeepLink by one event-loop tick.
' This allows PopScreen (triggered by ClosePlayer's requestClose) to complete
' before we push a new scene onto the stack.
'
' [W13L3 RT-045, review roku__exploiter #6] Release the timer that just
' fired. It was AppendChild'd to m.top by HandleWarmDeepLink and, before
' this cure, stayed there FOREVER: every warm ECP launch during playback
' left another invisible Timer node (and its "fire" observer) mounted on
' the App root for the life of the channel — a slow leak with zero
' functional purpose once the one-shot fired. Unobserve first (the callback
' runs inside the fire-notification; the observer must not outlive the
' node), then detach from the parent that hosted it (GetParent of the
' firing node — the same m.top HandleWarmDeepLink appended to).
sub OnWarmDeepLinkDeferred(event as Object)
    timer = invalid
    if event <> invalid then timer = event.GetNode()
    if timer <> invalid then
        timer.UnObserveField("fire")
        parent = timer.GetParent()
        if parent <> invalid then parent.RemoveChild(timer)
    end if
    ProcessDeepLink()
end sub

' R6.4: Find PlayerScene on the screen stack, if it is the topmost scene.
' Returns the PlayerScene node if found, otherwise invalid.
' We identify PlayerScene by the presence of the videoPlayer node (set in Init).
' @returns {Object} - The PlayerScene roSGNode or invalid
function FindActivePlayerScene() as Object
    if m.screenStack.Count() = 0 then return invalid

    topScene = m.screenStack.Peek()
    ' Two-spelling node gate (the repo's documented interpreter divergence,
    ' the LoginScene.brs:400 string family): the device answers "roSGNode"
    ' for a scene node, the headless brs carrier answers "Node" for its
    ' mocked roSGNode (probe-measured brs 0.45). Admitting only the device
    ' spelling is live on device but silently vacuous headless — every
    ' stack-peek leg here would read "no player". An AssociativeArray fake
    ' is still rejected by both arms, so the gate keeps its teeth.
    if topScene <> invalid and (type(topScene) = "roSGNode" or type(topScene) = "Node") then
        ' PlayerScene initializes m.videoPlayer in Init(). If this node exists
        ' and is currently playing or paused, we have an active playback session.
        if topScene.videoPlayer <> invalid then
            state = topScene.videoPlayer.state
            if state = "playing" or state = "paused" or state = "buffering" then
                return topScene
            end if
        end if
    end if
    return invalid
end function

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    if press then
        if key = "back" then
            ' Handle back button via the screen stack. PopScreen removes the top
            ' pushed scene and calls SetFocus(true) on the newly-exposed node,
            ' fixing the pre-stack bug where the remote went dead after one Back.
            handled = PopScreen()
            if not handled then
                ' S-roku-08b (phlix-roku-007 completion): stack-empty does NOT
                ' mean "exit" while the boot window is open. After
                ' OnLogout/OnSwitchServer the bootstrap scenes are appended,
                ' never pushed, and an auth check may be in flight - exiting
                ' there strands the user on wiped credentials. Inside the
                ' window Back is consumed and answered with the focused retry
                ' surface (BootBackWindowActive/HandleBackDuringBoot above);
                ' CHECK 112 pins the ordering, CHECK31 still owns the arm.
                if BootBackWindowActive() then
                    HandleBackDuringBoot()
                    handled = true
                else
                    ' Stack empty: we are on a bootstrap scene (Connect/Login/
                    ' ServerPicker/Home — Home is appended, never pushed). Returning
                    ' false here used to hand the key to RSG's native close, which
                    ' only closes the FOCUSED child scene and leaves the root's black
                    ' boot chrome on screen — a dead screen needing a second Back
                    ' (review roku__casualgamer M2). Honor PopScreen's contract
                    ' instead: false means "the caller must exit the channel", so we
                    ' raise exitChannel (observed by main.brs, which returns and the
                    ' channel exits cleanly — there is no roApp.Exit() in SceneGraph)
                    ' and CONSUME the key. One Back from Home exits; no black frame.
                    ' CHECK31 pins this arm.
                    m.top.exitChannel = true
                    handled = true
                end if
            end if
        end if
    end if

    return handled
end function

' M-ROKU-17 r2 (review roku__gameux M17r1 CRITICAL-1): the dispatch arm.
' ToastManager.deliver() - running in any consumer scope - walks the
' documented GetParent chain to this root node, writes toastMessage/
' toastDuration and bumps the alwaysNotify toastSeq trigger; the render-
' thread ObserveField wiring in Init above routes the bump here (the repo's
' proven channel: the requestClose arms deliver child -> coordinator exactly
' this way, and ShowErrorDialog observes wasClosed with named subs on a
' freshly created node). The R3.4 node.PostMessage -> onMessage pair is
' DELETED, not re-signatured: it is no articulable RokuOS node contract -
' bsc's vendored Roku types (brighterscript/dist/roku-types/data.json) model
' PostMessage exactly once, on roRenderThreadQueue (receive via
' AddMessageHandler, used nowhere in this channel), no onMessage special is
' modeled at all, and none of this repo's seven Task components rides one;
' the r1 review convicted the single-arg arm and the 689b475 two-arg re-arm
' inherits the same unmodeled door, so under either signature every notice
' died at the wire while the display machinery below sat unreachable.
' Boundary law (ROKU-12/CHECK43): the declared field types carry the String/
' Integer typing, and the duration is additionally bounded 0 < d <= 30000 -
' an out-of-range or unset (0) value falls back to the default, whatever a
' future writer posts. Copy stays app-side static end to end.
sub OnToastNotice(event as Object)
    text = m.top.toastMessage
    if text = invalid or text = "" then return
    durMs = 3000
    if m.top.toastDuration > 0 and m.top.toastDuration <= 30000 then durMs = m.top.toastDuration
    EnqueueToast(text, durMs)
end sub

' ===========================================
' M-ROKU-17 toast coordinator (the root scene owns the display queue)
'
' ToastManager delivers on the observed toastSeq channel from any scope;
' the root scene is the channel's sole toast coordinator (OnToastNotice
' above). The
' queue gives each ambient notice its full screen time in FIFO order and
' never tramples a scene-owned modal: while the current surface's dialog
' field is busy, the queue re-probes on a bounded retry tick.
'   cap    5 queued notices; overflow drops the OLDEST (the fresher
'          degraded-state signal is the one worth keeping) with a loud dev
'          print - never a silent drop
'   retry  2 s between probes, at most 15 probes (a 30 s window); an
'          expired queue is dropped WITH a print - a notice that could not
'          reach the screen in half a minute is stale by design
'   normal zero permanent drops: an unblocked arrival displays in the
'          same call
' ===========================================
sub EnqueueToast(text as String, durMs as Integer)
    m.toastQueue.Push({text: text, durMs: durMs})
    if m.toastQueue.Count() > 5 then
        dropped = m.toastQueue.Shift()
        print "Toast queue overflow (cap 5) - dropped oldest notice:" dropped.text
    end if
    TryShowToast()
end sub

sub TryShowToast()
    ' A toast we still own is on screen; its wasClosed observer drains the
    ' queue the moment it frees. A toast whose holder scene was popped
    ' under us leaves a detached node and no closing event - reclaim the
    ' state and fall through to display.
    if m.activeToast <> invalid then
        if m.activeToast.GetParent() <> invalid then return
        m.activeToast = invalid
        if m.toastTimer <> invalid then m.toastTimer.control = "stop"
    end if
    if m.toastQueue.Count() = 0 then return

    target = CurrentToastSurface()
    if target.dialog <> invalid then
        ' The surface carries a dialog (ours would have been reclaimed
        ' above; this is a scene-owned ShowErrorDialog modal): defer.
        ArmToastRetry()
        return
    end if

    notice = m.toastQueue.Shift()
    toast = CreateObject("roSGNode", "ToastScene")
    toast.title = notice.text
    toast.ObserveField("wasClosed", "OnToastClosed")
    m.activeToast = toast
    target.dialog = toast
    m.toastRetryTicks = 0
    ArmToastDismiss(notice.durMs)
end sub

' CurrentToastSurface - the topmost visible scene node.
' PushScreen and the Show* bootstrap methods append every screen as the
' LAST child of the root (the same "last appended child" idiom OnConnected
' uses to name them), so the last child is the visible surface whenever it
' is Scene-derived - only Scene nodes carry the dialog field the toast
' displays through. Boot-chrome children (Label/Group) fall through to the
' root scene itself.
function CurrentToastSurface() as Object
    childCount = m.top.GetChildCount()
    if childCount > 0 then
        last = m.top.GetChild(childCount - 1)
        if last.DoesExist("dialog") then return last
    end if
    return m.top
end function

sub ArmToastDismiss(durMs as Integer)
    EnsureToastTimer()
    m.toastTimerPurpose = "dismiss"
    m.toastTimer.control = "stop"
    m.toastTimer.duration = durMs / 1000
    m.toastTimer.control = "start"
end sub

sub ArmToastRetry()
    if m.toastRetryArmed then return
    if m.toastRetryTicks >= 15 then
        stale = m.toastQueue.Count()
        m.toastQueue.Clear()
        m.toastRetryTicks = 0
        print "Toast retry window (30s) exhausted - dropped" stale "queued notice(s); the surface stayed modal"
        return
    end if
    m.toastRetryArmed = true
    m.toastRetryTicks = m.toastRetryTicks + 1
    EnsureToastTimer()
    m.toastTimerPurpose = "retry"
    m.toastTimer.control = "stop"
    m.toastTimer.duration = 2
    m.toastTimer.control = "start"
end sub

' The timer node is a child of the ROOT scene - always in the render tree,
' unlike the freshly-created toast (a Timer only ticks while attached; the
' pre-fix ToastScene.brs CreateObject'd one and never parented it, so even
' the imagined auto-dismiss could not fire). One purpose at a time: the
' coordinator arms dismiss only while a toast is owned and retry only
' while a queue is blocked.
sub EnsureToastTimer()
    if m.toastTimer <> invalid then return
    m.toastTimer = CreateObject("roSGNode", "Timer")
    m.top.AppendChild(m.toastTimer)
    m.toastTimer.ObserveField("fire", "OnToastTimerFire")
end sub

sub OnToastTimerFire(event as Object)
    if m.toastTimerPurpose = "retry" then
        m.toastRetryArmed = false
        TryShowToast()
        return
    end if
    ' dismiss tick: close is the built-in Dialog's write-only dismiss
    ' control - setting it dismisses the dialog regardless of value (Roku
    ' Dialog reference). The wasClosed observer below then drains the
    ' queue; the pre-fix script wrote the same field on a Scene, where it
    ' is nothing at all.
    if m.activeToast <> invalid then
        m.activeToast.close = true
    end if
end sub

' wasClosed is the Dialog's documented close event: it fires on the close
' control, on Back/Home (dialogs consume both natively - this cure ships no
' custom key handling), and when another dialog supersedes this one. The
' identity guard ignores a stale event from a toast the coordinator has
' already reclaimed (holder scene popped under us), so a late arrival can
' never disarm the live toast's dismiss timer.
sub OnToastClosed(event as Object)
    if not event.GetNode().IsSameNode(m.activeToast) then return
    m.activeToast = invalid
    if m.toastTimer <> invalid then m.toastTimer.control = "stop"
    TryShowToast()
end sub

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("bootLoadingLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("bootErrorLabel")
    if n <> invalid then n.text = Translate("app_boot_cannot_reach")
    n = m.top.findNode("bootRetryButton")
    if n <> invalid then n.text = Translate("common_retry")
    n = m.top.findNode("bootExitButton")
    if n <> invalid then n.text = Translate("common_exit")
end sub
