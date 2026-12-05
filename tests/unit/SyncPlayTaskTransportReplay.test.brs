' ============================================================================
' Headless unit suite: reconnect transport replay + playback clock-fallback
' laws for components/SyncPlayTask.brs — [phlix-roku-059] + [phlix-roku-061],
' landed by [S-roku-35] 2026-12-05.
'
' [phlix-roku-059]: the MJ-8 ladder re-JOINS a dropped member, but the last
' transport intent (play/pause/seek) the scene had committed died with the old
' socket's write — after the re-join the group sat on a STALE state until the
' next natural event (rubber-band desync). Cure: the task remembers the last
' FULLY-WRITTEN transport intent in scene-command shape (m.lastTransport), the
' ladder re-queues it behind the re-join through the funnel (fresh server_time
' stamped at send time — the server ignores the identity carries, S289), a
' fresher queued scene intent suppresses the older memory, and leave/close
' invalidate it (a departed membership must never echo transport).
'
' [phlix-roku-061]: the playback arms of BuildSceneEvent read server_time with
' a NOWMs() default. SPEC §4 says the server echoes it verbatim or stamps its
' own, so a frame WITHOUT a usable one is non-conformant (a relay in the
' middle) — the drift math silently rode the LOCAL wall clock. Cure: announce
' (content-free, MN-22 family) and carry clock_fallback on the scene event.
' ReadLongReported holds the ONE coercion table; ReadLong delegates (zero
' behavior change for every existing caller).
'
' Door: components/SyncPlayTask.brs ONLY (the source/lib/SyncPlayProtocol.brs
' closure rides the symbol index). The send legs drive a thin stand-in that
' captures Encode/BuildTextFrame custody over a REAL protocol; the BuildScene-
' Event legs use the S-roku-36 GetAdjustedPositionMs untyped-return shim (the
' real member is 'as Double' and brs aborts such calls silently). Era law
' (S-roku-16): every leg prints its own 'Name passed' trailer and NEVER resets
' the global hdr_fails counter.
'
' ## Could not verify: group desync on a live watch-party. (No device here;
' the live party legs stay honest until the owner reel field-checks.)
'
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' ============================================================================

' Thin delegation over the REAL protocol: send-capture for the outbound arms,
' real Decode for the inbound legs, and the era Double-return shim so the
' playback legs actually REACH their convictions (S-roku-36 precedent).
function makeReplayProto() as Object
    return {
        real: SyncPlayProtocol()
        sentBox: {}
        Decode: function(jsonText as String) as Object
            return m.real.Decode(jsonText)
        end function
        IsSpecInboundType: function(t as String) as Boolean
            return m.real.IsSpecInboundType(t)
        end function
        Encode: function(typeStr as String, payload as Object) as String
            json = m.real.Encode(typeStr, payload)
            m.sentBox.json = json
            return json
        end function
        BuildTextFrame: function(json as String) as Object
            m.sentBox.json = json
            frameBox = { total: Len(json) }
            frameBox.Count = function() as Integer
                return m.total
            end function
            return frameBox
        end function
        BuildCloseFrame: function() as Object
            ' leave/close run SendCloseAndDie - the close frame just needs a
            ' Count()-able body (the seeded sock's Send reports what it asked).
            frameBox = { total: 2 }
            frameBox.Count = function() as Integer
                return m.total
            end function
            return frameBox
        end function
        GetAdjustedPositionMs: function(positionMs as LongInteger, serverTimeMs as LongInteger)
            ' brs-gap shim (TimeSyncDoubleReturns family): record the args so
            ' legs pin the drift math rides EXACTLY the normalized server_time
            ' the playback arm settled on; return a Long-range constant.
            m.sentBox.adjPos = positionMs
            m.sentBox.adjSrv = serverTimeMs
            return 4243&
        end function
    }
end function

