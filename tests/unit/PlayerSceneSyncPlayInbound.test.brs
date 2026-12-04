' ============================================================================
' Headless unit suite: SPEC §3 inbound consumption in components/
' PlayerScene.brs — the [phlix-roku-040] scene half ([S-roku-36b] 2026-12-04).
'
' Door: components/PlayerScene.brs ONLY. Part 1 (9e8b6c9) made the task
' forward chat/typing/queue/playback_sync scene events and armed the
' host_transfer command path; this suite convicts the SCENE half: roster
' normalisation (SPEC §4.1 dict AND the S416-tolerated array spelling), the
' §4.3 self-expiry typing law, queue snapshot custody, the directed-nudge
' vs own-echo arms of playback_sync (nudge member_id law: a nudge carries
' the RECIPIENT'S OWN id, so the ApplyRemotePlayback echo-suppression must
' not gate it), the full era seek law applied to adjusted_ms (deadband +
' MJ-10 duplicate memory/defer + S-roku-27 sentinel), and the crown-relay
' cycle + wire command shape.
'
' Headless discipline (era law): no leg enters a Translate-bearing path.
' Every new sink call sits behind the partyNotice/syncStatusLabel presence
' guard (the device always has the nodes; brs cannot carry the locale
' state), so the legs convict the STATE MUTATIONS and the guarded skips.
' Timer nodes are pre-seeded plain assoc stand-ins so Arm*/create-if-
' invalid guards keep CreateObject entirely off-stage - the driver's real
' Timer is an on-device artifact; its DECISIONS are what convicts here.
' ============================================================================
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license MIT

sub RunTests()
    TestRosterNormalisesDictAndPurgesDeparted()
    TestRosterToleratesArraySpelling()
    TestTypingTrueFalseMutatesDict()
    TestTypingPruneDropsExpiredKeepsFresh()
    TestQueueStoresSnapshotAndDropsMalformed()
    TestChatDropGuardsHold()
    TestOwnEchoWithoutNudgeIgnored()
    TestNudgeWithinToleranceNoSeek()
    TestDirectedNudgeAppliesSeekLaw()
    TestNudgeCooldownSuppressesSecondSeek()
    TestNudgeDefersWhileInteracting()
    TestPlaybackSyncMismatchSuppressesOnce()
    TestForeignEchoAppliesPositionAndPlayState()
    TestHostTransferCyclesAndWritesCommand()
    TestResetSyncInboundStateClearsTransients()
end sub

function seedDoor(g as Object) as void
    ' Every sync field HandleSyncPlaybackSync/typing/queue/transfer legs
    ' touch, mirrored from Init (S-roku-36b block included).
    g.proto = invalid
    g.syncTask = invalid
    g.syncActive = false
    g.syncPanelOpen = false
    g.syncFollowing = false
    g.syncIsHost = false
    g.syncGroupId = ""
    g.yourId = ""
    g.applyingRemote = false
    g.lastReportedPosition = invalid
    g.lastRemoteSeekSec = invalid
    g.pendingRemoteSeekSec = invalid
    g.userSeekInteractMs = 0&
    g.syncSeekRetryTimer = invalid
    g.itemId = ""
    g.isPlaying = false
    g.partyNotice = invalid
    g.partyNoticeLabel = invalid
    g.syncStatusLabel = invalid
    ' S-roku-36b state
    g.syncRoster = {}
    g.syncTyping = {}
    g.syncTypingTimer = invalid
    g.syncQueue = []
    g.syncNudgeApplyMs = invalid
    g.syncTransferTargetId = ""
    g.syncTransferIdx = 0
    g.syncPbsMismatchNotified = false
end function

function freshPlayer() as Object
    return { position: 0.0, seek: invalid, control: "" }
end function

function fakeTimer() as Object
    return { control: "", duration: 0.0, repeat: false, ObserveField: sub(field as String, callback as String)
    end sub, UnObserveField: sub(field as String)
    end sub }
end function

' SPEC §4.1 dict spelling + the §4.3 roster-driven cleanup.
sub TestRosterNormalisesDictAndPurgesDeparted()
    g = GetGlobalAA()
    seedDoor(g)
    g.syncTyping = { ghost: NowMs() + 4000& }
    g.syncTransferTargetId = "ghost"
    g.syncTransferIdx = 3
    SyncParseRoster({ members: { m1: { id: "m1", name: "Ann" }, m2: { id: "m2", name: "Bo" } } })
    if SyncRosterName("m1") = "Ann" and SyncRosterName("m2") = "Bo" and g.syncRoster.Count() = 2 and g.syncTyping.Count() = 0 and g.syncTransferTargetId = "" and g.syncTransferIdx = 0 then
        print "TestRosterNormalisesDictAndPurgesDeparted passed"
    else
        stop
    end if
