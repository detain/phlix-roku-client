' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneQualitySwitchGuard.test.brs

' ===============================================================
' S-roku-018 [phlix-roku-019] MED - a PlayHls refusal during a
' quality switch must stand the one-shot switch guard DOWN.
' components/PlayerScene.brs rides the EXTRA_SOURCES door (eighth
' PlayerScene door entry, one-component-per-suite law; the S-roku-27
' ProgressBaseline, S-roku-56 SessionClassification, S-roku-07
' FinalizeOrder, S-roku-12 Trickplay, S-roku-06 UpNext and S-roku-36b/c
' SyncPlay suites own the other seven entries - this file never touches
' them).
'
' The bug class: OnQualitySelected arms m.switchingQuality = true just
' BEFORE it calls PlayHls (the guard must be up across the live content
' reassignment, so OnPlayerStateChange does not misread the firmware's
' transient "stopped" as a real stop and tear the player down). The flag
' is only ever cleared by a NON-"stopped" state transition
' (OnPlayerStateChange: `if state <> "stopped" then ...`). When PlayHls
' REFUSES the url (PlayHlsUrlRefused - invalid / non-string / empty /
' cleartext / scheme-less), it swaps no content, so no transition ever
' arrives to clear it. The guard stayed armed over the corpse of a switch
' that never happened, and the NEXT genuine "stopped" was swallowed by the
' stopped-arm skip (`if m.switchingQuality then return`) - the session was
' never completed and the resume point lost. The cure clears the flag on
' the single refusal leg, which every refusal reason funnels through.
'
' Observation seams (brs-safe per the measured gap families):
'   - the refusal leg posts the no-stream dialog on m.top; seeding m.top
'     invalid makes ShowErrorDialog return at its `scene = invalid` guard,
'     so the leg runs to completion off-device (on device m.top is always
'     a real node). The crown leg restores a plain-AA root for the
'     ClosePlayer teardown walk (the FinalizeOrder g.top precedent).
'   - the refusal dialog's copy rides PlayerCopyText (the S-roku-57 seam):
'     device-identical (the override map exists only under the harness, so
'     PlayerCopyText falls through to the real Translate catalog on
'     device), and it is what lets this leg be driven headlessly at all -
'     at base the raw Translate("common_error") refusal dialog is not even
'     headless-drivable (the LoadLocaleStrings function-object brs crash
'     family), which is part of why this refusal leg was never pinned.
'   - apiSessionReady=false keeps ReportProgress on the buffering leg
'     (returns before SecondsToTicks, the device-coercion brs gap S-roku-27
'     documents); sessionCompleteWanted=false keeps DrainUpNextQueue out of
'     the ClosePlayer walk; every ClosePlayer member guard stays inert
'     (absent members read invalid, `<> invalid` is false) except the
'     unguarded chapterMarkers/pipActive/switchingQuality seeds below.
' ===============================================================

sub seedGuard(g as Object)
    ' Mid-switch state: OnQualitySelected has armed the one-shot guard and is
    ' handing a target url to PlayHls. The seed set mirrors the FinalizeOrder
    ' precedent so the stopped-arm teardown (StopPlayback / CompleteSession /
    ' ClosePlayer) walks clean headlessly.
    g.itemId = "media-uuid-s018"
    g.isPlaying = true
    g.apiSessionReady = false
    g.waitingForApiSession = false
    g.bufferedPosition = 0!
    g.sessionCompleteReported = false
    g.sessionCompleteWanted = false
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
    ' ClosePlayer-walk seeds (FinalizeOrder precedent): unguarded members.
    g.chapterMarkers = []
    g.pipActive = false
    ' The switch guard, armed by OnQualitySelected just before PlayHls.
    g.switchingQuality = true
    ' PlayerCopyText seam: answers the refusal dialog's four catalog keys
    ' without the Translate -> LoadLocaleStrings function-object read (brs
    ' crash family). The override map is harness-only, so the device path
    ' still renders the real catalog (Check 20 existence-pins the keys).
    g.playerWarningCopy = { common_error: "Error", player_err_transcode_no_stream: "Couldn't get this video ready to play.", common_retry: "Retry", common_cancel: "Cancel" }
    ' The refusal leg reaches for ShowErrorDialog, which lives in
    ' source/lib/Utilities.brs - NOT chased by the door-file walker, so this
    ' direct reference seeds it into the load set (the NowMs()/
    ' PlayerPanelCloseFocus closure-pin idiom). scene=invalid returns it
    ' immediately, so the pin itself is inert.
    ShowErrorDialog(invalid, "", "")
    ' The refusal leg neutralises the dialog by seeding m.top invalid.
    g.top = invalid
