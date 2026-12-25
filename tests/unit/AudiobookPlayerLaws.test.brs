' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/AudiobookPlayerLaws.test.brs

' ===============================================================
' S-roku-020 [phlix-roku-021] MED - AudiobookPlayerScene replayed
' three VOD defects the PlayerScene law already cured, and had no
' key handling at all. components/AudiobookPlayerScene.brs rides
' the EXTRA_SOURCES door (first AudiobookPlayerScene door entry,
' one-component-per-suite law; the shared RemoteKeys.brs alias map
' rides the same door so NormalizeTransportKeyAlias resolves).
'
' The four defect arms this file pins (finding roku-021, merged
' TV-002):
'   1. play + seek in the SAME call (:214-226) - the S-roku-27
'      resume law says the seek must wait for the first "playing"
'      transition, else the node discards it and the book restarts
'      from zero. Cure: park resumeSeconds, apply on "playing".
'   2. unclamped seeks (:318-330) - OnRewind/OnForward wrote
'      position +/- 30 with no ceiling or floor. Cure: one
'      SeekRelative choke clamped to [0, duration] with the
'      S-roku-019 pre-manifest guard.
'   3. progress saved ONLY in ClosePlayer (:383-453) - a crash or
'      power pull lost the resume point. Cure: the periodic
'      throttled POST in OnPositionUpdate (the PlayerScene
'      ten-second + sentinel law).
'   4. no OnKeyEvent at all - the remote transport keys were dead
'      on this surface. Cure: the PlayerScene transport key map
'      (back/play/pause/rewind/fastforward/left/right/replay)
'      behind the S-roku-55 alias normalizer.
'
' Observation seams (brs-safe): every leg seeds m as the global AA
' (the top-level `m` in the harness program) with plain-object
' fakes, and routes around the Translate-family wall by seeding
' playPauseButton/chapterLabel/timeLabel = invalid so no locale
' read is reached (the PlayerSceneDurationGuard precedent). None
' of these legs calls Init, so no CreateObject/roSGNode is touched.
' ===============================================================

sub seedAudiobookPlayer(g as Object)
    ' A loaded, ticking book: the node is playing at 100! of a 200!
    ' stream. Every field the four cures evaluate is seeded -
    ' including the operands behind `and`/`or` chains, which
    ' BrightScript evaluates even when the short-circuit would skip
    ' them on the device.
    g.audioPlayer = { position: 100!, duration: 200!, seek: invalid, control: "", audioContent: invalid }
    g.top = { requestClose: invalid }
    g.itemId = "book-uuid-s020"
    g.isPlaying = true
    g.chapters = []
    g.currentChapterIndex = 0
    g.savedPositionMs = 0
    g.savedChapterIndex = 0
    g.resumeSeconds = 0
    g.resumeApplied = false
    g.lastReportedPosition = 0
    g.progressTask = { state: "", control: "", request: invalid }
    ' invalid on every UI sink: keeps FormatTime/Translate/UpdateChapterLabel
    ' off the executed path (the brs locale wall).
    g.timeLabel = invalid
    g.durationLabel = invalid
    g.progressBar = invalid
    g.chapterLabel = invalid
    g.playPauseButton = invalid
    g.loadingLabel = invalid
end sub

function stateEvent(s as String) as Object
    return {
        getData: function() as String
            return m.sBox
        end function
        sBox: s
    }
end function

function positionTickAt(posSec as Float) as Object
    return {
        getData: function() as Float
            return m.posBox
        end function
        posBox: posSec
    }
end function

' --- cure 1: play, then seek-on-playing (S-roku-27 resume law) ---------

sub TestAudiobookStartPlaybackParksResumeSeek()
    ' THE RED-FIRST LEG AT BASE: StartPlaybackWithUrl used to write
    ' control="play" AND seek in the same call, so the resume seek
    ' raced the content load and was discarded. The cure parks it in
    ' m.resumeSeconds and leaves the seek member untouched.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.pendingAudiobook = { title: "Dune", author: "Herbert" }
    g.savedPositionMs = 120000
    StartPlaybackWithUrl("https://example.invalid/dune.mp3")
    assertTrue(g.audioPlayer.seek = invalid, "the resume seek must not be written in the play call")
    assertEqual(g.resumeSeconds, 120)
    assertFalse(g.resumeApplied, "the parked seek is not yet applied")
    assertEqual(g.audioPlayer.control, "play")
    print "TestAudiobookStartPlaybackParksResumeSeek passed"