end sub

' The S416 tolerance law: the TS reference layer mirrors the dict AND accepts
' the array spelling - the scene normaliser must accept both too.
sub TestRosterToleratesArraySpelling()
    g = GetGlobalAA()
    seedDoor(g)
    SyncParseRoster({ members: [ { id: "x1", name: "Cy" }, 7 ] })
    if g.syncRoster.Count() = 1 and SyncRosterName("x1") = "Cy" then
        print "TestRosterToleratesArraySpelling passed"
    else
        stop
    end if
end sub

' typing true stamps the 4 s expiry and (guard-off) renders; false deletes;
' a member_id-less frame is a silent drop.
sub TestTypingTrueFalseMutatesDict()
    g = GetGlobalAA()
    seedDoor(g)
    g.syncTypingTimer = fakeTimer()
    HandleSyncTyping({ kind: "typing", member_id: "m1", is_typing: true })
    grew = g.syncTyping.Count() = 1 and g.syncTyping.DoesExist("m1")
    HandleSyncTyping({ kind: "typing", member_id: "m1", is_typing: false })
    dropped = g.syncTyping.Count() = 0
    HandleSyncTyping({ kind: "typing", is_typing: true })
    if grew and dropped and g.syncTyping.Count() = 0 and g.applyingRemote = false then
        print "TestTypingTrueFalseMutatesDict passed"
    else
        stop
    end if
end sub

' The self-expiry sweep: expired and malformed entries die, the live one
' re-arms the one-shot timer, and a fully drained dict re-arms nothing.
sub TestTypingPruneDropsExpiredKeepsFresh()
    g = GetGlobalAA()
    seedDoor(g)
    g.syncTypingTimer = fakeTimer()
    g.syncTyping = { gone: NowMs() - 5000&, bad: 1.5, live: NowMs() + 60000& }
    OnSyncTypingPruneFired(invalid)
    kept = g.syncTyping.Count() = 1 and g.syncTyping.DoesExist("live") and g.syncTypingTimer.control = "start"
    g.syncTyping.Delete("live")
    g.syncTypingTimer.control = ""
    OnSyncTypingPruneFired(invalid)
    if kept and g.syncTyping.Count() = 0 and g.syncTypingTimer.control = "" then
        print "TestTypingPruneDropsExpiredKeepsFresh passed"
    else
        stop
    end if
end sub

' queue custody: a well-formed broadcast replaces the snapshot, a malformed
' one resets it (never strands the previous group's list).
sub TestQueueStoresSnapshotAndDropsMalformed()
    g = GetGlobalAA()
    seedDoor(g)
    HandleSyncQueue({ kind: "queue", queue: [ { media_id: "a" }, { media_id: "b" } ] })
    stored = g.syncQueue.Count() = 2
    HandleSyncQueue({ kind: "queue" })
    if stored and g.syncQueue.Count() = 0 then
        print "TestQueueStoresSnapshotAndDropsMalformed passed"
    else
        stop
    end if
end sub

' chat drop-guards: an empty message and a member_id-less frame must not
' touch anything observable (the banner leg itself is node-guarded, so the
' off-device conviction is exactly "the guards hold and nothing mutated").
sub TestChatDropGuardsHold()
    g = GetGlobalAA()
    seedDoor(g)
    g.syncTyping = { m1: NowMs() + 4000& }
    g.syncQueue = [ { media_id: "keep" } ]
    HandleSyncChat({ kind: "chat", member_id: "m1", member_name: "Ann", message: "" })
    HandleSyncChat({ kind: "chat", member_name: "Ann", message: "hi" })
    HandleSyncChat({ kind: "chat", member_id: "m1", message: "hi", member_name: "Ann" })
    if g.syncTyping.Count() = 1 and g.syncQueue.Count() = 1 and g.syncPbsMismatchNotified = false and g.applyingRemote = false then
        print "TestChatDropGuardsHold passed"
    else
        stop
    end if
end sub

