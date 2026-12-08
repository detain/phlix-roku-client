' =========================================================================
' Headless unit suite: the Up Next chain (S-roku-06) - busy queue-or-retry,
' presentation-time countdown, and the bounded handoff shell.
'
' Door: components/PlayerScene.brs ONLY. The chain's legs - ShowUpNextCard,
' IssueUpNextFetch, OnUpNextResponse (store arm), OnUpNextPlayNow,
' OnUpNextItemResponse, DrainUpNextQueue, OnUpNextRetryTimerFire and
' OnChildRequestClose - are driven directly against the shared single-flight
' task stub; nothing here enters Translate (PresentUpNextCard's FindNode
' reads resolve to invalid through the stub m.top, so the card takes its
' pre-existing early-return before any title/display leg; m.upNextRetryTimer
' is pre-seeded with a fake node so StartUpNextRetryTimer's idempotency
' guard keeps node creation entirely off-stage - the driver's real Timer is
' an on-device artifact, its DECISIONS are what this suite convicts).
'
' Convictions (cure - finding):
'   T1 ShowUpNextCard / IssueUpNextFetch against a busy shared task set the
'      display intent, leave the live request untouched, do NOT burn the
'      stored item, and the free-task drain arms the fetch exactly once
'      (phlix-roku-006).
'   T2 a prefetched getNextUp response STORES the row and threads
'      position_ticks into m.upNextResumeSeconds (boxed-shape law: a string
'      is rejected) without presenting or starting the countdown - the
'      countdown belongs to presentation, not fetch (phlix-roku-028/029).
'   T3 OnUpNextPlayNow guards BEFORE touching the UI: a busy task keeps the
'      card visible and queues the launch; the drain arms it once; a second
'      press cannot double-arm (phlix-roku-050, RT-091 fence kept).
'   T4 the getItem->getItemPlaybackInfo chain hop survives a busy response
'      handler through the retry driver (phlix-roku-006), and
'      CompleteSession's busy skip re-issues instead of burning the one
'      egress the finished exit owns (phlix-roku-006 second half).
'   T5 a handoff shell does NOT re-bubble requestClose from inside
'      OnChildRequestClose (navigation law; CHECK27 R2); the retirement
'      fires from the retry driver's tick one beat later, and a normal
'      (non-shell) parent close never self-retires (phlix-roku-029).
'   T6 OnUpNextCancel clears EVERY deferred intent (a queued launch cannot
'      fire after the user said no) and drains a final owed session
'      completion before the scene closes (phlix-roku-050/006).
' =========================================================================
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license MIT

sub RunTests()
    TestBusyChainKeepsCardIntentNoBurn()
    TestShowUpNextCardIdempotentWhenPresented()
    TestPrefetchStoresNoPresentNoCountdown()
    TestStringTicksRejectedByShapeLaw()
    TestTransientFailureReleasesFetchLatch()
    TestPlayNowBusyQueuesKeepingCard()
    TestPlayNowDoublePressFence()
    TestChainHopSurvivesBusyTask()
    TestCompleteSessionBusySkipReIssues()
    TestShellRetireFiresFromDriverTick()
    TestNonShellChildCloseNeverSelfRetires()
    TestCancelClearsIntentsAndDrainsCompletion()
end sub

