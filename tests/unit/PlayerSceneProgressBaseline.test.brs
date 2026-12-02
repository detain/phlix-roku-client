' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneProgressBaseline.test.brs

' ===============================================================
' S-roku-27 [phlix-roku-027] MED - the progress-report throttle
' baseline must not survive a playhead jump. components/Player-
' Scene.brs rides the EXTRA_SOURCES door - one component per
' suite, per the W14L1 name-collision law. The bug class: a
' backward seek left m.lastReportedPosition AHEAD of the playhead,
' so OnPositionUpdate kept position - baseline > 10 false and NO
' resume progress was reported until the old position plus ten
' seconds was passed again - a rewind never reached the server.
' The cure stamps an "invalid" sentinel meaning "report the next
' tick" at the seek, and on the quality-switch resume, and the
' gate grows a sentinel branch. BrightScript `or` is not short-
' circuit, so a combined condition would evaluate position minus
' invalid and Type Mismatch on device - hence the branch form.
' Observation seam: ReportProgress with no API session buffers
' the position verbatim in m.bufferedPosition before any task
' handoff - driving the full handoff would reach
' SecondsToTicks, whose device-correct Double-to-LongInteger
' return coercion brs rejects - measured, the same type-strictness
' family as the EXCLUDED_TESTS entries.
' ===============================================================

sub seedPlayerProgress(g)
    ' Mid-playback state: 300! of a 600! item, last report just landed
    ' at 295!. Every field OnPositionUpdate, SeekRelative and the
    ' ReportProgress entry evaluate is seeded - including the operands
    ' behind `and` chains, which BrightScript evaluates even when the
    ' left side is false.
    g.videoPlayer = { position: 300!, duration: 600! }
    g.lastReportedPosition = 295!
    g.itemId = "media-uuid-s27"
    g.isPlaying = true
    ' Buffering seam: false keeps ReportProgress above its task handoff.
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
end sub

sub TestPlayerSeekRewindInvalidatesReportBaseline()
    ' THE RED-FIRST LEG AT BASE: pre-fix SeekRelative left the stale
    ' 295! baseline in place after rewinding to 20!.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    SeekRelative(-280!)
    assertEqual(g.videoPlayer.seek, 20)
    assertTrue(g.lastReportedPosition = invalid, "a seek must invalidate the progress-report baseline")
    print "TestPlayerSeekRewindInvalidatesReportBaseline passed"
end sub

sub TestPlayerPostSeekFirstTickReports()
    ' The acceptance seam: the FIRST tick after the rewind seek enters
    ' ReportProgress with the new position. Pre-fix it starved: 20!
    ' minus the 295! baseline is negative, the gate never fired, and
    ' bufferedPosition stayed invalid.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    SeekRelative(-280!)
    ev = {
        getData: function() as Float
            return 20!
        end function
    }
    OnPositionUpdate(ev)
    assertEqual(g.waitingForApiSession, true, "the post-seek tick must reach ReportProgress")
    assertEqual(g.bufferedPosition, 20)
    ' The gate re-bases to the reported position when it reports.
    assertEqual(g.lastReportedPosition, 20)
    print "TestPlayerPostSeekFirstTickReports passed"
end sub

sub TestPlayerPostSeekThrottleStillHolds()
    ' The sentinel is a one-shot: once the first post-seek tick re-bases,
    ' the ordinary ten-second throttle law resumes unchanged.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    SeekRelative(-280!)
    ev1 = {
        getData: function() as Float
            return 20!
        end function
    }
    OnPositionUpdate(ev1)
    assertEqual(g.bufferedPosition, 20)
    ev2 = {
        getData: function() as Float
            return 21!
        end function
    }
    OnPositionUpdate(ev2)
    assertEqual(g.bufferedPosition, 20, "one second after a report must not re-report")
    assertEqual(g.lastReportedPosition, 20)
    print "TestPlayerPostSeekThrottleStillHolds passed"
end sub

sub TestPlayerColdStartTenSecondLawKept()
    ' No-regression pin for the untouched cold path - baseline 0, the
    ' Init/Show semantics, reports at the first tick past ten seconds,
    ' not before.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    g.lastReportedPosition = 0
    ev8 = {
        getData: function() as Float
            return 8!
        end function
    }
    OnPositionUpdate(ev8)
    assertEqual(g.bufferedPosition, invalid, "cold start must not report before ten seconds")
    assertEqual(g.waitingForApiSession, false)
    ev15 = {
        getData: function() as Float
            return 15!
        end function
    }
    OnPositionUpdate(ev15)
    assertEqual(g.bufferedPosition, 15)
    assertEqual(g.lastReportedPosition, 15)
    print "TestPlayerColdStartTenSecondLawKept passed"
end sub

sub TestPlayerSeekForwardClampsAndStamps()
    ' The cure rides alongside the existing seek laws, not over them:
    ' forward clamp to duration, the MJ-10 user-seek stamp, and the
    ' same sentinel - fresh reporting after any jump, either way.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    SeekRelative(10000!)
    assertEqual(g.videoPlayer.seek, 600)
    assertTrue(g.lastReportedPosition = invalid)
    assertTrue(g.userSeekInteractMs <> invalid, "MJ-10 seek stamp must survive")
    ' Also seeds the closure: SeekRelative stamps via NowMs from
    ' source/lib/SyncPlayProtocol.brs, and the walker builds the load set
    ' from this file's references only.
    assertTrue(NowMs() <> invalid, "NowMs stays reachable for the component stamp")
    print "TestPlayerSeekForwardClampsAndStamps passed"
end sub