' playback_sync echo law: our OWN frame flowed back with no nudge - we are
' already its reference, and applying it is the rubber-band class.
sub TestOwnEchoWithoutNudgeIgnored()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "me"
    g.syncFollowing = true
    g.itemId = "M1"
    g.isPlaying = true
    g.videoPlayer = freshPlayer()
    HandleSyncPlaybackSync({ kind: "playback_sync", member_id: "me", current_media_id: "M1", adjusted_ms: 60000.0, is_playing: true, position_ms: 60000 })
    if g.videoPlayer.seek = invalid and g.videoPlayer.control = "" and g.lastRemoteSeekSec = invalid and g.isPlaying = true then
        print "TestOwnEchoWithoutNudgeIgnored passed"
    else
        stop
    end if
end sub

' A nudge inside its own declared tolerance is not a correction.
sub TestNudgeWithinToleranceNoSeek()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "me"
    g.syncFollowing = true
    g.itemId = "M1"
    g.isPlaying = true
    g.lastReportedPosition = 777&
    g.videoPlayer = freshPlayer()
    HandleSyncPlaybackSync({ kind: "playback_sync", member_id: "me", current_media_id: "M1", adjusted_ms: 60000.0, is_playing: true, nudge: { direction: "behind", drift_ms: 500, tolerance_ms: 2000, cooldown_ms: 1000 } })
    if g.videoPlayer.seek = invalid and g.lastReportedPosition = 777& and g.syncNudgeApplyMs = invalid and g.applyingRemote = false then
        print "TestNudgeWithinToleranceNoSeek passed"
    else
        stop
    end if
end sub

' The directed nudge runs the FULL era seek law: deadband pass, seek,
' S-roku-27 sentinel, MJ-10 duplicate memory, cooldown stamp.
sub TestDirectedNudgeAppliesSeekLaw()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "me"
    g.syncFollowing = true
    g.itemId = "M1"
    g.isPlaying = true
    g.lastReportedPosition = 777&
    g.videoPlayer = freshPlayer()
    HandleSyncPlaybackSync({ kind: "playback_sync", member_id: "me", current_media_id: "M1", adjusted_ms: 60000.0, is_playing: true, nudge: { direction: "behind", drift_ms: 5000, tolerance_ms: 2000, cooldown_ms: 1000 } })
    if g.videoPlayer.seek = 60.0 and g.lastRemoteSeekSec = 60.0 and g.lastReportedPosition = invalid and g.syncNudgeApplyMs <> invalid and g.videoPlayer.control = "" then
        print "TestDirectedNudgeAppliesSeekLaw passed"
    else
        stop
    end if
end sub

' The nudge cooldown gate: a frame inside the window never re-seeks (the
' band's own apply cadence, not the 0.75 s deadband, owns this rate).
sub TestNudgeCooldownSuppressesSecondSeek()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "me"
    g.syncFollowing = true
    g.itemId = "M1"
    g.isPlaying = true
    g.lastRemoteSeekSec = 60.0
    g.syncNudgeApplyMs = NowMs()
    g.videoPlayer = { position: 60.0, seek: invalid, control: "" }
    HandleSyncPlaybackSync({ kind: "playback_sync", member_id: "me", current_media_id: "M1", adjusted_ms: 80000.0, is_playing: true, nudge: { direction: "ahead", drift_ms: 5000, tolerance_ms: 2000, cooldown_ms: 1000 } })
    if g.videoPlayer.seek = invalid and g.lastRemoteSeekSec = 60.0 then
        print "TestNudgeCooldownSuppressesSecondSeek passed"
    else
        stop
    end if
end sub

' MJ-10 defer-while-interacting on the nudge arm: a mid-burst local thumb
' parks the correction in the retry slot instead of fighting it.
sub TestNudgeDefersWhileInteracting()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "me"
    g.syncFollowing = true
    g.itemId = "M1"
    g.isPlaying = true
    g.userSeekInteractMs = NowMs()
    g.syncSeekRetryTimer = fakeTimer()
    g.videoPlayer = freshPlayer()
    HandleSyncPlaybackSync({ kind: "playback_sync", member_id: "me", current_media_id: "M1", adjusted_ms: 40000.0, is_playing: true, nudge: { direction: "behind", drift_ms: 5000, tolerance_ms: 2000, cooldown_ms: 1000 } })
    if g.videoPlayer.seek = invalid and g.pendingRemoteSeekSec = 40.0 and g.syncSeekRetryTimer.control = "start" and g.syncNudgeApplyMs = invalid then
        print "TestNudgeDefersWhileInteracting passed"
    else
        stop
    end if
