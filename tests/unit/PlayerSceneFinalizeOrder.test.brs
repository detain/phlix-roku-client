' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneFinalizeOrder.test.brs

' ===============================================================
' S-roku-07 [phlix-roku-008, phlix-roku-009] HIGH - playback
' finalize ordering + error-overlay survival.
' components/PlayerScene.brs rides the EXTRA_SOURCES door (third
' PlayerScene door entry, one-component-per-suite law; the S-roku-27
' ProgressBaseline and S-roku-56 SessionClassification suites own the
' other two entries, this file never touches them).
'
' 008, the ghost Continue-Watching row: StopPlayback issued
' CompleteSession() (on m.apiTask) FIRST and the final ReportProgress
' (on m.progressTask) second. Two independent connections, no ordering
' guarantee: the progress UPSERT lands after /complete zeroed the row
' and re-materialises it as 'playing'. Cure is a pair:
'   (a) StopPlayback issues the report before the completion, and
'   (b) ReportProgress gains the suppression gate (returns once
'       sessionCompleteReported is armed) so NO trailing write - the
'       state="stopped" observer's second StopPlayback, residual
'       position ticks, late buffered flushes - can land behind the
'       completion.
' The gate is what makes the ordering observable: it is armed by the
' completion itself, so a re-swap (complete first) starves the final
' report (bufferedPosition stays 0) - convicted by T1's bump leg.
'
' 009, the dialog destroyed unread: the error paths (ShowProgressAuth
' Error/ShowAccessError/ShowStreamLimitError) run StopPlayback() then
' post the modal; the firmware's ASYNC state="stopped" event then ran
' the stopped arm, whose ClosePlayer set requestClose - the scene popped
' and the dialog died before the user read the reason. Cure: the stopped
' arm and OnBackPressed check IsErrorDialogVisible(); while the dialog
' owns the screen the stop stays finalized but the egress waits for the
' dismissal (OnErrorOkPressed routes close for plain errors, the sign-in
' ceremony for the auth one - both an explained stop).
'
' Observation seams (brs-safe per the measured gap families):
'   - apiSessionReady=false keeps ReportProgress on the buffering leg,
'     which returns before the task handoff -> no SecondsToTicks
'     (device-coercion brs gap documented by S-roku-27).
'   - errorMessageLabel/errorOkButton seeded invalid; nothing here
'     enters Translate -> LoadLocaleStrings (function-object brs gap).
'   - m.top is a plain AA: the ClosePlayer tail only WRITES
'     requestClose (ProgressBaseline g.top precedent); videoPlayer/
'     apiTask/progressTask carry a no-op UnObserveField member for the
'     ClosePlayer teardown walk (AdminScanRoutines precedent).
'   - T3/T4 seed every unguarded member the ClosePlayer walk needs:
'     chapterMarkers=[] (unguarded for-each), pipActive=false and
'     switchingQuality=false (unguarded truthiness); all remaining node
'     members stay ABSENT - a missing m.foo reads invalid, and invalid
'     <> invalid is false, so each `<> invalid` guard skips its block.
'   - the auth OK route walks m.top.GetParent()/HasMethod("OnLogout")/
'     OnLogout(); T6 seeds exactly that trio (GetGlobalAA stamp, the
'     AdminScanRoutines observation idiom).
'
' [S-roku-004, phlix-roku-004] COMPLETION CUSTODY legs ride this door (the
' ordering law lives in the same bodies): StopPlayback used to issue
' CompleteSession on EVERY stop, and because the wire body rode empty while
' the server SessionController DEFAULTS reached_end TRUE on an absent flag,
' every mid-video BACK exit marked the item watched and zeroed the resume
' point the final report had just saved. The completion now belongs to the
' two natural-end arms only (state="finished" and the R4.4 fallback), each
' running StopPlayback THEN CompleteSession so the S-roku-07 ordering law
' holds at the call site, and the request names media_item_id + an
' EXPLICIT reached_end:true on the wire. Mid-video exits (BACK, the
' firmware "stopped" echo, the error dialogs) report and stop - never
' complete.
' ===============================================================