' Seed WITHOUT touching hdr_fails (era law — see header). pendingCommands and
' lastCommand ride the funnel contract the drain paths exercise.
sub seedReplayGlobals(fakeProto as Object, full as Boolean)
    g = GetGlobalAA()
    g.proto = fakeProto
    if full then
        g.sock = { Send: function(data as Object, offset as Integer, length as Integer) as Integer
            return length
        end function }
    else
        g.sock = { Send: function(data as Object, offset as Integer, length as Integer) as Integer
            return 0
        end function }
    end if
    g.top = {
        event: invalid
        connectionState: "connected"
        config: { memberName: "self-1" }
        UnObserveField: sub(field as String)
        end sub
    }
    g.stopped = false
    g.missedPings = 0
    g.yourId = "self-1"
    g.replayCmd = invalid
    g.lastTransport = invalid
    g.pendingCommands = []
    g.lastCommand = invalid
end sub

sub taskReplayFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + note
end sub

' The trailer discipline for this suite's legs: conviction only, then the
' own 'passed' print when the run ended clean (never a hdr_fails write).
sub taskReplayTrailer(name as String)
    if GetGlobalAA().hdr_fails = 0 then print name + " passed"
end sub

' --- phlix-roku-059 legs ----------------------------------------------------

' play arm: on a COMPLETE write the intent is remembered in scene-command
' shape (group_id + position_ms); the wire frame carries the same position
' with a server_time stamped at send time.
sub TestPlayArmRemembersTransportIntent()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    cmd = { kind: "play", group_id: "g1", position_ms: 98765& }
    ok = HandleCommand(cmd)
    if ok <> true then taskReplayFail("play not accepted")
    sent = ParseJSON(proto.sentBox.json)
    if sent = invalid then
        taskReplayFail("play json unparseable")
    else
        if sent.type <> "syncplay_playback_play" then taskReplayFail("play wire type")
        if sent.position <> 98765& then taskReplayFail("play wire position")
        if not sent.DoesExist("server_time") then taskReplayFail("play wire server_time missing")
    end if
    remembered = GetGlobalAA().lastTransport
    if remembered = invalid then
        taskReplayFail("play intent not remembered")
    else
        if remembered.kind <> "play" then taskReplayFail("remembered kind")
        if remembered.group_id <> "g1" then taskReplayFail("remembered group_id")
        if remembered.position_ms <> 98765& then taskReplayFail("remembered position_ms")
    end if
    taskReplayTrailer("TestPlayArmRemembersTransportIntent")
end sub

' pause arm: same custody, scene cmd shape.
sub TestPauseArmRemembersTransportIntent()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    cmd = { kind: "pause", group_id: "g2", position_ms: 5000& }
    ok = HandleCommand(cmd)
    if ok <> true then taskReplayFail("pause not accepted")
    sent = ParseJSON(proto.sentBox.json)
    if sent = invalid then
        taskReplayFail("pause json unparseable")
    else
        if sent.type <> "syncplay_playback_pause" then taskReplayFail("pause wire type")
    end if
    remembered = GetGlobalAA().lastTransport
    if remembered = invalid then
        taskReplayFail("pause intent not remembered")
    else
        if remembered.kind <> "pause" then taskReplayFail("pause remembered kind")
        if remembered.group_id <> "g2" then taskReplayFail("pause remembered group_id")
        if remembered.position_ms <> 5000& then taskReplayFail("pause remembered position_ms")
    end if
    taskReplayTrailer("TestPauseArmRemembersTransportIntent")
end sub

' seek arm: remembers BOTH endpoints (the scene cmd carries from_ms/to_ms; the
' wire renames them from_position/to_position — the memory mirrors the CMD).
sub TestSeekArmRemembersBothEndpoints()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    cmd = { kind: "seek", group_id: "g3", from_ms: 1000&, to_ms: 25000& }
    ok = HandleCommand(cmd)
    if ok <> true then taskReplayFail("seek not accepted")
    sent = ParseJSON(proto.sentBox.json)
    if sent = invalid then
        taskReplayFail("seek json unparseable")
    else
        if sent.from_position <> 1000& then taskReplayFail("seek wire from_position")
        if sent.to_position <> 25000& then taskReplayFail("seek wire to_position")
    end if
    remembered = GetGlobalAA().lastTransport
    if remembered = invalid then
        taskReplayFail("seek intent not remembered")
    else
        if remembered.kind <> "seek" then taskReplayFail("seek remembered kind")
        if remembered.from_ms <> 1000& then taskReplayFail("seek remembered from_ms")
        if remembered.to_ms <> 25000& then taskReplayFail("seek remembered to_ms")
    end if
    taskReplayTrailer("TestSeekArmRemembersBothEndpoints")