end sub

function guardStateEvent(s as String) as Object
    return {
        getData: function() as Object
            return m.stateBox
        end function
        stateBox: s
    }
end function

sub TestQualitySwitchRefusalClearsGuard()
    ' THE CURE, core leg: a quality switch armed the guard, then PlayHls
    ' refuses the url. The refusal swaps no content, so no non-"stopped"
    ' transition ever arrives to clear the flag.
    ' RED AT BASE: base never clears on the refusal leg (and its raw
    ' Translate("common_error") dialog crashes the headless interpreter - the
    ' crash is itself the missing-coverage proof); at the cure the flag is
    ' down and the leg runs clean.
    g = GetGlobalAA()
    seedGuard(g)
    PlayHls(invalid)
    assertTrue(g.switchingQuality = false, "a PlayHls refusal must stand the one-shot switch guard down")
    print "TestQualitySwitchRefusalClearsGuard passed"
end sub

sub TestQualitySwitchEmptyUrlRefusalClearsGuard()
    ' The refusal is ONE leg (every reason in PlayHlsUrlRefused funnels
    ' through it), but pin a second reason so a cure that cleared only for
    ' the invalid arm could not pass. "" is refused by the empty-string gate
    ' before any GetServerUrl / IsStreamUrlAdmissible read.
    g = GetGlobalAA()
    seedGuard(g)
    PlayHls("")
    assertTrue(g.switchingQuality = false, "the empty-url refusal must clear the guard too")
    print "TestQualitySwitchEmptyUrlRefusalClearsGuard passed"
end sub

sub TestQualitySwitchRefusalStillReportsNextGenuineStop()
    ' THE ACCEPTANCE, crown leg: after the refusal cleared the guard, the
    ' user's NEXT genuine "stopped" must finalize the session - under the
    ' [S-roku-004, phlix-roku-004] custody law a bare stopped is a
    ' MID-VIDEO signal, so finalizing means the stop write + the resume-
    ' saving report, and NO completion (the old pin asserted
    ' completeSession here; the empty-body complete rode the server's
    ' reached_end=true default and zeroed the very resume row the report
    ' saved - the defect this step cured).
    ' RED AT BASE: the armed guard survives the refusal, so the stopped arm
    ' early-returns and no report is ever issued - the finding's "session
    ' left open, resume lost".
    g = GetGlobalAA()
    seedGuard(g)
    PlayHls(invalid)
    assertTrue(g.switchingQuality = false, "precondition: the refusal cleared the guard")
    ' The refusal probe neutralised the dialog via m.top invalid; the
    ' ClosePlayer teardown walk needs a real root to write requestClose on,
    ' so restore one for the exit leg (device m.top is always a node).
    g.top = {}
    OnPlayerStateChange(guardStateEvent("stopped"))
    assertEqual(g.apiTask.request, invalid, "a mid-video stop sends no complete (S-roku-004)")
    assertTrue(g.sessionCompleteReported = false, "nothing claimed watched on the guard-cleared stop")
    assertTrue(g.bufferedPosition = 240!, "the genuine stop still saves the resume position")
    assertTrue(g.videoPlayer.control = "stop", "the stop is finalized")
    assertEqual(g.top.requestClose, true, "the scene closes after the finalized stop")
    print "TestQualitySwitchRefusalStillReportsNextGenuineStop passed"
end sub

sub TestQualitySwitchGuardStillSuppressesTransientMidSwap()
    ' NO-REGRESSION: the guard still does its REAL job. A transient "stopped"
    ' during an actual (not refused) content swap - the guard armed, PlayHls
    ' never ran its refusal leg - must still be swallowed so the swap is not
    ' torn down. Green at base AND cure: the cure clears ONLY on the refusal
    ' leg, never here.
    g = GetGlobalAA()
    seedGuard(g)
    ' Deliberately no PlayHls call: this is the mid-swap transient the guard
    ' exists to suppress. switchingQuality stays armed.
    OnPlayerStateChange(guardStateEvent("stopped"))
    assertEqual(g.apiTask.request, invalid, "a transient mid-swap stop must NOT finalize the session")
    assertTrue(g.sessionCompleteReported = false, "no completion behind the suppressed transient")
    assertEqual(g.videoPlayer.control, "", "the suppressed transient leaves the player untouched")
    print "TestQualitySwitchGuardStillSuppressesTransientMidSwap passed"
end sub
