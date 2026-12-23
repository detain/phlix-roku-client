' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneDurationGuard.test.brs

' ===============================================================
' S-roku-019 [phlix-roku-020] MED - a seek must not be honoured
' while the length is still unknown. components/PlayerScene.brs
' rides the EXTRA_SOURCES door (ninth PlayerScene door entry,
' one-component-per-suite law; the S-roku-27 ProgressBaseline,
' S-roku-56 SessionClassification, S-roku-07 FinalizeOrder, S-roku-12
' Trickplay, S-roku-06 UpNext, S-roku-36b/c SyncPlay and S-roku-018
' QualitySwitchGuard suites own the other eight entries - this file
' never touches them).
'
' The bug class: a Video node reports duration 0 until its HLS
' manifest has parsed, and SeekRelative clamps its target against
' that 0 (`if newPosition > duration then newPosition = duration`).
' Every jump in either direction therefore landed the playhead at
' exactly 0: the viewer was thrown to the start of the film, the
' S-roku-27 report-the-next-tick sentinel was stamped, and the first
' tick behind a now-known length POSTed position 0 to the server -
' overwriting the resume point that had just been restored. The
' pre-manifest window is not theoretical: it is the first few seconds
' of every playback, and the resume seek rides inside it.
'
' The cure ignores the seek while duration <= 0 and says so through
' the scene's existing non-blocking advisory (SetProgressWarning ->
' toast + status label, the S-roku-57 route), speaking the shipped
' "Not ready to play yet" catalog line. Nothing downstream runs: no
' seek write, no report sentinel, no MJ-10 interaction stamp, no
' chapter re-show, no SyncPlay broadcast.
'
' Observation seams (brs-safe per the measured gap families):
'   - the advisory copy rides PlayerCopyText (the S-roku-57 seam):
'     device-identical, since the override map exists only under the
'     harness and the device falls through to the real Translate
'     catalog; CHECK20 existence-pins the literal key.
'   - the toast door on brs has no attachable scene, so SetProgressWarning
'     -> show() queues into GetToastManager()._pending (M-ROKU-17r2
'     pre-attach law). The walker does not chase the door file's outbound
'     refs, so GetToastManager() is named here to load ToastManager.brs
'     and to make the queue an observable (the SessionClassification
'     precedent).
'   - apiSessionReady=false keeps ReportProgress on its buffering leg
'     (it stores the position verbatim and returns before SecondsToTicks,
'     the device-coercion brs gap S-roku-27 documents), so bufferedPosition
'     is the exact value that would have reached the server.
'   - playbackInfo/syncActive stay inert so the chapter re-show and the
'     seek-broadcast legs fall through, as in the ProgressBaseline seed.
' ===============================================================

sub seedDurationGuard(g as Object)
    ' The pre-manifest window: the node is already ticking at the restored
    ' position (300!) but has not reported a length yet, and the last
    ' server-facing report landed at 295!. Every field SeekRelative,
    ' SetProgressWarning and OnPositionUpdate evaluate is seeded - including
    ' the operands behind `and` chains, which BrightScript evaluates even
    ' when the left side is false.
    g.videoPlayer = { position: 300!, duration: 0! }
    g.lastReportedPosition = 295!
    g.itemId = "media-uuid-s019"
    g.isPlaying = true
    ' Buffering seam: keeps ReportProgress above its task handoff.
    g.apiSessionReady = false
    g.waitingForApiSession = false
    g.bufferedPosition = invalid
    g.progressTask = { state: "", control: "", request: invalid }
    g.currentOp = ""
    g.progressBar = invalid
    g.progressTrack = invalid
    g.timeLabel = invalid
    g.skipButton = invalid
    g.chaptersReady = true
    g.chapterLabelIndex = -1
    g.playbackInfo = invalid
    g.apiTask = { state: "", control: "", request: invalid }
    g.upNextPrefetched = true
    g.upNextItem = invalid
    g.endOfPlaybackFallbackFired = true
    g.syncActive = false
    ' Advisory sinks: the panel-owned early return stays closed so the
    ' status label actually receives the copy.
    g.syncPanel = { visible: false }
    g.syncStatusLabel = { text: "", visible: true }
    g.progressWarningText = ""
    ' S-roku-57 headless seam - answers the key without the LoadLocaleStrings
    ' function-object read Translate performs first (brs crash family).
    g.playerWarningCopy = { recordings_not_playable: "Not ready to play yet" }
end sub

function playerTickAt(posSec as Float) as Object
    return {
        getData: function() as Float
            return m.posBox
        end function
        posBox: posSec
    }
end function

sub TestPlayerForwardSeekRefusedWhileDurationUnknown()
    ' THE RED-FIRST LEG AT BASE: 300! + 30! clamps against the unknown
    ' length's 0!, so the node was told to seek to the very start and the
    ' throttle baseline was wiped out.
    g = GetGlobalAA()
    seedDurationGuard(g)
    SeekRelative(30!)
    assertTrue(g.videoPlayer.seek = invalid, "a jump while the length is unknown must not move the playhead")
    assertTrue(g.lastReportedPosition = 295!, "a refused seek must not stamp the report-the-next-tick sentinel")
    print "TestPlayerForwardSeekRefusedWhileDurationUnknown passed"
end sub

sub TestPlayerRewindSeekRefusedWhileDurationUnknown()
    ' The finding's other half - "rewind to start". A backward jump is
    ' already below the clamp's ceiling at base (300! - 30! > 0!), so the
    ' clamp dragged it to 0 exactly as hard as the forward one. Same
    ' refusal, same silence from the seek member.
    g = GetGlobalAA()
    seedDurationGuard(g)
    SeekRelative(-30!)
    assertTrue(g.videoPlayer.seek = invalid, "a rewind while the length is unknown must not move the playhead")
    assertTrue(g.lastReportedPosition = 295!, "a refused rewind must not stamp the sentinel either")
    print "TestPlayerRewindSeekRefusedWhileDurationUnknown passed"
end sub

sub TestPlayerRefusedSeekSpeaksTheNotReadyAdvisory()
    ' The acceptance's affordance half: the ignored key still answers. The
    ' copy is the shipped "not ready to play yet" line, rendered through the
    ' scene's existing non-blocking advisory - status label AND toast -
    ' never a modal over live playback.
    g = GetGlobalAA()
    seedDurationGuard(g)
    GetToastManager()._pending = []
    SeekRelative(30!)
    assertEqual(g.syncStatusLabel.text, "Not ready to play yet", "the refusal must surface on the status label")
    assertEqual(g.progressWarningText, "Not ready to play yet", "the advisory must be remembered for the identity-based clear")
    assertTrue(GetToastManager()._pending.Count() > 0, "the refusal must also ride the toast channel")
    print "TestPlayerRefusedSeekSpeaksTheNotReadyAdvisory passed"
end sub

sub TestPlayerRefusedSeekNeverClobbersTheResumePoint()
    ' THE CROWN LEG: the whole window end to end. Refuse the jump, let the
    ' manifest land, then feed the tick the device would raise - AT THE
    ' POSITION THE SEEK ACTUALLY WROTE. At base that is 0!, the sentinel is
    ' up, and the first post-manifest tick hands the server a resume point
    ' of zero (bufferedPosition is the verbatim value that would have been
    ' POSTed). At the cure no seek was written, so the playhead is still at
    ' the true 300! and the ordinary ten-second throttle law holds it back.
    g = GetGlobalAA()
    seedDurationGuard(g)
    SeekRelative(30!)
    landed = g.videoPlayer.seek
    if landed = invalid then landed = g.videoPlayer.position
    g.videoPlayer.duration = 600!
    OnPositionUpdate(playerTickAt(landed))
    assertTrue(g.bufferedPosition = invalid, "a refused pre-manifest seek must never report a position the viewer did not choose")
    assertTrue(g.waitingForApiSession = false, "the refused seek must leave the progress lane untouched")
    print "TestPlayerRefusedSeekNeverClobbersTheResumePoint passed"
end sub

sub TestPlayerSeekHonouredOnceDurationKnown()
    ' NO-REGRESSION LEG: the guard is a pre-manifest gate, not a new seek
    ' law. Once the length is known the jump lands, clamps, stamps the
    ' sentinel and the MJ-10 interaction mark, and speaks NO advisory -
    ' byte-identical to the ProgressBaseline suite's own expectations.
    g = GetGlobalAA()
    seedDurationGuard(g)
    g.videoPlayer.duration = 600!
    GetToastManager()._pending = []
    SeekRelative(30!)
    assertEqual(g.videoPlayer.seek, 330)
    assertTrue(g.lastReportedPosition = invalid, "an accepted seek still stamps the report-the-next-tick sentinel")
    assertTrue(g.userSeekInteractMs <> invalid, "MJ-10 seek stamp still rides the accepted path")
    ' Also seeds the closure: SeekRelative stamps via NowMs from
    ' source/lib/SyncPlayProtocol.brs, and the walker builds the load set
    ' from this file's references only (the ProgressBaseline pin).
    assertTrue(NowMs() <> invalid, "NowMs stays reachable for the component stamp")
    assertEqual(g.syncStatusLabel.text, "", "an accepted seek must not raise the not-ready advisory")
    assertTrue(GetToastManager()._pending.Count() = 0)
    print "TestPlayerSeekHonouredOnceDurationKnown passed"
end sub

sub TestPlayerShortMediaSeekStillHonoured()
    ' The guard's boundary is `duration <= 0`, not "length looks implausible".
    ' A one-second clip has a KNOWN length, so the jump is honoured and
    ' clamps to the real end - a threshold-shaped guard would refuse this
    ' seek and silently dead the transport keys on the shortest media.
    g = GetGlobalAA()
    seedDurationGuard(g)
    g.videoPlayer.duration = 1!
    GetToastManager()._pending = []
    SeekRelative(30!)
    assertEqual(g.videoPlayer.seek, 1)
    assertTrue(g.lastReportedPosition = invalid)
    assertTrue(g.userSeekInteractMs <> invalid, "the accepted path still stamps the MJ-10 interaction mark")
    assertEqual(g.syncStatusLabel.text, "", "a known length, however short, is never 'not ready'")
    assertTrue(GetToastManager()._pending.Count() = 0)
    print "TestPlayerShortMediaSeekStillHonoured passed"
end sub