function seedUpNext(g as Object) as void
    ' PlayerScene surface the chain reads: two stubs the finalize door used,
    ' extended with the up-next state Init declares and a stub m.top whose
    ' FindNode answers invalid (PresentUpNextCard's early-return path).
    g.itemId = "abc123"
    g.isPlaying = false
    g.apiSessionReady = true
    g.waitingForApiSession = false
    g.bufferedPosition = 0!
    g.sessionCompleteReported = false
    g.currentOp = ""
    g.progressConsecutiveFailures = 0
    g.progressFailuresBeforeWarning = 3
    g.videoPlayer = { position: 240!, duration: 600!, control: "", UnObserveField: sub(field as String)
    end sub }
    g.apiTask = { state: "", control: "", request: invalid, UnObserveField: sub(field as String)
    end sub }
    g.progressTask = { state: "", control: "", request: invalid, UnObserveField: sub(field as String)
    end sub }
    g.errorOverlay = { visible: false }
    g.errorMessageLabel = invalid
    g.errorOkButton = invalid
    g.errorIsAuth = false
    g.switchingQuality = false
    g.chapterMarkers = []
    g.pipActive = false

    ' --- up-next chain state (Init mirror, PlayerScene.brs :255-261 block)
    g.pendingUpNextItem = invalid
    g.upNextPrefetched = false
    g.upNextItem = invalid
    g.upNextCardWanted = false
    g.upNextCardShown = false
    g.upNextLaunchWanted = false
    g.upNextChainLeg = ""
    g.sessionCompleteWanted = false
    g.upNextRetryTimer = invalid
    g.upNextResumeSeconds = 0.0
    g.isUpNextHandoffShell = false
    g.upNextShellOwedRetire = false
    ' --- countdown/display state the touched legs read
    g.upNextTimer = invalid
    g.upNextCountdown = 10
    g.upNextCard = invalid
    g.upNextCardTitle = invalid
    g.upNextCardCountdown = invalid
    g.upNextPlayButton = invalid
    g.upNextCancelButton = invalid

    ' Driver fake: StartUpNextRetryTimer's idempotency guard sees it alive,
    ' so no node is ever created; StopUpNextRetryTimer just invalidates it.
    g.driverBox = { control: "", duration: 0, repeat: false, ObserveField: sub(field as String, callback as String)
    end sub, UnObserveField: sub(field as String)
    end sub }

    g.top = {
        RemoveChild: sub(node as Object)
        end sub
        Append: sub(node as Object)
        end sub
        FindNode: function(id as String) as Object
            return invalid
        end function
    }
end function

' Event stub for OnApiResponse-consumed ops: mirrors finalizeStateEvent's
' proven function-member-closes-over-its-own-AA pattern.
function upNextRespEvent(payload as Object) as Object
    return {
        getData: function() as Object
            return m.payloadBox
        end function
        payloadBox: payload
    }
end function

function childCloseEvent(childNode as Object) as Object
    return {
        GetNode: function() as Object
            return m.childBox
        end function
        childBox: childNode
    }
end function

' T1 [phlix-roku-006]: a busy shared task must not burn the chain - the
' display intent survives, the live request is untouched, and the drain
' arms the fetch exactly once when the task frees.
sub TestBusyChainKeepsCardIntentNoBurn()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.apiTask.state = "run"
    g.apiTask.request = { op: "inFlight", itemId: "live" } ' a LIVE task request

    ShowUpNextCard()
    ShowUpNextCard() ' re-entrant (finished-state racing the T-10 tick)

    if g.apiTask.request <> invalid then
        ' live request untouched — a burned/overwritten one is the bug
        if g.apiTask.request.op = "inFlight" and g.upNextCardWanted = true and g.upNextCardShown = false and g.upNextPrefetched = false and g.apiTask.control = "" then
            print "HDR-OK BusyChainKeepsCardIntentNoBurn (006: card intent set, item never cleared, live request untouched)"
        else
            stop
        end if
    else
        stop
    end if

    ' Task frees - the drain completes the deferred fetch.
    g.apiTask.state = ""
    DrainUpNextQueue()

    ' Driver law (CHECK11, test side): never two control="run" arms outstanding
    if g.upNextPrefetched = true and g.apiTask.request <> invalid and g.apiTask.request.op = "getNextUp" and g.apiTask.control = "run" then
        print "HDR-OK BusyChainKeepsCardIntentNoBurn (006 drain arms getNextUp once)"
    else
        stop
    end if

    ' A second drain with the latch held arms nothing further: the marker
    ' control survives (a re-issue would overwrite it with "run").
    g.apiTask.control = "armedOnce"
    DrainUpNextQueue()
    if g.apiTask.control = "armedOnce" and g.upNextPrefetched = true and g.apiTask.request <> invalid and g.apiTask.request.op = "getNextUp" then
        print "TestBusyChainKeepsCardIntentNoBurn passed"
    else
        stop
    end if
end sub

' T1b [phlix-roku-028 one-shot]: once presented, the trio of show-arms must
' not restart a running countdown.
sub TestShowUpNextCardIdempotentWhenPresented()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.upNextItem = { media_item_id: "abc123", name: "Next Epsiode" }
    g.upNextCardShown = true
    g.apiTask.state = "run"

    ShowUpNextCard()

    if g.upNextCardShown = true and g.apiTask.request = invalid and g.apiTask.state = "run" and g.upNextItem <> invalid then
        print "TestShowUpNextCardIdempotentWhenPresented passed"
    else
        stop
    end if