sub seedFinalize(g as Object)
    ' Playback mid-run: session not yet ready so the report buffers.
    g.itemId = "media-uuid-s07"
    g.isPlaying = true
    g.apiSessionReady = false
    g.waitingForApiSession = false
    g.bufferedPosition = 0!
    g.sessionCompleteReported = false
    g.currentOp = ""
    g.progressConsecutiveFailures = 0
    g.progressFailuresBeforeWarning = 3
    g.videoPlayer = {
        position: 240!
        duration: 600!
        control: ""
        UnObserveField: sub(field as String)
        end sub
    }
    g.apiTask = {
        state: ""
        control: ""
        request: invalid
        UnObserveField: sub(field as String)
        end sub
    }
    g.progressTask = {
        state: ""
        control: ""
        request: invalid
        UnObserveField: sub(field as String)
        end sub
    }
    ' Error-dialog state inert unless a test arms it.
    g.errorOverlay = { visible: false }
    g.errorMessageLabel = invalid
    g.errorOkButton = invalid
    g.errorIsAuth = false
    ' ClosePlayer-walk seeds (see header note).
    g.switchingQuality = false
    g.chapterMarkers = []
    g.pipActive = false
    g.top = {}
end sub

function finalizeStateEvent(s as String) as Object
    return {
        getData: function() as Object
            return m.stateBox
        end function
        stateBox: s
    }
end function

sub TestPlayerStopPlaybackReportsFinalPositionBeforeComplete()
    ' 008 ordering leg, re-cast for the S-roku-004 custody split: the
    ' natural-end arm runs StopPlayback and THEN CompleteSession — the
    ' report must reach the buffer while the completion flag is still
    ' down, and the completion must be the LAST finalize write issued.
    ' StopPlayback itself no longer completes (base did, and every mid-
    ' video exit rode with it — convicted by the no-complete pin below).
    g = GetGlobalAA()
    seedFinalize(g)
    StopPlayback()
    ' (numeric legs use the truth-compare form: assertEqual's mismatch print
    ' path adds the boxed values, and String+Float is a MEASURED brs-side
    ' fault of the prelude's ToCompareText — the device-coercion family.)
    assertTrue(g.bufferedPosition = 240!, "final report issued before completion armed the gate")
    assertEqual(g.apiTask.request, invalid, "StopPlayback no longer issues the completion (S-roku-004)")
    assertTrue(g.sessionCompleteReported = false, "the stop itself claims nothing")
    assertEqual(g.videoPlayer.control, "stop")
    ' The natural-end arm's second call: completion rides apiTask LAST,
    ' naming the media item and an EXPLICIT reached_end:true (the server
    ' defaults the flag true on an absent body — silence is a claim).
    CompleteSession()
    assertEqual(g.apiTask.request.op, "completeSession", "completion rides apiTask as the LAST finalize write")
    assertEqual(g.apiTask.request.mediaItemId, "media-uuid-s07", "the wire names the media item")
    assertTrue(g.apiTask.request.reachedEnd = true, "reached_end sent EXPLICITLY true")
    assertEqual(g.apiTask.control, "run")
    assertTrue(g.sessionCompleteReported)
    ' Firmware echo: position moved, completion already reported.
    g.videoPlayer.position = 300!
    g.apiTask.request = invalid
    g.apiTask.control = ""
    StopPlayback()
    assertTrue(g.bufferedPosition = 240!, "no trailing progress write may land behind /complete")
    assertEqual(g.apiTask.request, invalid, "completion stays single-shot")
    print "TestPlayerStopPlaybackReportsFinalPositionBeforeComplete passed"
end sub

sub TestPlayerNoProgressWriteAfterCompletion()
    ' 008 suppression gate, direct leg: completion already reported for
    ' this item (e.g. the error-path StopPlayback ran first) - any later
    ' progress write, whatever the position, must be refused outright.
    ' RED AT BASE: base buffers 300 and arms waitingForApiSession, and
    ' OnProgressResponse will flush that ghost once the session lands.
    g = GetGlobalAA()
    seedFinalize(g)
    g.sessionCompleteReported = true
    g.videoPlayer.position = 300!
    StopPlayback()
    assertTrue(g.waitingForApiSession = false, "no buffered progress after completion")
    assertTrue(g.bufferedPosition = 0!, "trailing write refused - ghost row impossible")
    assertEqual(g.videoPlayer.control, "stop", "the video stop itself is unaffected")
    assertEqual(g.apiTask.control, "", "CompleteSession guard keeps the double-send out")
    print "TestPlayerNoProgressWriteAfterCompletion passed"
end sub

sub TestPlayerStoppedArmKeepsDialogUntilDismissed()
    ' 009: the async firmware "stopped" event behind an error dialog
    ' finalizes playback but must NOT pop the scene - the user has to
    ' read the reason. RED AT BASE: base closes immediately (requestClose
    ' true arrives before any dismissal).
    g = GetGlobalAA()
    seedFinalize(g)
    g.errorOverlay = { visible: true }
    OnPlayerStateChange(finalizeStateEvent("stopped"))
    assertEqual(g.top.requestClose, invalid, "close deferred while the error dialog is visible")
    assertTrue(g.errorOverlay.visible, "the dialog survives the stopped event")
    assertEqual(g.videoPlayer.control, "stop", "the stop is still finalized")
    ' Dismissal routes the egress normally (non-auth dialog -> ClosePlayer).
    OnErrorOkPressed()
    assertTrue(g.errorOverlay.visible = false, "dismissal hides the dialog")
    assertEqual(g.top.requestClose, true, "close happens only after dismissal")
    print "TestPlayerStoppedArmKeepsDialogUntilDismissed passed"
