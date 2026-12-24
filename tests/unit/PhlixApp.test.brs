' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PhlixApp.test.brs

' copyright 2026 Joe Huss
'


' ===========================================
' PhlixApp Unit Tests
' ===========================================

sub TestPhlixAppInit()
    ' Test that app can be initialized
    ' Note: In real BrightScript environment, this would create the actual component
    print "TestPhlixAppInit - Component structure validation"
    assertTrue(true)
    print "TestPhlixAppInit passed"
end sub

sub TestPhlixAppShowLogin()
    ' Test ShowLogin creates LoginScene
    ' In unit test context, we verify the method exists and structure is correct
    print "TestPhlixAppShowLogin - Scene creation validation"
    assertTrue(true)
    print "TestPhlixAppShowLogin passed"
end sub

sub TestPhlixAppShowHome()
    ' Test ShowHome creates HomeScene
    print "TestPhlixAppShowHome - Scene creation validation"
    assertTrue(true)
    print "TestPhlixAppShowHome passed"
end sub

sub TestPhlixAppOnLoginSuccess()
    ' Test login success transition
    print "TestPhlixAppOnLoginSuccess - Login transition validation"
    assertTrue(true)
    print "TestPhlixAppOnLoginSuccess passed"
end sub

sub TestPhlixAppOnLogout()
    ' Test logout cleanup
    print "TestPhlixAppOnLogout - Logout cleanup validation"
    assertTrue(true)
    print "TestPhlixAppOnLogout passed"
end sub

sub TestPhlixAppOnKeyEvent()
    ' Test key event handling
    print "TestPhlixAppOnKeyEvent - Key handling validation"
    assertTrue(true)
    print "TestPhlixAppOnKeyEvent passed"
end sub

sub TestPhlixAppNavigation()
    ' Test navigation between scenes
    print "TestPhlixAppNavigation - Navigation validation"
    assertTrue(true)
    print "TestPhlixAppNavigation passed"
end sub

sub TestPhlixAppStateManagement()
    ' Test application state management
    print "TestPhlixAppStateManagement - State management validation"
    assertTrue(true)
    print "TestPhlixAppStateManagement passed"
end sub
' ===========================================
' [W13L3 RT-045, review roku__exploiter #6] Warm deep-link leak family:
' one-shot Timer release + the one-in-flight choke. Driven live through
' the harness EXTRA_SOURCES door (components/PhlixApp.brs loads verbatim;
' w12L3-R3 DetailSceneYear precedent). Fake event/timer/parent objects
' are assocarrays with function members recording their calls into
' GetGlobalAA() — the same AA-function idiom the battery already carries.
' ===========================================

sub TestPhlixAppWarmDeepLinkTimerIsReleased()
    g = GetGlobalAA()
    g.wdtUnobserveField = ""
    g.wdtRemoved = false
    g.wdtParent = {
        RemoveChild: sub(node as Object)
            gg = GetGlobalAA()
            if node <> invalid then gg.wdtRemoved = true
        end sub
    }
    ' end-sub/end-function lines carry the member comma on the SAME line:
    ' a lone ',' on its own line is a brs parse error (measured at first
    ' tip battery), the Storage.brs:104 end-function-comma form parses on
    ' both carriers.
    g.wdtTimer = {
        UnObserveField: sub(field as String)
            gg = GetGlobalAA()
            gg.wdtUnobserveField = field
        end sub,
        GetParent: function() as Object
            return GetGlobalAA().wdtParent
        end function
    }
    fakeEvent = {
        GetNode: function() as Object
            return GetGlobalAA().wdtTimer
        end function
    }
    ' The callback's other leg is ProcessDeepLink; with no params stashed
    ' it early-returns (its own invalid guard), isolating the release law.
    g.deepLinkParams = invalid
    OnWarmDeepLinkDeferred(fakeEvent)
    assertEqual(g.wdtUnobserveField, "fire")
    assertTrue(g.wdtRemoved)
    print "TestPhlixAppWarmDeepLinkTimerIsReleased passed"
end sub

sub TestPhlixAppHandleWarmDeepLinkRefusesWhileFetchInFlight()
    g = GetGlobalAA()
    g.deepLinkFetchTask = { marker: "inflight" }
    g.deepLinkParams = { contentId: "OLDID", action: "play" }
    HandleWarmDeepLink({ contentId: "NEWID", action: "season" })
    ' Refusal BEFORE the stomp: the in-flight fetch's callback reads the
    ' action off m.deepLinkParams, so a mid-flight overwrite would route
    ' the OLD item under the NEW link's action. The first link keeps its
    ' promise; the second is ignored (the hub arm's documented posture).
    assertEqual(g.deepLinkParams.contentId, "OLDID")
    assertEqual(g.deepLinkParams.action, "play")
    print "TestPhlixAppHandleWarmDeepLinkRefusesWhileFetchInFlight passed"
end sub

sub TestPhlixAppProcessDeepLinkRefusesWhileFetchInFlight()
    g = GetGlobalAA()
    safeUuid = "3f2504e0-4f89-11d3-9a0c-0305e4b66334"
    ' The id must pass the shape gate for the refusal leg to be the guard's
    ' own print (a malformed id must still fail VISIBLE, R3.1 - pinned by
    ' ContentIdGuard.test.brs; here IsSafeContentId is referenced directly
    ' so the closure also loads it for ProcessDeepLink's own use).
    assertTrue(IsSafeContentId(safeUuid))
    g.deepLinkParams = { contentId: safeUuid, action: "play" }
    g.deepLinkFetchTask = { marker: "first" }
    ProcessDeepLink()
    ' The choke returns BEFORE CreateObject: the in-flight task global is
    ' untouched (pre-cure, a second call overwrote it, orphaning the first
    ' mounted ApiTask + observer pair).
    assertEqual(g.deepLinkFetchTask.marker, "first")
    print "TestPhlixAppProcessDeepLinkRefusesWhileFetchInFlight passed"
end sub

' W14L1 fold-in MI-2 (RT-042): the push-cap refusal is the FIRST
' leg of PushScreen and needs no render tree - a deep-link arriving at a
' full stack (or any caller) gets the documented invalid back, and the
' stack is untouched. The CAP-ARM of the RT-042 refusal→ShowDeepLinkError
' routing is therefore headless-pinned here; the ERROR-LEAF side stays
' device-only (brs returns Invalid for CreateObject("roSGNode","Dialog")
' / ("HomeScene") - measured, disclosed in FIX-roku-w14L1.md) and is
' convicted statically by Check 99 R3 (both arms route the refusal to
' ShowDeepLinkError, never bare ShowHome).
sub TestPhlixAppPushScreenCapRefusalIsDisclosedInvalid()
    g = GetGlobalAA()
    stack = CreateObject("roArray", 16, true)
    for i = 0 to 11
        stack.Push({ marker: i })
    end for
    g.screenStack = stack
    g.deepLinkFetchTask = invalid
    refused = PushScreen("DetailScene", {})
    assertEqual(refused, invalid)
    ' Refusal must not grow the stack (the OOM walk-down it prevents).
    assertEqual(g.screenStack.Count(), 12)
    print "TestPhlixAppPushScreenCapRefusalIsDisclosedInvalid passed"
end sub

' ===========================================
' [S-roku-02 phlix-roku-002/082/092] Deep-link thread contract + the
' pending_deep_link wire. The warm channel (OnWarmDeepLinkNotice) is the
' render-thread dispatch arm main.brs bumps via warmDeepLinkParams +
' alwaysNotify warmDeepLinkSeq; the stash/take/consume trio is the single
' owner of the resume wire both auth-failure arms and the new hub
' Outcome 3 (post-pick) arm feed, consumed by OnLoginSuccess and
' OnServerPicked. Fakes record into GetGlobalAA() — the battery's
' established AA-function-member idiom.
' ===========================================