end sub

' T2 [phlix-roku-028/029]: the T-60 prefetch response STORES the row and
' threads its resume ticks; the card stays un-presented and the countdown
' is not started.
sub TestPrefetchStoresNoPresentNoCountdown()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    payload = { op: "getNextUp", ok: true, data: { items: [{ media_item_id: "abc123", name: "Next Epsiode", position_ticks: 120000000! }] } }

    OnUpNextResponse(upNextRespEvent(payload))

    if g.upNextItem <> invalid and g.upNextItem.media_item_id = "abc123" and g.upNextResumeSeconds > 11.99 and g.upNextResumeSeconds < 12.01 and g.upNextCardWanted = false and g.upNextCardShown = false and g.apiTask.request = invalid and g.upNextCountdown = 10 then
        print "TestPrefetchStoresNoPresentNoCountdown passed"
    else
        stop
    end if
end sub

' T2b [RT-092 shape law]: a string position_ticks is rejected - the
' resume threads nothing rather than crashing arithmetic.
sub TestStringTicksRejectedByShapeLaw()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    payload = { op: "getNextUp", ok: true, data: { items: [{ media_item_id: "abc123", name: "Next Epsiode", position_ticks: "120000000" }] } }

    OnUpNextResponse(upNextRespEvent(payload))

    if g.upNextItem <> invalid and g.upNextResumeSeconds = 0.0 then
        print "TestStringTicksRejectedByShapeLaw passed"
    else
        stop
    end if
end sub

' T2c [phlix-roku-006 egress]: a TRANSIENT (not-ok) getNextUp response
' releases the fetch latch so the driver can re-arm; the definitive none
' (empty items) path must NOT latch-release... conviction here is release
' only; a follow-up drain proves the re-arm.
sub TestTransientFailureReleasesFetchLatch()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.upNextCardWanted = true
    g.upNextPrefetched = true

    OnUpNextResponse(upNextRespEvent({ op: "getNextUp", ok: false, data: invalid }))

    if g.upNextPrefetched = false then
        print "HDR-OK TransientFailureReleasesFetchLatch (latch released)"
    else
        stop
    end if

    g.apiTask.state = ""
    DrainUpNextQueue()
    if g.apiTask.request <> invalid and g.apiTask.request.op = "getNextUp" and g.upNextPrefetched = true then
        print "TestTransientFailureReleasesFetchLatch passed"
    else
        stop
    end if
end sub

' T3 [phlix-roku-050]: Play Now against a busy task keeps the card alive
' and queues the launch; the drain arms exactly once.
sub TestPlayNowBusyQueuesKeepingCard()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.apiTask.state = "run"
    g.upNextItem = { media_item_id: "abc123", name: "Next Epsiode" }
    g.upNextCard = { visible: true }
    g.upNextCardShown = true

    OnUpNextPlayNow()

    if g.upNextCard.visible = true and g.upNextLaunchWanted = true and g.pendingUpNextItem = invalid and g.apiTask.request = invalid then
        print "HDR-OK PlayNowBusyQueuesKeepingCard (050: card survives the busy press, intent queued)"
    else
        stop
    end if

    g.apiTask.state = ""
    DrainUpNextQueue()

    ' Driver law (CHECK11, test side): never two control="run" arms outstanding
    if g.upNextCard.visible = false and g.upNextLaunchWanted = false and g.pendingUpNextItem <> invalid and g.apiTask.request <> invalid and g.apiTask.request.op = "getItem" and g.apiTask.request.itemId = "abc123" and g.apiTask.control = "run" then
        print "TestPlayNowBusyQueuesKeepingCard passed"
    else
        stop
    end if
end sub

' T3b [RT-091 fence]: with custody in flight a second press cannot
' double-arm - the first arm owns the launch.
sub TestPlayNowDoublePressFence()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.upNextItem = { media_item_id: "abc123", name: "Next Epsiode" }
    g.apiTask.state = "run"
    g.pendingUpNextItem = g.upNextItem ' custody taken

    OnUpNextPlayNow()

    if g.upNextLaunchWanted = false and g.apiTask.request = invalid then
        print "TestPlayNowDoublePressFence passed"
    else
        stop
    end if
