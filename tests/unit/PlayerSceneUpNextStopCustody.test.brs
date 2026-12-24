' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneUpNextStopCustody.test.brs

' ===============================================================
' S-roku-002 [phlix-roku-002] HIGH - a firmware "stopped" must
' not run ClosePlayer under the Up Next fallback.
' components/PlayerScene.brs rides the EXTRA_SOURCES door
' (twelfth PlayerScene door entry, one-component-per-suite law; the
' S-roku-27 ProgressBaseline, S-roku-56 SessionClassification,
' S-roku-07 FinalizeOrder, S-roku-12 Trickplay, S-roku-06 UpNext,
' S-roku-36b/c SyncPlay, S-roku-018 QualitySwitchGuard, S-roku-019
' DurationGuard, S-roku-023 ChapterBelt and S-roku-051
' TranscodePollExit suites own the other eleven entries - this file
' never touches them).
'
' The bug class: two arms keep the player open ON PURPOSE at the end
' of an item - the R4.4 end-of-playback fallback (OnPositionUpdate
' runs StopPlayback + ShowUpNextCard once, under a second of material
' left, for the firmware families that never send "finished") and the
' T-10 Up Next card presenter. Both leave the scene interactive so
' the card's OWN close law (OnUpNextCancel / the auto-advance) owns
' the egress. On exactly those firmware the node ALSO emits a real
' state="stopped" around end-of-playback, and the stopped arm ran
' ClosePlayer straight through the visible card: the scene tore down
' under the user's Up Next choice and the countdown died with it -
' the same unexplained ejection R4.4 cured inside the fallback body,
' now arriving from the event side.
'
' The cure mirrors the switchingQuality suppression at the head of
' the same branch and sits beside the error-dialog defer: the stop
' is still FINALIZED (StopPlayback runs above, idempotent per the
' S-roku-07 ordering law, so the final report still goes out), and
' only the EGRESS is skipped when m.endOfPlaybackFallbackFired or
' m.upNextCardShown owns the screen. [S-roku-004, phlix-roku-004]
' re-cast: a bare firmware "stopped" is a MID-VIDEO signal under the
' new custody law, so the stop no longer completes the session -
' these legs pin the stop write + final report and the ABSENCE of
' any complete (the completion belongs to the natural-end arms only).
' The old pins (apiTask.request.op = "completeSession") convicted the
' defect this step cured.
'
' Observation seams (brs-safe per the measured gap families):
'   - the seed set is the QualitySwitchGuard/FinalizeOrder precedent:
'     apiSessionReady=false keeps ReportProgress on its buffering leg
'     (returns before SecondsToTicks, the device-coercion brs gap
'     S-roku-27 documents); sessionCompleteWanted=false keeps
'     DrainUpNextQueue out of the ClosePlayer walk; every ClosePlayer
'     member guard stays inert (absent members read invalid) except
'     the unguarded chapterMarkers/pipActive/switchingQuality seeds.
'   - a plain-AA m.top is the requestClose seam: the suppressed legs
'     assert the key is never written, the closing legs assert it is
'     (device m.top is always a real node).
'   - the error-dialog defer is held closed (errorOverlay.visible
'     false) so every leg convicts the NEW guard, not the old one.
' ===============================================================

sub seedStopCustody(g as Object)
    ' End-of-item state: the node has stopped, the Up Next custody
    ' flags are what each leg sets. Every field the stopped-arm walk
    ' (StopPlayback / CompleteSession / ClosePlayer / OnUpNextCancel)
    ' reads is seeded, including the operands behind `and` chains.
    g.itemId = "media-uuid-s002"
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
        position: 599!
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
    ' Error-dialog state inert: the legs must convict the new guard.
    g.errorOverlay = { visible: false }
    g.errorMessageLabel = invalid
    g.errorOkButton = invalid
    g.errorIsAuth = false
    ' ClosePlayer-walk seeds (FinalizeOrder precedent): unguarded members.
    g.chapterMarkers = []
    g.pipActive = false
    ' The upstream guards this law rides beside: both down, so a leg
    ' that reaches the new arms cannot be silenced by an old one.
    g.switchingQuality = false
    ' The two custody flags - each leg arms exactly the one it pins.
    g.endOfPlaybackFallbackFired = false
    g.upNextCardShown = false
    g.upNextCardWanted = false
    g.upNextLaunchWanted = false
    g.upNextChainLeg = ""
    g.top = {}
