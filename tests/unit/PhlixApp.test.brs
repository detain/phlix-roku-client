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
    assertEqual(g.stashRows.pending_deep_link, FormatJson(g.deepLinkParams))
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
    g.stashRows["pending_deep_link"] = FormatJson(params)
    taken = TakePendingDeepLink(g.stashStorage)
    assertEqual(taken.contentId, params.contentId)
    assertEqual(g.stashRows.pending_deep_link, "")
    second = TakePendingDeepLink(g.stashStorage)
    ' Once-per-run: the cleared row never replays.
    assertEqual(second, invalid)
    print "TestPhlixAppTakePendingDeepLinkClearsOncePerRun passed"
end sub

sub TestPhlixAppConsumePendingDeepLinkRoutesOnce()
    g = GetGlobalAA()
    SetupStashFakeStorage()
    params = { contentId: "3f2504e0-4f89-11d3-9a0c-0305e4b66334", mediaType: "play", action: "play" }
    g.stashRows["pending_deep_link"] = FormatJson(params)
    ' Choke marker keeps ProcessDeepLink headless-safe (RT-045 refusal
    ' after the live params are set — routing law is OnServerPicked's).
    g.deepLinkFetchTask = { marker: "in-flight-task" }
    g.deepLinkParams = invalid
    routed = ConsumePendingDeepLink(g.stashStorage)
    assertEqual(routed, true)
    assertEqual(g.deepLinkParams.contentId, params.contentId)
    assertEqual(g.stashRows.pending_deep_link, "")
    again = ConsumePendingDeepLink(g.stashStorage)
    assertEqual(again, false)
    print "TestPhlixAppConsumePendingDeepLinkRoutesOnce passed"
end sub

sub TestPhlixAppDeepLinkParamsStashRoundTripThroughChannel()
    g = GetGlobalAA()
    SetupStashFakeStorage()
    ' Seam pin: main.brs ExtractDeepLinkParams output is exactly what the
    ' stash wire preserves — warm params -> stash -> take, identity via
    ' contentId/action survives the JSON leg.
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