end sub

sub TestAudiobookResumeSeekAppliesOnFirstPlaying()
    ' The apply half: the FIRST "playing" transition lands the parked
    ' seek once (content loaded, the write survives) and stamps the
    ' report-the-next-tick sentinel.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.resumeSeconds = 120!
    g.resumeApplied = false
    g.lastReportedPosition = 90!
    OnPlayerStateChange(stateEvent("playing"))
    assertEqual(g.audioPlayer.seek, 120)
    assertTrue(g.resumeApplied, "the resume must latch applied")
    assertTrue(g.lastReportedPosition = invalid, "the resume seek invalidates the throttle baseline")
    print "TestAudiobookResumeSeekAppliesOnFirstPlaying passed"
end sub

sub TestAudiobookResumeSeekIsOneShot()
    ' The resumeApplied guard: a LATER "playing" (pause/resume, a
    ' re-buffer) must NOT re-seek back to the saved position - that
    ' would yank the listener backward mid-book.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.resumeSeconds = 120!
    g.resumeApplied = false
    OnPlayerStateChange(stateEvent("playing"))
    ' Wipe the seek member so a second application would be visible.
    g.audioPlayer.seek = invalid
    OnPlayerStateChange(stateEvent("playing"))
    assertTrue(g.audioPlayer.seek = invalid, "the resume seek rides the FIRST playing transition only")
    print "TestAudiobookResumeSeekIsOneShot passed"
end sub

' --- cure 2: clamped seeks (S-roku-019 duration guard + clamp) ---------

sub TestAudiobookForwardSeekClampsToDuration()
    ' THE RED-FIRST LEG AT BASE: OnForward wrote position + 30 with no
    ' ceiling, so a jump near the tail seeked past the end. The cure
    ' clamps to the known duration.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.audioPlayer.position = 190!
    SeekRelative(30!)
    assertEqual(g.audioPlayer.seek, 200)
    print "TestAudiobookForwardSeekClampsToDuration passed"
end sub

sub TestAudiobookRewindSeekClampsToZero()
    ' The floor half: OnRewind at the head of the book used to seek
    ' negative. The cure clamps at 0.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.audioPlayer.position = 10!
    SeekRelative(-30!)
    assertEqual(g.audioPlayer.seek, 0)
    print "TestAudiobookRewindSeekClampsToZero passed"
end sub

sub TestAudiobookSeekRefusedWhileDurationUnknown()
    ' The S-roku-019 pre-manifest guard mirrored: an Audio node
    ' reports duration 0 until its stream metadata lands, and the
    ' clamp would take that 0 as the ceiling and throw the listener
    ' to the start. The jump is ignored while the length is unknown
    ' and the throttle baseline is left intact.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.audioPlayer.duration = 0!
    g.lastReportedPosition = 95!
    SeekRelative(30!)
    assertTrue(g.audioPlayer.seek = invalid, "a jump while the length is unknown must not move the playhead")
    assertEqual(g.lastReportedPosition, 95)
    print "TestAudiobookSeekRefusedWhileDurationUnknown passed"
end sub

sub TestAudiobookAcceptedSeekStampsSentinel()
    ' The S-roku-27 baseline law: an accepted seek stamps the report-
    ' the-next-tick sentinel so the server learns the seeked position
    ' immediately instead of waiting out the stale baseline plus ten
    ' seconds.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.lastReportedPosition = 100!
    SeekRelative(30!)
    assertEqual(g.audioPlayer.seek, 130)
    assertTrue(g.lastReportedPosition = invalid, "an accepted seek stamps the sentinel")
    print "TestAudiobookAcceptedSeekStampsSentinel passed"
end sub

' --- cure 3: periodic progress POST (not ClosePlayer-only) -------------

sub TestAudiobookPeriodicProgressPostsOnSentinelTick()
    ' THE RED-FIRST LEG AT BASE: OnPositionUpdate never reached the
    ' server; progress saved ONLY from ClosePlayer, so a crash lost
    ' the resume point. The cure POSTs on the sentinel tick.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.audioPlayer.position = 150!
    g.lastReportedPosition = invalid
    OnPositionUpdate(positionTickAt(150!))
    assertEqual(g.progressTask.control, "run")
    assertEqual(g.lastReportedPosition, 150)
    print "TestAudiobookPeriodicProgressPostsOnSentinelTick passed"
