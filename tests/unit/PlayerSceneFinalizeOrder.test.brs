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
    ' 008 ordering leg: the first StopPlayback issues BOTH writes - the
    ' final position reaches the buffer (report ran while the completion
    ' flag was still down) and the completion request lands on apiTask.
    ' Bump leg: with the completion armed, a second stop (the firmware
    ' "stopped" echo) must NOT re-issue progress at the new position -
    ' base (no gate) buffers 300 here, red at base by this pin too.
    g = GetGlobalAA()
    seedFinalize(g)
    StopPlayback()
    ' (numeric legs use the truth-compare form: assertEqual's mismatch print
    ' path adds the boxed values, and String+Float is a MEASURED brs-side
    ' fault of the prelude's ToCompareText - the device-coercion family.)
    assertTrue(g.bufferedPosition = 240!, "final report issued before completion armed the gate")
    assertEqual(g.apiTask.request.op, "completeSession", "completion rides apiTask as the LAST finalize write")
    assertEqual(g.apiTask.control, "run")
    assertTrue(g.sessionCompleteReported)
    assertEqual(g.videoPlayer.control, "stop")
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