end sub

sub TestPlayerStoppedArmClosesWithoutDialog()
    ' No-regression pin (green at base AND cure): the ordinary stop -
    ' no dialog on screen - still closes via the stopped arm.
    g = GetGlobalAA()
    seedFinalize(g)
    OnPlayerStateChange(finalizeStateEvent("stopped"))
    assertEqual(g.top.requestClose, true, "bare stopped event still tears down")
    print "TestPlayerStoppedArmClosesWithoutDialog passed"
end sub

sub TestPlayerBackAgainstDialogDismissesFirst()
    ' 009 BACK leg: BACK dismisses the frontmost surface (C03 panel-
    ' unwind law). With the modal error dialog up, BACK runs the OK
    ' routing instead of tearing the scene down past it.
    ' RED AT BASE: base pops through the dialog - overlay stays visible
    ' while requestClose fires.
    g = GetGlobalAA()
    seedFinalize(g)
    g.errorOverlay = { visible: true }
    ' Real dialog producers (ShowProgressAuthError / ShowAccessError /
    ' ShowStreamLimitError) all run StopPlayback() before posting the
    ' overlay - mirror that precondition so the exit-finalization leg
    ' asserts the state the dialog actually lives on top of.
    StopPlayback()
    OnBackPressed()
    assertTrue(g.errorOverlay.visible = false, "BACK dismisses the dialog it was pointed at")
    assertEqual(g.top.requestClose, true, "non-auth BACK still exits after the dismissal")
    assertEqual(g.videoPlayer.control, "stop", "playback stays finalized across the dismissal exit")
    print "TestPlayerBackAgainstDialogDismissesFirst passed"
end sub

sub TestPlayerBackAgainstAuthDialogRunsLogoutCeremony()
    ' 009 auth leg, the finding's headline UX: token expiring mid-play
    ' ejects to the sign-in surface (root OnLogout ceremony, the same
    ' routing OK uses) - an EXPLAINED stop, never a silent pop.
    ' RED AT BASE three ways: base BACK ignores the dialog (visible
    ' stays true, requestClose fires, OnLogout never runs).
    g = GetGlobalAA()
    seedFinalize(g)
    g.errorOverlay = { visible: true }
    g.errorIsAuth = true
    g.logoutSeen = false
    g.top = {
        GetParent: function() as Object
            return invalid
        end function
        HasMethod: function(name as String) as Boolean
            return name = "OnLogout"
        end function
        OnLogout: sub()
            GetGlobalAA().logoutSeen = true
        end sub
    }
    OnBackPressed()
    assertTrue(g.logoutSeen, "auth dialog BACK runs the sign-in ceremony")
    assertTrue(g.errorOverlay.visible = false, "the dialog is dismissed on the way out")
    assertEqual(g.top.requestClose, invalid, "the auth route never rides requestClose")
    print "TestPlayerBackAgainstAuthDialogRunsLogoutCeremony passed"
end sub

' =================================================================
' [S-roku-004, phlix-roku-004] COMPLETION CUSTODY legs: mid-video
' exits report and stop but NEVER complete (the empty-body complete
' rode the server's reached_end=true default and zeroed the resume
' row); the two natural-end arms complete with an EXPLICIT
' reached_end:true, issued after the stop's final report.
' =================================================================

sub TestPlayerMidVideoBackExitNeverCompletes()
    ' The seat's headline acceptance, mid-video leg: BACK at 240s of 600s
    ' sends the final report (resume survives at the playhead) and NO
    ' completion at all. RED AT BASE: base StopPlayback armed
    ' completeSession on this exit and the item left Continue Watching
    ' marked watched.
    g = GetGlobalAA()
    seedFinalize(g)
    OnBackPressed()
    assertTrue(g.bufferedPosition = 240!, "the exit still saves the resume position")
    assertEqual(g.apiTask.request, invalid, "a mid-video exit sends no complete")
    assertTrue(g.sessionCompleteReported = false, "no completion claimed for a stopped-early exit")
    assertEqual(g.videoPlayer.control, "stop")
    assertEqual(g.top.requestClose, true, "the exit itself still tears down normally")
    print "TestPlayerMidVideoBackExitNeverCompletes passed"