end sub

' MN-11 custody: a SHORT write is death, not a committed decision — the
' intent never fully left the task, so nothing is remembered to replay.
sub TestShortWriteRemembersNothing()
    proto = makeReplayProto()
    seedReplayGlobals(proto, false)
    cmd = { kind: "play", group_id: "g1", position_ms: 1234& }
    ok = HandleCommand(cmd)
    if ok <> false then taskReplayFail("short write not routed to death")
    if GetGlobalAA().lastTransport <> invalid then taskReplayFail("short-write intent remembered")
    taskReplayTrailer("TestShortWriteRemembersNothing")
end sub

' Membership custody: leave and close both invalidate the remembered intent —
' a group the member LEFT (or the task closed on) must never receive a
' post-reconnect transport echo.
sub TestLeaveAndCloseInvalidateRememberedIntent()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    if HandleCommand({ kind: "play", group_id: "g1", position_ms: 2222& }) <> true then
        taskReplayFail("pre-leave play not accepted")
    end if
    if GetGlobalAA().lastTransport = invalid then taskReplayFail("pre-leave play not remembered")
    if HandleCommand({ kind: "leave", group_id: "g1" }) <> false then taskReplayFail("leave must stop loop")
    if GetGlobalAA().lastTransport <> invalid then taskReplayFail("leave kept transport memory")
    if GetGlobalAA().stopped <> true then taskReplayFail("leave stop latch")
    ' Second membership via a fresh close sequence on the SAME seeded queue.
    if HandleCommand({ kind: "play", group_id: "g4", position_ms: 3333& }) <> true then
        taskReplayFail("pre-close play not accepted")
    end if
    if GetGlobalAA().lastTransport = invalid then taskReplayFail("pre-close play not remembered")
    if HandleCommand({ kind: "close" }) <> false then taskReplayFail("close must stop loop")
    if GetGlobalAA().lastTransport <> invalid then taskReplayFail("close kept transport memory")
    if GetGlobalAA().stopped <> true then taskReplayFail("close stop latch")
    taskReplayTrailer("TestLeaveAndCloseInvalidateRememberedIntent")
end sub

' The seam: with an empty queue the remembered intent rides the funnel (the
' drain immediately behind the re-join re-sends it).
sub TestTransportReplayQueuesWhenQueueFresh()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    g = GetGlobalAA()
    g.pendingCommands = []
    g.lastTransport = { kind: "play", group_id: "g1", position_ms: 4444& }
    MaybeQueueTransportReplay()
    q = GetGlobalAA().pendingCommands
    if q.Count() <> 1 then
        taskReplayFail("replay not queued")
    else
        if q[0].kind <> "play" then taskReplayFail("queued replay kind")
        if q[0].group_id <> "g1" then taskReplayFail("queued replay group_id")
        if q[0].position_ms <> 4444& then taskReplayFail("queued replay position_ms")
    end if
    taskReplayTrailer("TestTransportReplayQueuesWhenQueueFresh")
end sub

' The seam: a fresher scene-declared transport command already queued (the
' user hit pause while the socket was down) OUTRANKS the remembered play —
' the older intent never stomps it. Driven across all three transport kinds.
sub TestTransportReplaySuppressesBehindFresherIntent()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    fresherKinds = ["play", "pause", "seek"]
    for fk = 0 to 2
        g = GetGlobalAA()
        g.pendingCommands = [{ kind: fresherKinds[fk], group_id: "g9" }]
        g.lastTransport = { kind: "play", group_id: "g1", position_ms: 1111& }
        MaybeQueueTransportReplay()
        q = GetGlobalAA().pendingCommands
        if q.Count() <> 1 then
            taskReplayFail("replay stomped fresher " + fresherKinds[fk])
        else
            if q[0].group_id <> "g9" then taskReplayFail("fresher " + fresherKinds[fk] + " was displaced")
        end if
    end for
    taskReplayTrailer("TestTransportReplaySuppressesBehindFresherIntent")
