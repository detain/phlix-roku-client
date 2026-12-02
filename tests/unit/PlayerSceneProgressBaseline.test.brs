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
' r1 follow-up: the same law had to reach the direct-seek sites that
' bypass SeekRelative - the chapter picker (OnChapterSelected) and the
' SyncPlay follower arms (ApplyRemotePlayback play/pause/seek, the MJ-10
' retry, the MJ-9 group anchor). The two legs below convict both families
' red at the parent; the remote-seek leg rides the notice-sink guard at
' the ApplyRemotePlayback seek arm (Translate()'s locale cache is
' function-object state - the EXCLUDED_TESTS family the harness carries -
' so its copy argument must not be evaluated when neither notice sink
' exists; on the shipped scene both do and the notice lands unchanged).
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

sub TestPlayerChapterPickRewindInvalidatesReportBaseline()
    ' S-roku-27 r1 issue 1: the chapter picker seeks DIRECTLY (it bypasses
    ' SeekRelative), so a backward pick from 300! to chapter start 60 left
    ' the 295! baseline ahead of the playhead - rewind starvation, same bug
    ' class. Pre-fix this leg is red on the stamp and on the acceptance tick.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    g.chapterIds = [60, 300]
    g.trackListPanelOpen = true
    g.trackListPanel = invalid
    g.settingsPanelOpen = false
    g.top = {
        SetFocus: function(on as Boolean) as Integer
            return 0
        end function
    }
    ' PlayerScene.brs rides the EXTRA_SOURCES door and is NOT walked by the
    ' symbol index; CloseTrackListPanel calls PlayerPanelCloseFocus from
    ' source/player/PanelStack.brs, so the direct reference below seeds it
    ' into the load set (same law as the NowMs() pin above) AND pins the
    ' focus answer this leg takes - settings closed means sceneRoot.
    assertEqual(PlayerPanelCloseFocus("trackList", false), "sceneRoot")
    OnChapterSelected(0)
    assertEqual(g.videoPlayer.seek, 60)
    assertTrue(g.lastReportedPosition = invalid, "a chapter rewind must invalidate the progress-report baseline")
    ' Acceptance seam: the FIRST tick after the rewind re-reports at the
    ' chapter start instead of starving behind the stale baseline.
    ev = {
        getData: function() as Float
            return 60!
        end function
    }
    OnPositionUpdate(ev)
    assertEqual(g.bufferedPosition, 60, "the post-chapter tick must reach ReportProgress")
    assertEqual(g.lastReportedPosition, 60)
    print "TestPlayerChapterPickRewindInvalidatesReportBaseline passed"
end sub

sub TestPlayerRemoteSeekRewindInvalidatesReportBaseline()
    ' S-roku-27 r1 issue 2: a host-driven rewind lands through
    ' ApplyRemotePlayback's applied-seek arm - a direct m.videoPlayer.seek
    ' that bypasses SeekRelative like the chapter picker. 300! playhead,
    ' host declares 20000 ms. Pre-fix the arm evaluates its notice copy
    ' unconditionally and Translate()'s function-object state is the
    ' measured brs gap (harness EXCLUDED_TESTS family) - the leg is red
    ' at the parent as a crash; at the cure the sink guard skips copy no
    ' listener would ever see and the stamp conviction runs.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    g.syncFollowing = true
    g.yourId = "member-self"
    g.lastRemoteSeekSec = invalid
    g.userSeekInteractMs = 0&
    g.applyingRemote = false
    g.pendingRemoteSeekSec = invalid
    ' Neither notice sink exists in this leg (device always has both).
    g.partyNotice = invalid
    g.partyNoticeLabel = invalid
    g.syncStatusLabel = invalid
    ev = {
        type: "syncplay_playback_seek",
        member_id: "member-host",
        adjusted_ms: 20000
    }
    ApplyRemotePlayback(ev)
    assertEqual(g.videoPlayer.seek, 20)
    assertTrue(g.lastReportedPosition = invalid, "an applied remote seek must invalidate the progress-report baseline")
    assertEqual(g.lastRemoteSeekSec, 20)
    assertEqual(g.applyingRemote, false, "the re-broadcast suppression window must close")
    ' Acceptance seam: the first tick after the remote rewind re-reports.
    tick = {
        getData: function() as Float
            return 20!
        end function
    }
    OnPositionUpdate(tick)
    assertEqual(g.bufferedPosition, 20, "the post-remote-seek tick must reach ReportProgress")
    print "TestPlayerRemoteSeekRewindInvalidatesReportBaseline passed"
end sub