end sub

sub TestPlayerStoppedArmNeverCompletes()
    ' The firmware "stopped" echo (a transcode failure, a server-side
    ' stop) is a mid-video signal too: finalize the stop + report, never
    ' complete. RED AT BASE: base completed here.
    g = GetGlobalAA()
    seedFinalize(g)
    OnPlayerStateChange(finalizeStateEvent("stopped"))
    assertTrue(g.bufferedPosition = 240!, "the stop still reports the playhead")
    assertEqual(g.apiTask.request, invalid, "the stopped arm no longer completes (S-roku-004)")
    assertTrue(g.sessionCompleteReported = false, "nothing claimed watched on a bare stop")
    assertEqual(g.top.requestClose, true, "the egress law is untouched (T4 precedent)")
    print "TestPlayerStoppedArmNeverCompletes passed"
end sub

sub TestPlayerFinishedArmCompletesWithExplicitReachedEnd()
    ' Natural end, firmware path: state="finished" runs StopPlayback THEN
    ' CompleteSession - the report lands while the flag is down (ordering
    ' law preserved at the call site) and the request carries
    ' media_item_id + an EXPLICIT reached_end:true. upNextCardShown is
    ' pre-armed so ShowUpNextCard's one-shot guard keeps the getNextUp
    ' fetch from overwriting the completion on the request seam.
    g = GetGlobalAA()
    seedFinalize(g)
    g.upNextCardShown = true
    OnPlayerStateChange(finalizeStateEvent("finished"))
    assertTrue(g.bufferedPosition = 240!, "final report issued before the completion")
    assertEqual(g.apiTask.request.op, "completeSession", "the natural end completes")
    assertEqual(g.apiTask.request.mediaItemId, "media-uuid-s07", "the wire names the media item")
    assertTrue(g.apiTask.request.reachedEnd = true, "reached_end sent EXPLICITLY true at the natural end")
    assertTrue(g.sessionCompleteReported)
    assertEqual(g.top.requestClose, invalid, "the scene stays open for the Up Next card")
    print "TestPlayerFinishedArmCompletesWithExplicitReachedEnd passed"
end sub

function finalizePositionEvent(p as Float) as Object
    ' The Float-formal return is load-bearing (the DurationGuard playerTickAt
    ' precedent): an `as Object` getData hands back a BOXED roFloat, and the
    ' brs harness faults `position / duration` on it ("Attempting to dividie
    ' non-numeric values", measured) where the device unboxes silently.
    return {
        getData: function() as Float
            return m.posBox
        end function
        posBox: p
    }
end function

sub TestPlayerEndFallbackCompletesAfterFinalReport()
    ' Natural end, R4.4 fallback path (the firmware families that never
    ' send "finished"): a position tick under a second of material left
    ' latches the one-shot, runs StopPlayback THEN CompleteSession THEN
    ' ShowUpNextCard - completion explicit, scene open. RED AT BASE:
    ' base issued the completion from inside StopPlayback and this leg's
    ' request-field pins (reachedEnd explicit) could not exist.
    ' Seed notes: upNextPrefetched/upNextItem/upNextCardShown keep the
    ' 60s-fetch and T-10 presenter legs quiet (both ride the shared
    ' apiTask seam); chaptersReady skips the chapter build; the chrome
    ' nodes read invalid (absent) so their update legs no-op.
    g = GetGlobalAA()
    seedFinalize(g)
    g.chaptersReady = true
    g.lastReportedPosition = invalid
    g.upNextPrefetched = true
    g.upNextItem = { media_item_id: "next-uuid-s04" }
    g.upNextCardShown = true
    g.endOfPlaybackFallbackFired = false
    g.videoPlayer.position = 599.5!
    g.videoPlayer.duration = 600!
    OnPositionUpdate(finalizePositionEvent(599.5!))
    assertTrue(g.endOfPlaybackFallbackFired, "the real-end latch fired")
    assertTrue(g.bufferedPosition = 599.5!, "the end tick and the stop's final report both land")
    assertEqual(g.apiTask.request.op, "completeSession", "the fallback completes the session")
    assertEqual(g.apiTask.request.mediaItemId, "media-uuid-s07", "the wire names the media item")
    assertTrue(g.apiTask.request.reachedEnd = true, "reached_end sent EXPLICITLY true at the natural end")
    assertTrue(g.sessionCompleteReported)
    assertEqual(g.top.requestClose, invalid, "the fallback never tears the scene down")
    print "TestPlayerEndFallbackCompletesAfterFinalReport passed"
end sub