end sub

sub TestAudiobookPeriodicProgressThrottledUnderTenSeconds()
    ' The throttle half: a tick within ten seconds of the last report
    ' must NOT POST (the position-seconds law, no 32-bit tick math).
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.audioPlayer.position = 152!
    g.lastReportedPosition = 150!
    OnPositionUpdate(positionTickAt(152!))
    assertEqual(g.progressTask.control, "")
    assertEqual(g.lastReportedPosition, 150)
    print "TestAudiobookPeriodicProgressThrottledUnderTenSeconds passed"
end sub

sub TestAudiobookPeriodicProgressPostsPastTenSeconds()
    ' Past the ten-second window the report resumes.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.audioPlayer.position = 165!
    g.lastReportedPosition = 150!
    OnPositionUpdate(positionTickAt(165!))
    assertEqual(g.progressTask.control, "run")
    assertEqual(g.lastReportedPosition, 165)
    print "TestAudiobookPeriodicProgressPostsPastTenSeconds passed"
end sub

sub TestAudiobookNoProgressPostBeforeDurationKnown()
    ' The POST leg lives inside the duration > 0 guard on purpose: a
    ' tick before the length is known is the S-roku-019 clobber window
    ' and a POST there would overwrite the stored resume point with a
    ' pre-manifest near-zero position. Sentinel up, duration 0 -> no
    ' report.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.audioPlayer.duration = 0!
    g.audioPlayer.position = 0!
    g.lastReportedPosition = invalid
    OnPositionUpdate(positionTickAt(0!))
    assertEqual(g.progressTask.control, "")
    print "TestAudiobookNoProgressPostBeforeDurationKnown passed"
end sub

' --- cure 4: transport keys routed (PlayerScene key map) ---------------

sub TestAudiobookRewindKeyRoutesSeek()
    ' THE RED-FIRST LEG AT BASE: grep OnKeyEvent in the file was zero
    ' - the remote did nothing on this surface. The cure routes
    ' "rewind" to the clamped 30 s jump.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    handled = OnKeyEvent("rewind", true)
    assertTrue(handled, "the rewind key must be consumed")
    assertEqual(g.audioPlayer.seek, 70)
    print "TestAudiobookRewindKeyRoutesSeek passed"
end sub

sub TestAudiobookAliasKeyRoutesSeek()
    ' The S-roku-55 boundary law: the legacy/ECP alias "fwd" is
    ' normalized ONCE onto the current arm name "fastforward" before
    ' the arms, so an alias-delivering remote drives the same code.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    handled = OnKeyEvent("fwd", true)
    assertTrue(handled, "the legacy fwd alias must normalize and be consumed")
    assertEqual(g.audioPlayer.seek, 130)
    print "TestAudiobookAliasKeyRoutesSeek passed"
end sub

sub TestAudiobookPlayKeyToggles()
    ' "play" rides the shared OnPlayPause toggle: a playing book
    ' pauses.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    g.isPlaying = true
    handled = OnKeyEvent("play", true)
    assertTrue(handled)
    assertEqual(g.audioPlayer.control, "pause")
    print "TestAudiobookPlayKeyToggles passed"
end sub

sub TestAudiobookBackKeyRequestsClose()
    ' "back" routes through the scene's own OnBackPressed choke (the
    ' requestClose contract, never the top's Close method).
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    handled = OnKeyEvent("back", true)
    assertTrue(handled)
    assertTrue(g.top.requestClose = true, "back must raise requestClose")
    print "TestAudiobookBackKeyRequestsClose passed"
end sub

sub TestAudiobookUnarmedKeyNotHandled()
    ' The S-roku-55 refusal law: a key with no arm (info - this scene
    ' has no detail overlay) is NOT consumed and NOT invented onto
    ' other behavior. And a release (press=false) is never handled.
    g = GetGlobalAA()
    seedAudiobookPlayer(g)
    handled = OnKeyEvent("info", true)
    assertFalse(handled, "an unarm'd key must pass through, not be invented")
    assertTrue(g.audioPlayer.seek = invalid, "the unarm'd key must not move the playhead")
    release = OnKeyEvent("rewind", false)
    assertFalse(release, "a key release is never handled")
    print "TestAudiobookUnarmedKeyNotHandled passed"
end sub