end sub

' The seam: without a remembered intent nothing queues (a member that never
' declared transport stays silent through the re-join — no fabricated frame).
sub TestTransportReplayNoOpWithoutIntent()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    g = GetGlobalAA()
    g.pendingCommands = []
    g.lastTransport = invalid
    MaybeQueueTransportReplay()
    if GetGlobalAA().pendingCommands.Count() <> 0 then taskReplayFail("fabricated replay")
    taskReplayTrailer("TestTransportReplayNoOpWithoutIntent")
end sub

' The seam: NON-transport queue entries (chat/typing) are not transport and
' never suppress the replay — the scan is exactly the play/pause/seek set.
sub TestTransportReplayIgnoresNonTransportQueueEntries()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    g = GetGlobalAA()
    g.pendingCommands = [{ kind: "chat", group_id: "g1", message: "hi" }, { kind: "typing", group_id: "g1", is_typing: true }]
    g.lastTransport = { kind: "pause", group_id: "g1", position_ms: 6000& }
    MaybeQueueTransportReplay()
    q = GetGlobalAA().pendingCommands
    if q.Count() <> 3 then
        taskReplayFail("non-transport entries suppressed the replay")
    else
        if q[2].kind <> "pause" then taskReplayFail("replay not last in queue")
    end if
    taskReplayTrailer("TestTransportReplayIgnoresNonTransportQueueEntries")
end sub

' End-to-end custody: the queued replay copy rides the SAME drain the ladder
' uses (Shift -> HandleCommand, identity-dedup intact), writes a fresh wire
' frame with a send-time server_time, and re-saves the memory (self-heal for
' a later drop). This is what "replays through the existing funnel" means.
sub TestQueuedReplayRidesTheDrainWithFreshStamp()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    g = GetGlobalAA()
    g.pendingCommands = []
    g.lastTransport = { kind: "play", group_id: "g7", position_ms: 8888& }
    MaybeQueueTransportReplay()
    if GetGlobalAA().pendingCommands.Count() <> 1 then
        taskReplayFail("replay never queued")
    else
        rc = GetGlobalAA().pendingCommands.Shift()
        if HandleCommand(rc) <> true then taskReplayFail("drained replay died")
        sent = ParseJSON(proto.sentBox.json)
        if sent = invalid then
            taskReplayFail("drained replay json unparseable")
        else
            if sent.type <> "syncplay_playback_play" then taskReplayFail("drain wire type")
            if sent.position <> 8888& then taskReplayFail("drain wire position")
            if not sent.DoesExist("server_time") then taskReplayFail("drain wire missing server_time")
        end if
        ' Self-heal: HandleCommand re-armed the memory for the NEXT drop.
        if GetGlobalAA().lastTransport = invalid then taskReplayFail("self-heal lost")
    end if
    taskReplayTrailer("TestQueuedReplayRidesTheDrainWithFreshStamp")
end sub

' --- phlix-roku-061 legs ----------------------------------------------------