end sub

function stopCustodyEvent(s as String) as Object
    return {
        getData: function() as Object
            return m.stateBox
        end function
        stateBox: s
    }
end function

sub TestStopUnderEndFallbackFinalizesButNeverCloses()
    ' THE CURE, core leg: the R4.4 fallback already ran (flag latched)
    ' and the firmware then raises a real "stopped". The session must
    ' still be finalized - the stop write, the trailing report, the
    ' completion - but the scene must stay open: ClosePlayer is the
    ' defect this step owns.
    ' RED AT BASE: base falls through to ClosePlayer and writes
    ' requestClose true under the fallback.
    g = GetGlobalAA()
    seedStopCustody(g)
    g.endOfPlaybackFallbackFired = true
    OnPlayerStateChange(stopCustodyEvent("stopped"))
    assertTrue(g.videoPlayer.control = "stop", "the stop is still finalized under the fallback")
    assertEqual(g.apiTask.request, invalid, "the stopped arm no longer completes (S-roku-004: the fallback arm already claimed the natural end)")
    assertTrue(g.sessionCompleteReported = false, "a bare stopped echo claims nothing")
    assertTrue(g.top.requestClose <> true, "a stopped under the Up Next fallback must not tear the scene down")
    print "TestStopUnderEndFallbackFinalizesButNeverCloses passed"
end sub

sub TestStopWithCardShownNeverCloses()
    ' The seat's second arm: "or the upNext card visible". The card
    ' presented at T-10 with the fallback NOT yet latched (the
    ' firmware that does send its own stop after a countdown), and
    ' the stopped event lands while the card owns the screen. Same
    ' suppression, same finalize.
    ' RED AT BASE: base closes through the visible card.
    g = GetGlobalAA()
    seedStopCustody(g)
    g.upNextCardShown = true
    OnPlayerStateChange(stopCustodyEvent("stopped"))
    assertEqual(g.apiTask.request, invalid, "the card-visible stop finalizes the stop without completing (S-roku-004)")
    assertTrue(g.top.requestClose <> true, "a stopped with the Up Next card shown must not run ClosePlayer")
    print "TestStopWithCardShownNeverCloses passed"
end sub

sub TestStopWithoutUpNextCustodyStillCloses()
    ' NO-REGRESSION: the guard is a custody gate, not a new close law.
    ' Neither flag armed - an ordinary stop mid-item (a transcode
    ' failure, a server-side stop) - and the arm must still run
    ' ClosePlayer exactly as before. Green at base AND cure.
    g = GetGlobalAA()
    seedStopCustody(g)
    OnPlayerStateChange(stopCustodyEvent("stopped"))
    assertEqual(g.apiTask.request, invalid, "an ordinary mid-video stop sends no complete (S-roku-004)")
    assertEqual(g.top.requestClose, true, "an ordinary stop must still close the player")
    print "TestStopWithoutUpNextCustodyStillCloses passed"
end sub

sub TestCardCancelStillExitsAfterASuppressedStop()
    ' THE CROWN: the suppression must not strand the viewer. After
    ' the stopped event is swallowed under the fallback, the card's
    ' own close law still owns the egress - Cancel dismisses and
    ' closes the scene. Red at base is impossible for this leg (base
    ' closes too early, not never); it pins the OTHER half of the
    ' acceptance, that custody passes to the card rather than being
    ' dropped.
    g = GetGlobalAA()
    seedStopCustody(g)
    g.endOfPlaybackFallbackFired = true
    OnPlayerStateChange(stopCustodyEvent("stopped"))
    assertTrue(g.top.requestClose <> true, "precondition: the stopped arm deferred")
    OnUpNextCancel()
    assertEqual(g.top.requestClose, true, "the card's Cancel must still close the scene")
    print "TestCardCancelStillExitsAfterASuppressedStop passed"
end sub