end sub

' S-roku-28 once-per-(re)join discipline on the playback_sync media gate:
' the mismatch is flagged BEFORE the guarded notice so the suppression is
' convictable off-device, and a second frame of the same mismatch is inert.
sub TestPlaybackSyncMismatchSuppressesOnce()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "me"
    g.syncFollowing = true
    g.itemId = "LOCAL"
    g.isPlaying = true
    g.videoPlayer = freshPlayer()
    bad = { kind: "playback_sync", member_id: "host1", current_media_id: "OTHER", adjusted_ms: 60000.0, is_playing: true, nudge: { drift_ms: 5000, tolerance_ms: 2000 } }
    HandleSyncPlaybackSync(bad)
    first = g.syncPbsMismatchNotified = true and g.videoPlayer.seek = invalid
    HandleSyncPlaybackSync(bad)
    if first and g.videoPlayer.seek = invalid then
        print "TestPlaybackSyncMismatchSuppressesOnce passed"
    else
        stop
    end if
end sub

' A foreign echo (group state stamped with the HOST id) is authoritative:
' the position runs the seek law and the play/pause STATE lands with it.
sub TestForeignEchoAppliesPositionAndPlayState()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "me"
    g.syncFollowing = true
    g.itemId = "M1"
    g.isPlaying = false
    g.lastReportedPosition = 777&
    g.videoPlayer = freshPlayer()
    HandleSyncPlaybackSync({ kind: "playback_sync", member_id: "host1", current_media_id: "M1", adjusted_ms: 90000.0, is_playing: true })
    if g.videoPlayer.seek = 90.0 and g.lastRemoteSeekSec = 90.0 and g.lastReportedPosition = invalid and g.videoPlayer.control = "play" and g.isPlaying = true and g.syncNudgeApplyMs = invalid then
        print "TestForeignEchoAppliesPositionAndPlayState passed"
    else
        stop
    end if
end sub

' Crown relay: the cycle skips ourselves, wraps deterministically, and the
' command shape is exactly what SyncPlayTask.HandleCommand forwards (§7).
sub TestHostTransferCyclesAndWritesCommand()
    g = GetGlobalAA()
    seedDoor(g)
    g.yourId = "m1"
    g.syncRoster = { m1: "Ann", m2: "Bo", m3: "Cy" }
    t1 = CycleSyncTransferTarget()
    t2 = CycleSyncTransferTarget()
    t3 = CycleSyncTransferTarget()
    cycled = t1 <> "m1" and t2 <> "m1" and t3 <> "m1" and t1 <> t2 and t3 = t1 and g.syncTransferTargetId = t3
    g.syncGroupId = "g1"
    g.syncTask = { command: invalid }
    SendSyncHostTransfer(t1)
    cmd = g.syncTask.command
    wrote = cmd <> invalid and cmd.kind = "host_transfer" and cmd.group_id = "g1" and cmd.current_host_id = "m1" and cmd.new_host_id = t1
    g.syncRoster = { m1: "Ann" }
    g.syncTransferTargetId = "m1"
    none = CycleSyncTransferTarget() = "" and g.syncTransferTargetId = ""
    g.syncGroupId = ""
    g.syncTask = { command: invalid }
    SendSyncHostTransfer("m2")
    if cycled and wrote and none and g.syncTask.command = invalid then
        print "TestHostTransferCyclesAndWritesCommand passed"
    else
        stop
    end if
end sub

' The per-connection reset covers every transient the new arms own.
sub TestResetSyncInboundStateClearsTransients()
    g = GetGlobalAA()
    seedDoor(g)
    g.syncRoster = { m1: "Ann" }
    g.syncTyping = { m1: 1& }
    g.syncQueue = [ { media_id: "a" } ]
    g.syncNudgeApplyMs = 5&
    g.syncTransferTargetId = "m1"
    g.syncTransferIdx = 1
    g.syncPbsMismatchNotified = true
    ResetSyncInboundState()
    if g.syncRoster.Count() = 0 and g.syncTyping.Count() = 0 and g.syncQueue.Count() = 0 and g.syncNudgeApplyMs = invalid and g.syncTransferTargetId = "" and g.syncTransferIdx = 0 and g.syncPbsMismatchNotified = false then
        print "TestResetSyncInboundStateClearsTransients passed"
    else
        stop
    end if
end sub