' ONE coercion table: ReadLong (every existing caller) and ReadLongReported
' agree on VALUE for the full form set; the degraded flag is exactly the
' forms whose value IS the default (missing / invalid / non-numeric).
sub TestReadLongAndReportedCoercionTableParity()
    forms = [
        ' { key, dflt, expectValue(-1 = any-but-default), expectDegraded }
        { key: "no_such_key", dflt: 77&, value: 77&, degraded: true, exact: true },
        { key: "nullish", dflt: 77&, value: 77&, degraded: true, exact: true },
        { key: "text", dflt: 77&, value: 77&, degraded: true, exact: true },
        { key: "int", dflt: 77&, value: 123&, degraded: false, exact: true },
        { key: "long", dflt: 77&, value: 9876543210&, degraded: false, exact: true },
        { key: "float", dflt: 77&, value: -1&, degraded: false, exact: false },
        { key: "double", dflt: 77&, value: -1&, degraded: false, exact: false }
    ]
    table = { nullish: invalid, text: "123", int: 123, long: 9876543210&, float: 5.2, double: CDbl(9.75) }
    for leg = 0 to 6
        c = forms[leg]
        plain = ReadLong(table, c.key, c.dflt)
        reported = ReadLongReported(table, c.key, c.dflt)
        if reported.value <> plain then taskReplayFail("parity value form " + c.key)
        if c.exact and plain <> c.value then taskReplayFail("coercion value form " + c.key)
        if not c.exact and plain = 77& then taskReplayFail("numeric form defaulted " + c.key)
        if reported.degraded <> c.degraded then taskReplayFail("degraded flag form " + c.key)
    end for
    taskReplayTrailer("TestReadLongAndReportedCoercionTableParity")
end sub

' A playback frame WITHOUT server_time: the event flags clock_fallback and
' the drift math provably rode the SAME local value the event carries.
sub TestPlaybackFrameWithoutServerTimeFlagsFallback()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    frame = "{""type"":""syncplay_playback_pause"",""member_id"":""m9"",""position"":4000}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        taskReplayFail("fallback frame dropped")
    else
        if ev.kind <> "playback" then taskReplayFail("fallback kind")
        if ev.position_ms <> 4000& then taskReplayFail("fallback position_ms")
        if ev.clock_fallback <> true then taskReplayFail("fallback not flagged")
        if ev.server_time_ms <= 0& then taskReplayFail("fallback clock value")
        if proto.sentBox.adjSrv <> ev.server_time_ms then taskReplayFail("drift math rode a different stamp")
        if proto.sentBox.adjPos <> 4000& then taskReplayFail("drift math position")
    end if
    taskReplayTrailer("TestPlaybackFrameWithoutServerTimeFlagsFallback")
end sub

' A conformant frame: the VERBATIM server stamp rides the event, no flag, and
' the drift math got exactly that stamp (SPEC §4 echo law, LW-050 pairing).
sub TestPlaybackFrameWithServerTimeRidesExactStamp()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    frame = "{""type"":""syncplay_playback_seek"",""member_id"":""m9"",""position"":1000,""to_position"":25000,""server_time"":1700000000000}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        taskReplayFail("conformant frame dropped")
    else
        if ev.clock_fallback <> false then taskReplayFail("conformant frame mis-flagged")
        if ev.server_time_ms <> 1700000000000& then taskReplayFail("conformant stamp value")
        if proto.sentBox.adjSrv <> 1700000000000& then taskReplayFail("conformant drift math stamp")
        if proto.sentBox.adjPos <> 25000& then taskReplayFail("conformant seek base is to_position")
    end if
    taskReplayTrailer("TestPlaybackFrameWithServerTimeRidesExactStamp")
end sub

' A String-boxed server_time is NON-numeric: the coercion table refuses it
' (no String<>Integer arithmetic on the wire path), degrades honestly to the
' local clock and flags — the substituted value is never passed off as truth.
sub TestPlaybackFrameWithNonNumericServerTimeFlagsFallback()
    proto = makeReplayProto()
    seedReplayGlobals(proto, true)
    frame = "{""type"":""syncplay_playback_play"",""member_id"":""m9"",""position"":300,""server_time"":""1700000000000""}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        taskReplayFail("string-stamp frame dropped")
    else
        if ev.clock_fallback <> true then taskReplayFail("string-stamp not flagged")
        if ev.server_time_ms <= 0& then taskReplayFail("string-stamp fallback value")
        if ev.server_time_ms = 1700000000000& then taskReplayFail("string stamp coerced into drift math")
        if proto.sentBox.adjSrv <> ev.server_time_ms then taskReplayFail("string-stamp drift math rode a different value")
    end if
    taskReplayTrailer("TestPlaybackFrameWithNonNumericServerTimeFlagsFallback")
end sub