end sub

' T4 [phlix-roku-006]: the getItem->getItemPlaybackInfo chain hop must
' survive a busy response handler through the retry driver.
sub TestChainHopSurvivesBusyTask()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.pendingUpNextItem = { media_item_id: "abc123" }
    g.apiTask.state = "run"

    OnUpNextItemResponse({ op: "getItem", ok: true, data: { media_item_id: "abc123", name: "Next Epsiode" } })

    if g.upNextChainLeg = "chain2" and g.pendingUpNextItem <> invalid and g.apiTask.request = invalid then
        print "HDR-OK ChainHopSurvivesBusyTask (006: chain2 parked, not burned)"
    else
        stop
    end if

    g.apiTask.state = ""
    DrainUpNextQueue()

    if g.upNextChainLeg = "" and g.apiTask.request <> invalid and g.apiTask.request.op = "getItemPlaybackInfo" and g.apiTask.request.itemId = "abc123" then
        print "TestChainHopSurvivesBusyTask passed"
    else
        stop
    end if
end sub

' T4b [phlix-roku-006 second half]: the finished-exit CompleteSession
' skip-if-busy re-issues through the driver instead of burning the one
' egress the exit owns; the flag is consumed ONLY when the request fires.
sub TestCompleteSessionBusySkipReIssues()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.apiTask.state = "run"

    CompleteSession()

    if g.sessionCompleteWanted = true and g.sessionCompleteReported = false and g.apiTask.request = invalid then
        print "HDR-OK CompleteSessionBusySkipReIssues (006: egress intent held)"
    else
        stop
    end if

    g.apiTask.state = ""
    DrainUpNextQueue()

    if g.sessionCompleteWanted = false and g.sessionCompleteReported = true and g.apiTask.request <> invalid and g.apiTask.request.op = "completeSession" then
        print "TestCompleteSessionBusySkipReIssues passed"
    else
        stop
    end if
end sub

' T5 [phlix-roku-029, navigation law]: the handoff shell must NOT re-bubble
' requestClose from inside OnChildRequestClose (CHECK27 R2); the driver's
' next tick fires the retirement so the chain collapses to the real owner.
sub TestShellRetireFiresFromDriverTick()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.isUpNextHandoffShell = true

    OnChildRequestClose(childCloseEvent({ isChild: true }))

    if g.top.requestClose = invalid and g.upNextShellOwedRetire = true then
        print "HDR-OK ShellRetireFiresFromDriverTick (029: handler stays local, retire queued)"
    else
        stop
    end if

    OnUpNextRetryTimerFire()

    if g.top.requestClose = true and g.upNextShellOwedRetire = false then
        print "TestShellRetireFiresFromDriverTick passed"
    else
        stop
    end if
end sub

' T5b: a normal parent (never a handoff shell) closing its child does NOT
' self-retire - today's behavior is preserved.
sub TestNonShellChildCloseNeverSelfRetires()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox

    OnChildRequestClose(childCloseEvent({ isChild: true }))

    if g.upNextShellOwedRetire = false and g.top.requestClose = invalid then
        print "TestNonShellChildCloseNeverSelfRetires passed"
    else
        stop
    end if
end sub

' T6 [phlix-roku-050/006]: Cancel retires every deferred intent (a queued
' launch must not fire after the user said no) and drains a final owed
' session completion before closing the scene.
sub TestCancelClearsIntentsAndDrainsCompletion()
    g = GetGlobalAA()
    seedUpNext(g)
    g.upNextRetryTimer = g.driverBox
    g.upNextItem = { media_item_id: "abc123" }
    g.upNextCard = { visible: true }
    g.upNextCardShown = true
    g.upNextLaunchWanted = true
    g.upNextChainLeg = "chain2"
    g.sessionCompleteWanted = true

    OnUpNextCancel()

    if g.upNextItem = invalid and g.upNextLaunchWanted = false and g.upNextChainLeg = "" and g.upNextCard.visible = false and g.upNextRetryTimer = invalid and g.sessionCompleteReported = true and g.apiTask.request <> invalid and g.apiTask.request.op = "completeSession" and g.top.requestClose = true then
        print "TestCancelClearsIntentsAndDrainsCompletion passed"
    else
        stop
    end if
end sub