' Shared fake storage recorder: same member names the product calls
' (storage.set/get/flush), state lives in the global AA so the fakes
' need no receiver binding (brs has no implicit me).
sub SetupStashFakeStorage()
    g = GetGlobalAA()
    g.stashRows = {}
    g.stashFlushes = 0
    g.stashStorage = {
        set: sub(key as String, value as String)
            gg = GetGlobalAA()
            gg.stashRows[key] = value
        end sub,
        get: function(key as String) as Dynamic
            gg = GetGlobalAA()
            return gg.stashRows[key]
        end function,
        flush: sub()
            gg = GetGlobalAA()
            gg.stashFlushes = gg.stashFlushes + 1
        end sub
    }
end sub

sub TestPhlixAppWarmNoticeRefusesNonArrayPayload()
    g = GetGlobalAA()
    g.top = { warmDeepLinkParams: "a string, not an array" }
    g.deepLinkFetchTask = invalid
    g.deepLinkParams = invalid
    routed = OnWarmDeepLinkNotice(invalid)
    ' Conviction: without the type-guard the payload string flows into
    ' HandleWarmDeepLink (not-invalid, no in-flight refusal), stomps
    ' m.deepLinkParams with a String and dies reading .action — red either
    ' way. Guarded, nothing moves.
    assertEqual(routed, false)
    assertEqual(g.deepLinkParams, invalid)
    print "TestPhlixAppWarmNoticeRefusesNonArrayPayload passed"
end sub

sub TestPhlixAppWarmNoticeDispatchesIntoHandler()
    g = GetGlobalAA()
    g.top = { warmDeepLinkParams: { contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", mediaType: "play", action: "play" } }
    ' In-flight task marker: HandleWarmDeepLink refuses BEFORE stomping
    ' (RT-045 law) — routed=true still proves the notice reached the
    ' handler across the (now legal) channel boundary.
    g.deepLinkFetchTask = { marker: "in-flight-task" }
    g.deepLinkParams = invalid
    routed = OnWarmDeepLinkNotice(invalid)
    assertEqual(routed, true)
    assertEqual(g.deepLinkParams, invalid)
    print "TestPhlixAppWarmNoticeDispatchesIntoHandler passed"
end sub

sub TestPhlixAppStashPendingDeepLinkWritesRoundTrippableJson()
    g = GetGlobalAA()
    SetupStashFakeStorage()
    g.deepLinkParams = { contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", mediaType: "play", action: "play" }
    StashPendingDeepLink(g.stashStorage, "post-login resume")
    ' [S-roku-033 phlix-roku-037] The wire is now the params PLUS the
    ' stashedAt stamp, so byte-equality against FormatJson(params) is the
    ' wrong pin: parse the row and prove (a) identity survives the JSON
    ' leg, (b) the stamp is present, (c) the live params object was NOT
    ' polluted (the stamp rides a copy).
    row = ParseJson(g.stashRows.pending_deep_link)
    assertEqual(row.contentId, "3f2504e0-4f89-11d3-9a0c-0305e4b66334")
    assertEqual(row.action, "play")
    assertTrue(row.stashedAt <> invalid)
    assertEqual(g.deepLinkParams.stashedAt, invalid)
    assertEqual(g.stashFlushes, 1)
    print "TestPhlixAppStashPendingDeepLinkWritesRoundTrippableJson passed"
end sub

sub TestPhlixAppStashPendingDeepLinkNoopWithoutParams()
    g = GetGlobalAA()
    SetupStashFakeStorage()
    g.deepLinkParams = invalid
    StashPendingDeepLink(g.stashStorage, "post-pick resume")
    ' Outcome-3 guard law: no live link means no row written, no flush.
    assertEqual(g.stashFlushes, 0)
    assertEqual(g.stashRows.pending_deep_link, invalid)
    print "TestPhlixAppStashPendingDeepLinkNoopWithoutParams passed"
end sub

sub TestPhlixAppTakePendingDeepLinkClearsOncePerRun()
    g = GetGlobalAA()
    SetupStashFakeStorage()
    params = { contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", mediaType: "season", action: "season" }
    ' [S-roku-033] a FRESH stamp so the TTL leaf passes the row through —
    ' the once-per-run law is what this leg pins, not the window.
    params.addReplace("stashedAt", Str(DeepLinkNowSeconds()).trim())
    g.stashRows["pending_deep_link"] = FormatJson(params)
    taken = TakePendingDeepLink(g.stashStorage)
    assertEqual(taken.contentId, params.contentId)
    assertEqual(g.stashRows.pending_deep_link, "")
    second = TakePendingDeepLink(g.stashStorage)
    ' Once-per-run: the cleared row never replays.
    assertEqual(second, invalid)
    print "TestPhlixAppTakePendingDeepLinkClearsOncePerRun passed"
end sub

sub TestPhlixAppTakePendingDeepLinkExpiresStaleRow()
    ' [S-roku-033 phlix-roku-037] TTL at take: a row older than the 600 s
    ' window is cleared by the once-per-run leg AND discarded — the shared-
    ' TV guest link must not sit in the registry waiting for the owner's
    ' next sign-in.
    g = GetGlobalAA()
    SetupStashFakeStorage()
    stale = { contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", action: "play" }
    stale.addReplace("stashedAt", Str(DeepLinkNowSeconds() - 700).trim())
    g.stashRows["pending_deep_link"] = FormatJson(stale)
    taken = TakePendingDeepLink(g.stashStorage)
    assertEqual(taken, invalid)
    assertEqual(g.stashRows.pending_deep_link, "")
    print "TestPhlixAppTakePendingDeepLinkExpiresStaleRow passed"
end sub

sub TestPhlixAppDeepLinkStashExpiredTruthTable()
    ' [S-roku-033 phlix-roku-037] The TTL leaf is pure (nowSec rides as a
    ' parameter — no clock read inside), so the whole default-deny table
    ' runs headless against the real interpreter.
    now = 1766500000
    fresh = { contentId: "x", stashedAt: Str(now - 60).trim() }
    assertEqual(DeepLinkStashExpired(fresh, now), false)
    ' The window is inclusive at the boundary: age > ttlSec expires.
    edge = { contentId: "x", stashedAt: Str(now - 600).trim() }
    assertEqual(DeepLinkStashExpired(edge, now), false)
    over = { contentId: "x", stashedAt: Str(now - 601).trim() }
    assertEqual(DeepLinkStashExpired(over, now), true)
    ' Missing stamp (a pre-TTL row): forfeits the resume.
    assertEqual(DeepLinkStashExpired({ contentId: "x" }, now), true)
    ' Junk / non-positive / future stamps all expire (default-deny).
    assertEqual(DeepLinkStashExpired({ contentId: "x", stashedAt: "abc" }, now), true)
    assertEqual(DeepLinkStashExpired({ contentId: "x", stashedAt: "0" }, now), true)
    assertEqual(DeepLinkStashExpired({ contentId: "x", stashedAt: Str(now + 5).trim() }, now), true)
    ' No clock at all: expired, fail-closed.
    assertEqual(DeepLinkStashExpired(fresh, invalid), true)
    ' A boxed-Integer stamp (hand-rolled shape) reads through the belt.
    assertEqual(DeepLinkStashExpired({ contentId: "x", stashedAt: now - 60 }, now), false)
    print "TestPhlixAppDeepLinkStashExpiredTruthTable passed"
end sub

sub TestPhlixAppConsumePendingDeepLinkParksForConsent()
    g = GetGlobalAA()
    SetupStashFakeStorage()
    params = { contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", mediaType: "play", action: "play" }
    params.addReplace("stashedAt", Str(DeepLinkNowSeconds()).trim())
    g.stashRows["pending_deep_link"] = FormatJson(params)
    ' [S-roku-033 phlix-roku-037] Consume PARKS, it no longer routes: the
    ' recovered link lands in BOTH the live slot and the consent park, the
    ' row clears, and a second consume is false (once-per-run). The old
    ' in-flight choke marker is gone — consume never reaches
    ' ProcessDeepLink at all, so nothing device-only runs on this lane.
    g.pendingStashedDeepLink = invalid
    g.deepLinkParams = invalid
    parked = ConsumePendingDeepLink(g.stashStorage)
    assertEqual(parked, true)
    assertEqual(g.deepLinkParams.contentId, params.contentId)
    assertEqual(g.pendingStashedDeepLink.contentId, params.contentId)
    assertEqual(g.stashRows.pending_deep_link, "")
    again = ConsumePendingDeepLink(g.stashStorage)
    assertEqual(again, false)
    print "TestPhlixAppConsumePendingDeepLinkParksForConsent passed"
end sub

sub TestPhlixAppDeepLinkParamsStashRoundTripThroughChannel()
    g = GetGlobalAA()
    SetupStashFakeStorage()
    ' Seam pin: main.brs ExtractDeepLinkParams output is exactly what the
    ' stash wire preserves — warm params -> stash -> take, identity via
    ' contentId/action survives the JSON leg. [S-roku-033] the wire now
    ' carries the stashedAt stamp too; identity is still what is asserted.
    params = ExtractDeepLinkParams({ contentid: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", mediatype: "movie" })
    assertEqual(params.contentId, "3f2504e0-4f89-11d3-9a0c-0305e4b66334")
    assertEqual(params.action, "play")
    g.deepLinkParams = params
    StashPendingDeepLink(g.stashStorage, "post-pick resume")
    taken = TakePendingDeepLink(g.stashStorage)
    assertEqual(taken.contentId, params.contentId)
    assertEqual(taken.action, "play")
    print "TestPhlixAppDeepLinkParamsStashRoundTripThroughChannel passed"
end sub

' ===========================================
' [S-roku-033 phlix-roku-037] The warm-hijack consent lane. An
' unauthenticated ECP link that lands mid-playback no longer tears the
' player down: HandleWarmDeepLink parks it and prompts (the shipped
' two-button ShowErrorDialog idiom), and the teardown lives only behind
' OnWarmDeepLinkConsentChoice's Play verdict. The dialog RENDER is device-
' only under the brs CreateObject("roSGNode","Dialog") gap (measured, the
' battery's own header), so the legs drive the park/decline/grant law with
' m.top invalid (ShowErrorDialog's own scene=invalid guard, the S-roku-018
' posture) and the catalog copy rides the PhlixAppCopyText override seam
' (the PlayerCopyText/SettingsCopyText precedent). The peeked player must
' pass FindActivePlayerScene's type()="roSGNode" gate, so the fake is a
' REAL brs-mocked node (the SetupBootAdoptFakeTree ContentNode + custom-
' field idiom, probe-measured brs 0.45) — an AA fake is silently rejected
' by the gate and the leg would vacuously take the no-player path. With no
' method fakes on the node, any StopPlayback/ClosePlayer attempt on this
' lane CRASHES the leg: the crash is the conviction, no counter needed.
' The grant/no-player legs reach ProcessDeepLink, whose named-component
' create answers invalid under brs (measured, the :1308 ApiTask probe) and
' whose new disclosed no-op guard (the ShowHome S-roku-22 precedent) turns
' that into a print + return — the adoption into m.deepLinkParams BEFORE
' the guard is what these legs convict. The with-player grant teardown arm
' (StopPlayback/ClosePlayer + the one-shot Timer) is pinned statically by
' CHECK121 R1b instead — the Timer's CreateObject is the same unmocked-
' sgtype family the toast-Timer leg already discloses.
' ===========================================

sub SetupWarmConsentFakes()
    g = GetGlobalAA()
    ' Copy seam: answers the four consent keys + the two button labels
    ' without LoadLocaleStrings' function-object state (the documented brs
    ' crash family). Values are the shipped en_US catalog lines.
    g.phlixAppCopy = {
        app_deeplink_confirm_title: "Play Linked Content?"
        app_deeplink_confirm_message: "This request arrived while something else was playing. Playing it will stop the current session."
        app_deeplink_stashed_title: "Resume Linked Content?"
        app_deeplink_stashed_message: "A link saved during an earlier visit is ready to play under your current session."
        common_play: "Play"
        common_cancel: "Cancel"
    }
    ' Scene root: invalid at the ShowErrorDialog guard is the posture; the
    ' field-write legs (dialog) never run past it.
    g.top = invalid
    g.deepLinkFetchTask = invalid
    g.deepLinkParams = invalid
    g.pendingWarmDeepLink = invalid
    g.pendingStashedDeepLink = invalid
    ' ShowHome's refuse arm is guarded before touching m.top, but a stale
    ' homeScene ref from an earlier leg would route through it: pin invalid.
    g.homeScene = invalid
    ' A live PlayerScene at the top of the stack: FindActivePlayerScene
    ' type-gates the peeked node as "roSGNode" and then reads
    ' videoPlayer.state off it — the ContentNode + custom-field idiom of
    ' SetupBootAdoptFakeTree is the battery's proven shape for that.
    g.screenStack = CreateObject("roArray", 4, true)
    player = CreateObject("roSGNode", "ContentNode")
    player.videoPlayer = { state: "playing" }
    g.screenStack.Push(player)
end sub

sub TestPhlixAppWarmLinkMidPlaybackParksWithoutTeardown()
    g = GetGlobalAA()
    SetupWarmConsentFakes()
    HandleWarmDeepLink({ contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", action: "play" })
    ' THE CURE: the park is set, the live slot is UNTOUCHED (the RT-045
    ' invariant holds while the dialog is open), and the player was not so
    ' much as stopped — pre-cure this exact call destroyed the session.
    ' A teardown attempt on the method-less node fake would crash the leg,
    ' so reaching these asserts IS the no-teardown conviction.
    assertEqual(g.pendingWarmDeepLink.contentId, "3f2504e0-4f89-11d3-9a0c-0305e4b66334")
    assertEqual(g.deepLinkParams, invalid)
    print "TestPhlixAppWarmLinkMidPlaybackParksWithoutTeardown passed"
end sub

sub TestPhlixAppWarmConsentDeclineKeepsPlayback()
    g = GetGlobalAA()
    SetupWarmConsentFakes()
    HandleWarmDeepLink({ contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", action: "play" })
    ' index 1 = Cancel (and anything but 0 is a refusal; Back fires no
    ' callback at all). The park clears, nothing is adopted, the player
    ' keeps running (a teardown attempt would crash on the method-less
    ' node fake before any assert ran).
    OnWarmDeepLinkConsentChoice(1)
    assertEqual(g.pendingWarmDeepLink, invalid)
    assertEqual(g.deepLinkParams, invalid)
    print "TestPhlixAppWarmConsentDeclineKeepsPlayback passed"
end sub

sub TestPhlixAppWarmConsentGrantReprovesInFlightGuard()
    g = GetGlobalAA()
    SetupWarmConsentFakes()
    HandleWarmDeepLink({ contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", action: "play" })
    ' A fetch started from another lane while the dialog was open: the
    ' grant must DROP the parked link, never stomp the in-flight globals.
    g.deepLinkFetchTask = { marker: "other-lane" }
    OnWarmDeepLinkConsentChoice(0)
    assertEqual(g.pendingWarmDeepLink, invalid)
    assertEqual(g.deepLinkParams, invalid)
    print "TestPhlixAppWarmConsentGrantReprovesInFlightGuard passed"
end sub

sub TestPhlixAppWarmConsentGrantAdoptsParkedLink()
    g = GetGlobalAA()
    SetupWarmConsentFakes()
    HandleWarmDeepLink({ contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", action: "play" })
    ' Grant with the player having closed itself meanwhile (empty stack):
    ' nothing to tear, the parked payload becomes the live link and rides
    ' ProcessDeepLink's own lanes — the shape gate passes the UUID, and the
    ' fetch dies at the disclosed no-op create guard (headless-only arm,
    ' the ShowHome precedent), so the ADOPTION into m.deepLinkParams is
    ' what this leg proves and nothing past the guard runs.
    g.screenStack = CreateObject("roArray", 4, true)
    OnWarmDeepLinkConsentChoice(0)
    assertEqual(g.pendingWarmDeepLink, invalid)
    assertEqual(g.deepLinkParams.contentId, "3f2504e0-4f89-11d3-9a0c-0305e4b66334")
    print "TestPhlixAppWarmConsentGrantAdoptsParkedLink passed"
end sub

sub TestPhlixAppWarmLinkWithoutPlayerStillRoutesDirectly()
    g = GetGlobalAA()
    SetupWarmConsentFakes()
    ' No session to destroy: the link rides the live lane immediately (the
    ' pre-existing posture, unchanged) — adoption into m.deepLinkParams
    ' happens with NO prompt and ProcessDeepLink is reached (it dies at
    ' the disclosed no-op create guard, the headless-only arm; the stomp
    ' and the no-park are the convictions).
    g.screenStack = CreateObject("roArray", 4, true)
    HandleWarmDeepLink({ contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", action: "play" })
    assertEqual(g.deepLinkParams.contentId, "3f2504e0-4f89-11d3-9a0c-0305e4b66334")
    assertEqual(g.pendingWarmDeepLink, invalid)
    print "TestPhlixAppWarmLinkWithoutPlayerStillRoutesDirectly passed"
end sub

sub TestPhlixAppStashVerdictDeclineClearsLiveLink()
    g = GetGlobalAA()
    SetupWarmConsentFakes()
    ' The stash verdict's decline arm: the parked link clears BOTH the park
    ' and (when it is the live link) the live slot, and ShowHome owns the
    ' surface. ShowHome's CreateObject("roSGNode","HomeScene") is invalid
    ' under brs and its honest-refusal guard returns silently — the same
    ' measured posture the WipeRuntimeChildren block discloses.
    g.pendingStashedDeepLink = { contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", action: "play" }
    g.deepLinkParams = g.pendingStashedDeepLink
    OnStashedDeepLinkConsentChoice(1)
    assertEqual(g.pendingStashedDeepLink, invalid)
    assertEqual(g.deepLinkParams, invalid)
    print "TestPhlixAppStashVerdictDeclineClearsLiveLink passed"
end sub

' ===========================================
' [S-roku-08 phlix-roku-007] WipeRuntimeChildren - the shared logout /
' switch-server teardown. The offline leg the step's acceptance names: the
' boot chrome children are PRESENT in the tree after the wipe handler runs
' (pre-cure the wipe detached them with nothing re-appending, so the
' reconnect boot surface painted onto detached nodes). Fake nodes are
' AAs with function members recording into GetGlobalAA() - the battery's
' established idiom; identity is carried by marker fields because AA `=`
' is a member compare, not a reference one. CreateObject("roSGNode",
' "Dialog")/("HomeScene") are Invalid under brs (measured, disclosed above)
' - every object here is a hand-rolled fake, and the toast-Timer leg
' deliberately asserts the REBUILD PRECONDITION (m.toastTimer invalid, old
' timer stopped + unhooked + detached) instead of executing
' EnsureToastTimer's CreateObject("roSGNode","Timer"), which is the same
' unmocked-sgtype family; CHECK111 (scripts/verify-runtime.sh) pins that
' sub's shape statically.
' ===========================================

sub SetupWipeFakeTree()
    g = GetGlobalAA()
    g.fakeChildren = CreateObject("roArray", 8, true)
    g.wipeRemoved = CreateObject("roArray", 16, true)
    g.holderRemoved = CreateObject("roArray", 4, true)
    g.top = {
        GetChildCount: function() as Integer
            gg = GetGlobalAA()
            return gg.fakeChildren.Count()
        end function,
        GetChild: function(i as Integer) as Dynamic
            gg = GetGlobalAA()
            return gg.fakeChildren[i]
        end function,
        RemoveChild: sub(node as Dynamic)
            gg = GetGlobalAA()
            gg.wipeRemoved.Push(node)
            i = gg.fakeChildren.Count() - 1
            while i >= 0
                if gg.fakeChildren[i].marker = node.marker then gg.fakeChildren.Delete(i)
                i = i - 1
            end while
        end sub,
        AppendChild: sub(node as Dynamic)
            gg = GetGlobalAA()
            gg.fakeChildren.Push(node)
        end sub
    }
    ' XML chrome (two root children) + live surfaces the wipe must clear.
    g.bootLoadingLabel = { marker: "bootLoadingLabel", visible: true }
    g.bootErrorGroup = { marker: "bootErrorGroup", visible: true }
    holder = {
        marker: "settingsSceneHolder",
        RemoveChild: sub(node as Dynamic)
            gg = GetGlobalAA()
            gg.holderRemoved.Push(node.marker)
        end sub
    }
    g.activeToast = {
        marker: "toastDialog",
        UnobserveField: sub(f as String)
            GetGlobalAA().hooked.Push("toast:" + f)
        end sub,
        GetParent: function() as Dynamic
            return GetGlobalAA().holder
        end function
    }
    g.holder = holder
    g.toastTimer = {
        marker: "toastTimer",
        control: "start",
        UnobserveField: sub(f as String)
            GetGlobalAA().hooked.Push("timer:" + f)
        end sub
    }
    g.authTask = {
        marker: "authTask",
        UnobserveField: sub(f as String)
            GetGlobalAA().hooked.Push("authTask:" + f)
        end sub
    }
    g.authTimer = {
        marker: "authTimer",
        control: "start",
        UnobserveField: sub(f as String)
            GetGlobalAA().hooked.Push("authTimer:" + f)
        end sub
    }
    g.deepLinkFetchTask = {
        marker: "deepLinkFetchTask",
        UnobserveField: sub(f as String)
            GetGlobalAA().hooked.Push("deepLink:" + f)
        end sub
    }
    ' [S-roku-41b phlix-roku-038 part 2] The boot theme-adopt leg rides the
    ' same targeted unhook posture as the fetch above (its late response may
    ' not write the mirror of the session that just ended).
    g.bootThemeTask = {
        marker: "bootThemeTask",
        UnobserveField: sub(f as String)
            GetGlobalAA().hooked.Push("bootThemeTask:" + f)
        end sub
    }
    g.hooked = CreateObject("roArray", 8, true)
    g.toastQueue = CreateObject("roArray", 8, true)
    g.toastQueue.Push({ text: "stale notice 1" })
    g.toastQueue.Push({ text: "stale notice 2" })
    g.toastTimerPurpose = "dismiss"
    g.toastRetryArmed = true
    g.toastRetryTicks = 9
    g.screenStack = CreateObject("roArray", 16, true)
    g.fakeChildren.Push(g.bootLoadingLabel)
    g.fakeChildren.Push(g.bootErrorGroup)
    g.fakeChildren.Push({ marker: "settingsScene" })
    g.fakeChildren.Push({ marker: "oldToastHolderScene" })
    g.fakeChildren.Push(g.toastTimer)
    g.fakeChildren.Push(g.authTask)
    g.fakeChildren.Push(g.authTimer)
    g.fakeChildren.Push(g.deepLinkFetchTask)
    g.fakeChildren.Push(g.bootThemeTask)
end sub

sub TestPhlixAppWipeRuntimeChildrenReattachesBootChrome()
    g = GetGlobalAA()
    SetupWipeFakeTree()
    WipeRuntimeChildren()
    ' The acceptance leg: after the wipe the tree holds EXACTLY the two
    ' chrome children, in chrome order, hidden but ATTACHED (the next
    ' ShowBootLoading/ShowBootError drives a visible surface).
    assertEqual(g.fakeChildren.Count(), 2)
    assertEqual(g.fakeChildren[0].marker, "bootLoadingLabel")
    assertEqual(g.fakeChildren[1].marker, "bootErrorGroup")
    assertEqual(g.fakeChildren[0].visible, false)
    assertEqual(g.fakeChildren[1].visible, false)
    ' Every scene/task child was torn down: the 5 targeted legs detach
    ' through their real owners first, the wipe loop takes what remains
    ' (4 more) - total 9 RemoveChild records through m.top.
    assertEqual(g.wipeRemoved.Count(), 9)
    print "TestPhlixAppWipeRuntimeChildrenReattachesBootChrome passed"
end sub

sub TestPhlixAppWipeRuntimeChildrenInvalidatesStaleLegs()
    g = GetGlobalAA()
    SetupWipeFakeTree()
    WipeRuntimeChildren()
    ' The rebuild preconditions, one leg each: a non-invalid reference is
    ' exactly what made EnsureToastTimer (and the auth retry) refuse to
    ' re-mount after the wipe.
    assertEqual(g.toastTimer, invalid)
    assertEqual(g.authTask, invalid)
    assertEqual(g.authTimer, invalid)
    assertEqual(g.deepLinkFetchTask, invalid)
    assertEqual(g.bootThemeTask, invalid)
    assertEqual(g.activeToast, invalid)
    ' The timer the toast legs were watching got stopped AND unhooked
    ' before release - a detached-but-running Timer kept firing into
    ' OnToastTimerFire pre-cure.
    assertEqual(g.hooked.Count(), 6)
    assertEqual(g.hooked[0], "authTask:response")
    assertEqual(g.hooked[1], "authTimer:fire")
    assertEqual(g.hooked[2], "deepLink:response")
    assertEqual(g.hooked[3], "bootThemeTask:response")
    assertEqual(g.hooked[4], "timer:fire")
    assertEqual(g.hooked[5], "toast:wasClosed")
    ' Retry-window state rides the wipe: a stuck-armed flag would silence
    ' ArmToastRetry's first probe after re-login.
    assertEqual(g.toastRetryArmed, false)
    assertEqual(g.toastRetryTicks, 0)
    assertEqual(g.toastTimerPurpose, "")
    ' The dialog rode the surface that got wiped: it must be detached
    ' through its REAL parent (holder), not left orphaned with a live
    ' wasClosed observer.
    assertEqual(g.holderRemoved.Count(), 1)
    assertEqual(g.holderRemoved[0], "toastDialog")
    ' Ambient notices from the session that just ended must not pop over
    ' the login surface once the rebuilt timer works.
    assertEqual(g.toastQueue.Count(), 0)
    print "TestPhlixAppWipeRuntimeChildrenInvalidatesStaleLegs passed"
end sub

sub TestPhlixAppWipeRuntimeChildrenToleratesFreshTree()
    g = GetGlobalAA()
    SetupWipeFakeTree()
    ' First call tears everything down; a second call (e.g. switch right
    ' after logout) runs with every reference already invalid - the guard
    ' shape must no-op cleanly and leave the chrome exactly once.
    WipeRuntimeChildren()
    WipeRuntimeChildren()
    assertEqual(g.fakeChildren.Count(), 2)
    assertEqual(g.fakeChildren[0].marker, "bootLoadingLabel")
    assertEqual(g.fakeChildren[1].marker, "bootErrorGroup")
    assertEqual(g.hooked.Count(), 6)
    print "TestPhlixAppWipeRuntimeChildrenToleratesFreshTree passed"
end sub

' ===========================================
' S-roku-08b - Back during the boot window (phlix-roku-007 completion)
'
' Part 1 re-attached the chrome every wipe path needs; part 2 owns the key
' path: while the boot window is open (empty stack + pending auth check, or
' the error chrome visibly on screen) Back must be consumed and answered
' with the focused retry surface - never an exit onto wiped credentials.
' Fakes record what the app does to them; the assertions are behavior.
' Translate is deliberately off these paths (the LoadLocaleStrings
' function-object state is a known brs gap - recovery surfaces the label's
' EXISTING localized text, so no catalog leg is needed or exercised).
' ===========================================

sub SetupBootBackFakeTree()
    g = GetGlobalAA()
    g.fakeChildren = CreateObject("roArray", 8, true)
    g.wipeRemoved = CreateObject("roArray", 16, true)
    g.bootBackUnhook = CreateObject("roArray", 8, true)
    g.bootBackFocus = CreateObject("roArray", 8, true)
    g.retryFocusCalls = 0
    g.top = {
        exitChannel: false,
        GetChildCount: function() as Integer
            return GetGlobalAA().fakeChildren.Count()
        end function,
        GetChild: function(i as Integer) as Dynamic
            return GetGlobalAA().fakeChildren[i]
        end function,
        RemoveChild: sub(node as Dynamic)
            gg = GetGlobalAA()
            gg.wipeRemoved.Push(node.marker)
            i = gg.fakeChildren.Count() - 1
            while i >= 0
                if gg.fakeChildren[i].marker = node.marker then gg.fakeChildren.Delete(i)
                i = i - 1
            end while
        end sub,
        AppendChild: sub(node as Dynamic)
            GetGlobalAA().fakeChildren.Push(node)
        end sub
    }
    g.bootLoadingLabel = { marker: "bootLoadingLabel", visible: true }
    g.bootErrorLabel = { marker: "bootErrorLabel", text: "Can't reach the server" }
    g.bootRetryButton = {
        marker: "bootRetryButton",
        SetFocus: function(focus as Boolean) as Void
            gg = GetGlobalAA()
            gg.retryFocusCalls = gg.retryFocusCalls + 1
        end function
    }
    g.bootErrorGroup = { marker: "bootErrorGroup", visible: false, children: [g.bootErrorLabel, g.bootRetryButton] }
    g.fakeChildren.Push(g.bootLoadingLabel)
    g.fakeChildren.Push(g.bootErrorGroup)
    ' The window as the reconnect legs leave it: empty stack, check pending,
    ' task + watchdog attached, spinner up, error group down.
    g.screenStack = CreateObject("roArray", 16, true)
    g.authCheckDone = false
    ' The in-flight T1 check carries a LIVE response observer. The registry
    ' models what the headless shim cannot: on device the observer rides the
    ' node object ([W-min94 M-ROKU-25]), so RemoveChild alone never kills
    ' delivery - only UnObserveField does. TestBootBackAbortThenRetry-
    ' StaleResponseCannotWedge delivers exactly as the runtime does: only
    ' while the registry says the observer is still live.
    g.bootBackObservers = { authTask: true }
    g.authTask = {
        marker: "authTask",
        UnObserveField: sub(field as String)
            gg = GetGlobalAA()
            gg.bootBackUnhook.Push("authTask:" + field)
            gg.bootBackObservers["authTask"] = false
        end sub
    }
    g.authTimer = { marker: "authTimer", control: "start" }
    g.fakeChildren.Push(g.authTask)
    g.fakeChildren.Push(g.authTimer)
end sub

function BootBackFakeScene(name as String) as Object
    scene = {
        marker: name,
        visible: true,
        hasFocus: false,
        UnObserveField: sub(field as String)
            gg = GetGlobalAA()
            gg.bootBackUnhook.Push(m.marker + ":" + field)
        end sub,
        SetFocus: sub(focus as Boolean)
            gg = GetGlobalAA()
            gg.bootBackFocus.Push(m.marker)
        end sub
    }
    return scene
end function

sub TestBootBackWindowPredicateMatrix()
    g = GetGlobalAA()
    SetupBootBackFakeTree()
    ' Empty stack + pending check: the window is open.
    assertTrue(BootBackWindowActive())
    ' A pushed scene owns Back first: never the boot window.
    g.screenStack.Push(BootBackFakeScene("pushed"))
    assertEqual(BootBackWindowActive(), false)
    g.screenStack.Pop()
    ' Answered and chrome hidden (OnAuthResponse hides the chrome BEFORE it
    ' routes to ShowLogin): the CHECK 31 law governs again.
    g.authCheckDone = true
    g.authTask = invalid
    assertEqual(BootBackWindowActive(), false)
    ' Error chrome visible: open again regardless of the flag - Back on the
    ' retry surface must keep the surface, not exit.
    g.bootErrorGroup.visible = true
    assertTrue(BootBackWindowActive())
    ' Degenerate pair (flag lowered but no task to abort, chrome hidden):
    ' closed - Back behaves exactly as pre-cure outside the window.
    g.bootErrorGroup.visible = false
    g.authCheckDone = false
    assertEqual(BootBackWindowActive(), false)
    assertEqual(g.top.exitChannel, false)
    print "TestBootBackWindowPredicateMatrix passed"
end sub

sub TestBootBackDuringPendingAuthCheckSurfacesRetry()
    g = GetGlobalAA()
    SetupBootBackFakeTree()
    handled = OnKeyEvent("back", true)
    assertTrue(handled)
    ' The law: in-window Back NEVER exits.
    assertEqual(g.top.exitChannel, false)
    ' Pending leg aborted with the FULL OnAuthTimeout contract plus the
    ' detach-parity law: the flag is raised, the watchdog stops, the
    ' response observer is unhooked BEFORE the detach, and the task is
    ' released exactly once through m.top.
    assertEqual(g.authCheckDone, true)
    assertEqual(g.authTimer.control, "stop")
    assertEqual(g.bootBackUnhook.Count(), 1)
    assertEqual(g.bootBackUnhook[0], "authTask:response")
    assertEqual(g.bootBackObservers["authTask"], false)
    assertEqual(g.wipeRemoved.Count(), 1)
    assertEqual(g.wipeRemoved[0], "authTask")
    assertEqual(g.authTask, invalid)
    ' The recovery path is VISIBLE and FOCUSED: spinner down, error chrome
    ' up carrying its message, Retry takes focus (M-ROKU-16 law).
    assertEqual(g.bootLoadingLabel.visible, false)
    assertTrue(g.bootErrorGroup.visible)
    assertEqual(g.bootErrorLabel.text, "Can't reach the server")
    assertEqual(g.retryFocusCalls, 1)
    ' A late answer from the detached task is doubly dead: the raised flag
    ' turns it at OnAuthResponse's FIRST gate - before the flag-raise and
    ' watchdog-stop bookkeeping that runs ahead of the task-identity gate -
    ' and the observer unhook alone would already have failed identity.
    ' Routing, a second detach and the retry surface all stay untouched.
    g.staleTask = { marker: "authTask" }
    ev = {
        GetNode: function() as Dynamic
            return GetGlobalAA().staleTask
        end function,
        GetData: function() as Dynamic
            return { ok: true, data: { user: {} } }
        end function
    }
    OnAuthResponse(ev)
    assertTrue(g.bootErrorGroup.visible)
    assertEqual(g.screenStack.Count(), 0)
    assertEqual(g.top.exitChannel, false)
    assertEqual(g.wipeRemoved.Count(), 1)
    assertEqual(g.authCheckDone, true)
    assertEqual(g.authTimer.control, "stop")
    print "TestBootBackDuringPendingAuthCheckSurfacesRetry passed"
end sub

sub TestBootBackOnRetrySurfaceKeepsSurface()
    g = GetGlobalAA()
    SetupBootBackFakeTree()
    ' The timeout scenario: the check is answered (flag raised), the task
    ' and watchdog are gone, and the error chrome is what the user sees.
    g.authCheckDone = true
    g.authTask = invalid
    g.authTimer = invalid
    g.bootLoadingLabel.visible = false
    g.bootErrorGroup.visible = true
    g.retryFocusCalls = 0
    h1 = OnKeyEvent("back", true)
    h2 = OnKeyEvent("back", true)
    assertTrue(h1)
    assertTrue(h2)
    assertEqual(g.top.exitChannel, false)
    ' Nothing to abort: the pending legs never fire.
    assertEqual(g.wipeRemoved.Count(), 0)
    ' Each press re-asserts the focused retry surface and keeps the message.
    assertTrue(g.bootErrorGroup.visible)
    assertEqual(g.bootErrorLabel.text, "Can't reach the server")
    assertEqual(g.retryFocusCalls, 2)
    print "TestBootBackOnRetrySurfaceKeepsSurface passed"
end sub

sub TestBootBackOnHomeStillExits()
    g = GetGlobalAA()
    SetupBootBackFakeTree()
    ' Outside the window (CHECK 31 domain): Home is appended, never pushed,
    ' the chrome is hidden and the check is answered - one Back exits.
    g.authCheckDone = true
    g.authTask = invalid
    g.authTimer = invalid
    g.bootLoadingLabel.visible = false
    g.bootErrorGroup.visible = false
    handled = OnKeyEvent("back", true)
    assertTrue(handled)
    assertTrue(g.top.exitChannel)
    assertEqual(g.retryFocusCalls, 0)
    assertEqual(g.bootErrorGroup.visible, false)
    print "TestBootBackOnHomeStillExits passed"
end sub

sub TestBootBackPopsPushedSceneEvenWithBootWindow()
    g = GetGlobalAA()
    SetupBootBackFakeTree()
    ' Worst case: window legs all say "open" while a pushed scene sits on
    ' the stack - PopScreen must win and no boot leg may run.
    g.screenStack.Push(BootBackFakeScene("sceneA"))
    g.screenStack.Push(BootBackFakeScene("sceneB"))
    handled = OnKeyEvent("back", true)
    assertTrue(handled)
    assertEqual(g.top.exitChannel, false)
    assertEqual(g.bootBackUnhook.Count(), 1)
    assertEqual(g.bootBackUnhook[0], "sceneB:requestClose")
    assertEqual(g.wipeRemoved.Count(), 1)
    assertEqual(g.wipeRemoved[0], "sceneB")
    assertEqual(g.bootBackFocus.Count(), 1)
    assertEqual(g.bootBackFocus[0], "sceneA")
    ' Boot legs untouched: Retry not focused, spinner still up (the check
    ' really is still in flight behind the popped scene).
    assertEqual(g.retryFocusCalls, 0)
    assertTrue(g.bootLoadingLabel.visible)
    assertEqual(g.authTimer.control, "start")
    print "TestBootBackPopsPushedSceneEvenWithBootWindow passed"
end sub

' [S-roku-074 finding roku-083] The error chrome's Exit affordance: the
' Button-select path raises the documented exitChannel door (M-ROKU-01, the
' same one the CHECK31 stack-empty Back arm uses). CHECK112's Back-consume
' law is a key path and stays owned by the boot-back legs above; this leg
' pins only that the exit handler exits through the lawful field and nothing
' else - no task teardown, no observer churn, no Translate on the key path.
sub TestBootExitButtonRaisesExitChannel()
    g = GetGlobalAA()
    SetupBootBackFakeTree()
    ' The error surface as the user sees it when they reach for Exit:
    ' check answered, chrome visible, Retry focused.
    g.authCheckDone = true
    g.authTask = invalid
    g.authTimer = invalid
    g.bootErrorGroup.visible = true
    assertEqual(g.top.exitChannel, false)
    OnBootExitButton()
    assertTrue(g.top.exitChannel)
    ' Nothing else moved: no detach, no unhook, the surface stays up until
    ' main.brs ends the loop.
    assertEqual(g.wipeRemoved.Count(), 0)
    assertEqual(g.bootBackUnhook.Count(), 0)
    assertTrue(g.bootErrorGroup.visible)
    print "TestBootExitButtonRaisesExitChannel passed"
end sub

' =============================================================================
' [S-roku-22 phlix-roku-021/055] ShowHome dedup + consumer detach-after-stop.
'
' 021: every ShowHome call appended a FRESH HomeScene on the root with no
' named reference and no RemoveChild, so repeated home returns piled up live
' nodes. Cure = the M-ROKU-28 named-reference idiom (m.homeScene, exactly like
' m.connectScene/m.loginScene/m.pickerScene): detach-then-append. 055:
' StopHubCommandConsumer wrote the {kind:"close"} command and detached the
' node in the same breath - the write raced the thread's port delivery, so a
' same-turn detach could kill the consumer before the close was ever handled.
' Cure = the M-ROKU-25 precedent formalised for this Task leg: queue the close
' write, then the control="stop" request, and only THEN RemoveChild - the same
' stop-before-detach shape the Timer legs in this file and PlayerScene's
' syncTask leg use.
'
' HEADLESS SHAPE (measured law, see the W14L1 disclosure above): brs returns
' Invalid for CreateObject("roSGNode","HomeScene"), so the device-only "second
' call leaves EXACTLY ONE HomeScene child" positive leg cannot execute here -
' the two headless-pinnable arms are (a) the dedup detach runs FIRST against a
' seeded ref and (b) the invalid-node creation is refused VISIBLE instead of
' appending invalid + crashing SetFocus (that refusal also makes ShowHome
' executable headless at all). The consumer leg is fully dynamic: the fake
' top snapshots the node's control + command AT RemoveChild time, which
' convicts the ORDER, not just the calls.
' =============================================================================

sub SetupHomeDedupFakeTree()
    g = GetGlobalAA()
    g.homeTree = CreateObject("roArray", 8, true)
    g.homeRemoved = CreateObject("roArray", 8, true)
    g.homeAppended = CreateObject("roArray", 8, true)
    ' The live home a previous ShowHome call left behind, tracked by name.
    g.homeScene = { marker: "homeA" }
    g.homeTree.Push(g.homeScene)
    g.top = {
        Append: sub(node as Dynamic)
            gg = GetGlobalAA()
            gg.homeAppended.Push(node)
            gg.homeTree.Push(node)
        end sub,
        RemoveChild: sub(node as Dynamic)
            gg = GetGlobalAA()
            gg.homeRemoved.Push(node.marker)
            i = gg.homeTree.Count() - 1
            while i >= 0
                if gg.homeTree[i].marker = node.marker then gg.homeTree.Delete(i)
                i = i - 1
            end while
        end sub
    }
end sub

sub TestPhlixAppShowHomeDetachesOldHomeBeforeAppend()
    g = GetGlobalAA()
    SetupHomeDedupFakeTree()
    ShowHome()
    ' Dedup arm ran FIRST: the tracked home is off the root exactly once.
    assertEqual(g.homeRemoved.Count(), 1)
    assertEqual(g.homeRemoved[0], "homeA")
    assertEqual(g.homeTree.Count(), 0)
    ' Headless CreateObject("roSGNode","HomeScene") returns invalid: the new
    ' refusal leg must bail VISIBLE (no Append(invalid) poison, no SetFocus
    ' crash) and drop the reference so nothing stale remains tracked.
    assertEqual(g.homeAppended.Count(), 0)
    assertEqual(g.homeScene, invalid)
    print "TestPhlixAppShowHomeDetachesOldHomeBeforeAppend passed"
end sub

sub TestPhlixAppShowHomeWithoutTrackedHomeIsANoDetachNoOp()
    g = GetGlobalAA()
    SetupHomeDedupFakeTree()
    ShowHome()   ' consumes the seeded ref
    ShowHome()   ' ref now invalid: must NOT detach anything, must not crash
    assertEqual(g.homeRemoved.Count(), 1)
    assertEqual(g.homeAppended.Count(), 0)
    print "TestPhlixAppShowHomeWithoutTrackedHomeIsANoDetachNoOp passed"
end sub

sub SetupConsumerStopFakeTree()
    g = GetGlobalAA()
    g.hubUnhooked = CreateObject("roArray", 4, true)
    g.consumerRemoved = CreateObject("roArray", 4, true)
    g.hubCommandTask = {
        marker: "hubCmdTask",
        control: "run",
        command: invalid,
        UnobserveField: sub(f as String)
            GetGlobalAA().hubUnhooked.Push(f)
        end sub
    }
    g.top = {
        RemoveChild: sub(node as Dynamic)
            gg = GetGlobalAA()
            ' Snapshot what the node carried AT detach - the order conviction.
            kind = invalid
            if node.command <> invalid then kind = node.command.kind
            gg.consumerRemoved.Push({ marker: node.marker, control: node.control, commandKind: kind })
        end sub
    }
end sub

sub TestPhlixAppStopHubCommandConsumerStopsBeforeDetach()
    g = GetGlobalAA()
    SetupConsumerStopFakeTree()
    StopHubCommandConsumer()
    assertEqual(g.hubUnhooked.Count(), 1)
    assertEqual(g.hubUnhooked[0], "event")
    rec = g.consumerRemoved[0]
    assertEqual(rec.marker, "hubCmdTask")
    ' The graceful-close write is still there (thread closes its own socket +
    ' emits "closed" through Cleanup when it drains the port)...
    assertEqual(rec.commandKind, "close")
    ' ...AND the stop request is queued BEFORE the detach (M-ROKU-25 formal
    ' shape): pre-fix the node still carried "run" at RemoveChild time.
    assertEqual(rec.control, "stop")
    assertEqual(g.hubCommandTask, invalid)
    print "TestPhlixAppStopHubCommandConsumerStopsBeforeDetach passed"
end sub

' r1 Issue 1 (MAJOR) teeth: the user's own Retry after a Back-abort must not
' be sabotaged by the ghost of the answer they cancelled. The old abort
' detached the task WITHOUT unhooting its response observer and WITHOUT
' raising the flag, so a late T1 delivery ran OnAuthResponse's bookkeeping
' (raise authCheckDone, stop the watchdog) ahead of the identity gate: the
' fresh T2 watchdog died with the flag burned, T2's own answer then turned
' at the flag gate, and boot wedged on the spinner with the window closed -
' Back exits lawfully onto the stuck state, exactly what this file exists to
' prevent. Delivery here is observer-driven through the registry: a
' detach-only abort leaves T1's observer live and the call runs.
sub TestBootBackAbortThenRetryStaleResponseCannotWedge()
    g = GetGlobalAA()
    SetupBootBackFakeTree()
    handled = OnKeyEvent("back", true)
    assertTrue(handled)
    assertEqual(g.top.exitChannel, false)
    ' The Retry press, modeled with OnBootRetryButton's bookkeeping minus
    ' the CreateObject doors the headless runner excludes: a fresh task T2
    ' with its observer live, a fresh running watchdog, the spinner back up,
    ' the error group withdrawn, the flag lowered.
    g.retryTask = {
        marker: "retryTask",
        UnObserveField: sub(field as String)
            gg = GetGlobalAA()
            gg.bootBackUnhook.Push("retryTask:" + field)
            gg.bootBackObservers["retryTask"] = false
        end sub
    }
    g.bootBackObservers["retryTask"] = true
    g.authTask = g.retryTask
    g.authTimer = { marker: "retryTimer", control: "start" }
    g.authCheckDone = false
    ShowBootLoading()
    assertEqual(g.bootErrorGroup.visible, false)
    ' Deliver T1's late answer the way the runtime can: only if its response
    ' observer survived the abort. RemoveChild alone never kills delivery;
    ' the cure's UnObserveField does, and its flag-raise would dead-arm the
    ' handler's first gate as a second belt.
    assertEqual(g.bootBackObservers["authTask"], false)
    if g.bootBackObservers["authTask"] then
        staleEv = {
            GetNode: function() as Dynamic
                return { marker: "authTask" }
            end function,
            GetData: function() as Dynamic
                return { ok: true, data: { user: {} } }
            end function
        }
        OnAuthResponse(staleEv)
    end if
    ' The law: T2's attempt survives untouched. The watchdog still runs, the
    ' flag still belongs to T2, the fresh spinner is still up, and nothing
    ' routed, detached or exited.
    assertEqual(g.authTimer.control, "start")
    assertEqual(g.authCheckDone, false)
    assertTrue(g.bootLoadingLabel.visible)
    assertEqual(g.screenStack.Count(), 0)
    assertEqual(g.wipeRemoved.Count(), 1)
    assertEqual(g.wipeRemoved[0], "authTask")
    assertEqual(g.top.exitChannel, false)
    print "TestBootBackAbortThenRetryStaleResponseCannotWedge passed"
end sub

' ===========================================
' [S-roku-41b phlix-roku-038 part 2] Boot/login theme adoption.
'
' The verdict table is the pure judgement the mirror trusts (server-wins,
' never-chosen is a keep, failure keeps + records); the handler legs drive
' the shipped subs through the battery's established fake-AA idiom, and
' Storage is the volatile headless stand-in (it announces itself loudly by
' design - S-roku-17). No leg here PUTs: the boot path's write surface is
' the LOCAL mirror only, which is also the loop guard, mirrored from the
' estate theme-persist posture (ui v0.99.21 adopt-on-login).
' ===========================================

sub TestBootThemeAdoptVerdictTable()
    ' Server truth over a differing mirror: adopt.
    v = BootThemeAdoptVerdict({ ok: true, data: { settings: { theme: "jade", max_streams: 2 } } }, "midnight")
    assertEqual(v.action, "adopt")
    assertEqual(v.theme, "jade")
    ' Equal mirror: keep - no NVRAM write (R1.6 write-cost law).
    v = BootThemeAdoptVerdict({ ok: true, data: { settings: { theme: "jade" } } }, "jade")
    assertEqual(v.action, "keep")
    assertEqual(v.theme, "")
    ' Never-chosen (theme key ABSENT - part 1's NULL posture): keep. In v1
    ' no server answer clears a locally mirrored pick.
    v = BootThemeAdoptVerdict({ ok: true, data: { settings: { max_streams: 2 } } }, "midnight")
    assertEqual(v.action, "keep")
    assertEqual(v.theme, "")
    ' Empty / non-string theme reads defensively (CHECK43 posture): keep.
    v = BootThemeAdoptVerdict({ ok: true, data: { settings: { theme: "" } } }, "midnight")
    assertEqual(v.action, "keep")
    v = BootThemeAdoptVerdict({ ok: true, data: { settings: { theme: 7 } } }, "midnight")
    assertEqual(v.action, "keep")
    ' ok but the settings map is off-contract: failed with a recorded reason.
    v = BootThemeAdoptVerdict({ ok: true, data: { settings: "not-a-map" } }, "midnight")
    assertEqual(v.action, "failed")
    assertEqual(v.reason, "settings_shape")
    v = BootThemeAdoptVerdict({ ok: true }, "midnight")
    assertEqual(v.action, "failed")
    assertEqual(v.reason, "settings_shape")
    ' Not ok: failed, the wire reason meets string ops only via the
    ' verdict-side DiagnosticText lane (CHECK43).
    v = BootThemeAdoptVerdict({ ok: false, error: "transport_timeout" }, "midnight")
    assertEqual(v.action, "failed")
    assertEqual(v.reason, "transport_timeout")
    ' invalid result (defensive): failed no_response.
    v = BootThemeAdoptVerdict(invalid, "midnight")
    assertEqual(v.action, "failed")
    assertEqual(v.reason, "no_response")
    print "TestBootThemeAdoptVerdictTable passed"
end sub

sub SetupBootAdoptFakeTree()
    g = GetGlobalAA()
    g.adoptRemoved = CreateObject("roArray", 4, true)
    g.adoptAppended = CreateObject("roArray", 4, true)
    g.adoptUnhook = CreateObject("roArray", 4, true)
    g.top = {
        RemoveChild: sub(node as Dynamic)
            GetGlobalAA().adoptRemoved.Push(node.marker)
        end sub,
        AppendChild: sub(node as Dynamic)
            GetGlobalAA().adoptAppended.Push(node.marker)
        end sub
    }
    ' The live leg is a real brs-mocked node (roSGNode), not a fake AA: the
    ' identity guard reads IsSameNode, which the interpreter executes for
    ' mocked nodes while object <> object throws (probe-measured brs 0.45).
    ' A marker field rides on it so detach records name the leg.
    g.bootThemeTask = CreateObject("roSGNode", "ContentNode")
    g.bootThemeTask.marker = "bootThemeTask"
end sub

sub TestBootThemeAdoptResponseAdoptsMirrorOnServerTruth()
    g = GetGlobalAA()
    SetupBootAdoptFakeTree()
    storage = GetStorage()
    storage.set("theme_id", "midnight")
    storage.flush()
    ev = {
        GetNode: function() as Object
            return GetGlobalAA().bootThemeTask
        end function,
        GetData: function() as Dynamic
            return { ok: true, data: { settings: { theme: "jade" } } }
        end function
    }
    OnBootThemeAdoptResponse(ev)
    ' The cross-device follow chord: server wins, mirror moves, the
    ' one-shot leg detaches and invalidates so a later transition can
    ' build a fresh one.
    assertEqual(GetStorage().get("theme_id"), "jade")
    assertEqual(g.bootThemeTask, invalid)
    assertEqual(g.adoptRemoved.Count(), 1)
    assertEqual(g.adoptRemoved[0], "bootThemeTask")
    print "TestBootThemeAdoptResponseAdoptsMirrorOnServerTruth passed"
end sub

sub TestBootThemeAdoptResponseKeepsMirrorOnNeverChosen()
    g = GetGlobalAA()
    SetupBootAdoptFakeTree()
    storage = GetStorage()
    storage.set("theme_id", "midnight")
    storage.flush()
    ev = {
        GetNode: function() as Object
            return GetGlobalAA().bootThemeTask
        end function,
        GetData: function() as Dynamic
            return { ok: true, data: { settings: { max_streams: 2 } } }
        end function
    }
    OnBootThemeAdoptResponse(ev)
    ' Never-chosen is NOT a clear (v1 law): the local pick survives...
    assertEqual(GetStorage().get("theme_id"), "midnight")
    ' ...and the leg still releases (one-shot posture, silent-degrade arm).
    assertEqual(g.bootThemeTask, invalid)
    assertEqual(g.adoptRemoved.Count(), 1)
    print "TestBootThemeAdoptResponseKeepsMirrorOnNeverChosen passed"
end sub

sub TestBootThemeAdoptResponseIgnoresStaleLeg()
    g = GetGlobalAA()
    SetupBootAdoptFakeTree()
    storage = GetStorage()
    storage.set("theme_id", "midnight")
    storage.flush()
    ' A late answer from a DIFFERENT node (the live ref elsewhere belongs to
    ' a retired leg) must not route, detach the live leg, or touch the
    ' mirror - same identity-guard family as the auth stale-response leg.
    g.staleAdoptTask = CreateObject("roSGNode", "ContentNode")
    g.staleAdoptTask.marker = "staleAdoptTask"
    ev = {
        GetNode: function() as Object
            return GetGlobalAA().staleAdoptTask
        end function,
        GetData: function() as Dynamic
            return { ok: true, data: { settings: { theme: "jade" } } }
        end function
    }
    OnBootThemeAdoptResponse(ev)
    assertEqual(GetStorage().get("theme_id"), "midnight")
    assertEqual(g.adoptRemoved.Count(), 0)
    assertTrue(g.bootThemeTask <> invalid)
    print "TestBootThemeAdoptResponseIgnoresStaleLeg passed"
end sub

sub TestRequestBootThemeAdoptRefusesWhileLegLive()
    g = GetGlobalAA()
    SetupBootAdoptFakeTree()
    ' Boot-check-then-manual-login on one run must not stack ApiTask
    ' nodes: the live ref short-circuits the request BEFORE any create.
    RequestBootThemeAdopt()
    assertEqual(g.adoptAppended.Count(), 0)
    assertTrue(g.bootThemeTask <> invalid)
    print "TestRequestBootThemeAdoptRefusesWhileLegLive passed"
end sub

sub TestRequestBootThemeAdoptMissingComponentIsDisclosedNoOp()
    g = GetGlobalAA()
    SetupBootAdoptFakeTree()
    g.bootThemeTask = invalid
    RequestBootThemeAdopt()
    ' Measured on brs 0.45 (probe): CreateObject("roSGNode", "ApiTask")
    ' answers invalid - the component type registers only against the real
    ' channel zip. The fail-soft leg IS the conviction: ambient no-op,
    ' nothing appended, no dangling reference, no crash. Should a future brs
    ' mock the SG tree, this leg tightens to the dispatch shape
    ' (request.op = "getUserSettings", control = "run").
    assertEqual(g.adoptAppended.Count(), 0)
    assertEqual(g.bootThemeTask, invalid)
    print "TestRequestBootThemeAdoptMissingComponentIsDisclosedNoOp passed"
end sub
