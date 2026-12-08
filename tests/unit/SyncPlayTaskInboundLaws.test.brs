' ============================================================================
' Headless unit suite: SPEC §3 inbound dispatch laws in components/
' SyncPlayTask.brs — the [phlix-roku-040] cure ([S-roku-36] 2026-12-04).
'
' Door: components/SyncPlayTask.brs ONLY. The scene-event builders themselves
' live in source/lib/SyncPlayProtocol.brs (loaded through the closure index);
' this suite proves the TASK-side wiring: the catalog arm routes each inbound
' broadcast through the protocol decoder, attaches the scene-side drift math
' to playback_sync, carries raw frame bytes on chat ([phlix-roku-066] UTF-8
' custody), keeps the §7 inventions (member_joined/member_left/position_
' report) a documented silent drop, and writes the client->server-only
' syncplay_host_transfer wire message from the host_transfer command arm.
'
' Legs drive the REAL SyncPlayProtocol() through a thin stand-in that only
' replaces GetAdjustedPositionMs (its 'as Double' typed return is a measured
' brs silent-abort gap — the TimeSyncDoubleReturns family; zero EXCLUDED
' growth) and captures the Encode/BuildTextFrame custody of command writes.
'
' brs gap [S-roku-36 fix2 / r2 MAJOR]: the harness's Int() stores
' Math.trunc of ANY magnitude WITHOUT the device's signed-32-bit wrap
' (brs Int32 plain-number path; the firmware RBI law ignores the high 32
' bits) — so an epoch-magnitude value can ride an Integer kind in-test
' and still deliver -1231558656 on real firmware. The harness diverges
' in two more epoch-width ways: bare literals above 2^31 parse Double
' (never LongInteger) and Integer x LongInteger products that overflow
' Int32 promote to Double, where firmware yields LongInteger both times.
' So the TestServerTimeMsWidthLaw* legs never pin ONE kind on an
' integral-input result — set membership + full-magnitude value +
' wrap-constant pins carry the firmware law (this suite is headless-only,
' no Rooibos device-plan binding, and an integral Int() hop stays
' harness-invisible: its laxness is exactly the r2 finding). What the
' harness DOES convict with teeth is any Int()/Fix()/CInt()/Round() hop
' re-entering ProtoServerTimeMs on the fractional pass-through: the hop
' collapses Double magnitude to whole LongInteger kind and the kind +
' floor pins go red. Future lanes: never trust Int() for values above
' 2^31 — widen with 0&/1000& LongInteger literals instead.
'
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' ============================================================================

' Thin delegation: every member except the brs-gap shim and the write capture
' forwards to a REAL SyncPlayProtocol() instance, so these legs convict real
' product logic and never replicate it.
function makeTaskInboundProto() as Object
    return {
        real: SyncPlayProtocol()
        sentBox: {}
        Decode: function(jsonText as String) as Object
            return m.real.Decode(jsonText)
        end function
        IsSpecInboundType: function(t as String) as Boolean
            return m.real.IsSpecInboundType(t)
        end function
        SpecSceneEvent: function(msg as Object) as Object
            return m.real.SpecSceneEvent(msg)
        end function
        HostTransferPayload: function(cmd as Object) as Object
            return m.real.HostTransferPayload(cmd)
        end function
        Encode: function(typeStr as String, payload as Object) as String
            json = m.real.Encode(typeStr, payload)
            m.sentBox.json = json
            return json
        end function
        GetAdjustedPositionMs: function(positionMs as LongInteger, serverTimeMs as LongInteger)
            ' Untyped-return shim: the real member is 'as Double' and brs
            ' aborts such calls silently (measured TimeSyncDoubleReturns
            ' family). Return a constant in the Long range the task arm
            ' stores unchanged into adjusted_ms.
            ' fix1: record the args so legs pin that adjusted_ms derives ONLY
            ' from the normalized server_time_ms (LW-050).
            m.sentBox.adjPos = positionMs
            m.sentBox.adjSrv = serverTimeMs
            return 4243&
        end function
        BuildTextFrame: function(json as String) as Object
            m.sentBox.json = json
            frameBox = { total: Len(json) }
            frameBox.Count = function() as Integer
                return m.total
            end function
            return frameBox
        end function
    }
end function

' Full-write socket: Send reports the exact byte count it was asked to write.
function makeTaskInboundSock() as Object
    return {
        Send: function(data as Object, offset as Integer, length as Integer) as Integer
            return length
        end function
    }
end function

' Short-write socket: Send reports nothing written (0 <> frame count).
function makeTaskInboundShortSock() as Object
    return {
        Send: function(data as Object, offset as Integer, length as Integer) as Integer
            return 0
        end function
    }
end function

sub seedTaskInboundGlobals(fakeProto as Object, shortSock as Boolean)
    g = GetGlobalAA()
    g.hdr_fails = 0
    g.proto = fakeProto
    if shortSock then
        g.sock = makeTaskInboundShortSock()
    else
        g.sock = makeTaskInboundSock()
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
end sub

sub taskInboundFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + note
end sub

' --- Legs -------------------------------------------------------------------

sub TestChatFrameDispatchesAuthenticatedEvent()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_chat"",""member_id"":""m1"",""member_name"":""Ada"",""message"":""hello"",""timestamp"":1234}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        taskInboundFail("chat frame dropped")
    else
        if ev.kind <> "chat" then taskInboundFail("chat kind")
        if ev.member_id <> "m1" then taskInboundFail("chat member_id")
        if ev.member_name <> "Ada" then taskInboundFail("chat member_name")
        if ev.message <> "hello" then taskInboundFail("chat message")
        if ev.timestamp_ms <> 1234 then taskInboundFail("chat timestamp_ms")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestChatFrameDispatchesAuthenticatedEvent passed"
end sub

sub TestChatFrameCarriesRawWireBytes()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_chat"",""member_id"":""m1"",""message"":""x""}"
    bytesBox = { markerBox: "bytes" }
    ev = BuildSceneEvent(frame, bytesBox)
    if ev = invalid or ev.messageBytes = invalid or ev.messageBytes.markerBox <> "bytes" then
        taskInboundFail("chat raw bytes not carried")
    end if
    ' Absent bytes (the replayCmd path calls with invalid) must not stamp the
    ' key at all — the ASCII message alone is the event.
    ev2 = BuildSceneEvent(frame, invalid)
    if ev2 = invalid or ev2.DoesExist("messageBytes") then
        taskInboundFail("chat bytes stamped when absent")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestChatFrameCarriesRawWireBytes passed"
end sub

sub TestTypingArmReadLaw()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    evTrue = BuildSceneEvent("{""type"":""syncplay_typing"",""member_id"":""m2"",""is_typing"":true}", invalid)
    evOne = BuildSceneEvent("{""type"":""syncplay_typing"",""member_id"":""m2"",""is_typing"":""1""}", invalid)
    evFalse = BuildSceneEvent("{""type"":""syncplay_typing"",""member_id"":""m2"",""is_typing"":false}", invalid)
    evAbsent = BuildSceneEvent("{""type"":""syncplay_typing"",""member_id"":""m2""}", invalid)
    if evTrue = invalid or evTrue.is_typing <> true then taskInboundFail("typing true")
    if evOne = invalid or evOne.is_typing <> true then taskInboundFail("typing legacy 1")
    if evFalse = invalid or evFalse.is_typing <> false then taskInboundFail("typing false")
    if evAbsent = invalid or evAbsent.is_typing <> false then taskInboundFail("typing absent")
    if evAbsent = invalid or evAbsent.member_id <> "m2" then taskInboundFail("typing member_id")
    if GetGlobalAA().hdr_fails = 0 then print "TestTypingArmReadLaw passed"
end sub

sub TestQueueArmOpaquePassthrough()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_playback_queue"",""queue"":[{""media_id"":""a""},{""media_id"":""b"",""media_info"":{""title"":""Opaque""},""added_at"":1700000000,""added_by"":""u9""}]}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid or ev.kind <> "queue" then
        taskInboundFail("queue event missing")
    else
        if ev.queue.Count() <> 2 then taskInboundFail("queue count")
        if ev.queue[1].media_info.title <> "Opaque" then taskInboundFail("queue opaque media_info")
        if ev.queue[1].added_by <> "u9" then taskInboundFail("queue added_by")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestQueueArmOpaquePassthrough passed"
end sub

sub TestQueueArmMalformedDropped()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    evNotArray = BuildSceneEvent("{""type"":""syncplay_playback_queue"",""queue"":""x""}", invalid)
    evMissing = BuildSceneEvent("{""type"":""syncplay_playback_queue""}", invalid)
    if evNotArray <> invalid then taskInboundFail("queue non-array accepted")
    if evMissing <> invalid then taskInboundFail("queue key missing accepted")
    if GetGlobalAA().hdr_fails = 0 then print "TestQueueArmMalformedDropped passed"
end sub

sub TestPlaybackSyncArmRosterFields()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_playback_sync"",""member_id"":""h1"",""current_media_id"":null,""position"":4200,""is_playing"":true,""server_time"":99000}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid or ev.kind <> "playback_sync" then
        taskInboundFail("sync event missing")
    else
        if ev.member_id <> "h1" then taskInboundFail("sync member_id")
        if ev.current_media_id <> "" then taskInboundFail("sync null media")
        if ev.position_ms <> 4200 then taskInboundFail("sync position_ms")
        if ev.is_playing <> true then taskInboundFail("sync is_playing")
        ' [S-roku-36 fix1] moved golden (disclosed): 99000 s is an untrusted
        ' magnitude under the LW-050 windows, so the stamp now falls back to
        ' the honest clock estimate — assert the fallback window, not the
        ' raw passthrough (zero-golden default).
        if ev.server_time_ms < 1700000000000 then taskInboundFail("sync server_time_ms")
        if ev.adjusted_ms <> 4243& then taskInboundFail("sync adjusted_ms")
        if ev.nudge <> invalid then taskInboundFail("sync echo carries nudge")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestPlaybackSyncArmRosterFields passed"
end sub

sub TestPlaybackSyncNudgeCustody()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_playback_sync"",""member_id"":""h1"",""position"":10,""is_playing"":true,""server_time"":20,""nudge"":{""direction"":""behind"",""drift_ms"":250,""suggested_rate"":1.05}}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid or ev.nudge = invalid then
        taskInboundFail("sync nudge missing")
    else
        if ev.nudge.direction <> "behind" then taskInboundFail("nudge direction")
        if ev.nudge.drift_ms <> 250 then taskInboundFail("nudge drift_ms")
        if ev.nudge.tolerance_ms <> 2000 then taskInboundFail("nudge tolerance default")
        if ev.nudge.cooldown_ms <> 1000 then taskInboundFail("nudge cooldown default")
        ' suggested_rate must ride RAW: an Int coercion would collapse 1.05
        ' to 1 and turn guidance into a silent no-op (or worse, a command).
        if ev.nudge.suggested_rate <= 1 then taskInboundFail("nudge rate coerced")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestPlaybackSyncNudgeCustody passed"
end sub

sub TestPlaybackSyncNudgeWithoutRateSurvives()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_playback_sync"",""member_id"":""h1"",""position"":10,""is_playing"":false,""server_time"":20,""nudge"":{""direction"":""ahead""}}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid or ev.nudge = invalid then
        taskInboundFail("nudge without rate dropped")
    else
        if ev.nudge.direction <> "ahead" then taskInboundFail("nudge ahead")
        if ev.nudge.drift_ms <> 0 then taskInboundFail("nudge drift default")
        if ev.nudge.DoesExist("suggested_rate") then taskInboundFail("absent rate invented")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestPlaybackSyncNudgeWithoutRateSurvives passed"
end sub
' [S-roku-36 fix1] 2026-12-05 — LW-050 server_time normalization pins. The
' :8097 server stamps time() SECONDS on server-written server_time; the
' protocol's ProtoServerTimeMs mirrors phlix-syncplay/src/client.ts
' 1893-1916 (>=1e12 keep ms; [1e9,4e9) x1000; else honest NowMs estimate)
' so adjusted_ms can never teleport by a 1.76e12 ms drift.
sub TestPlaybackSyncSecondsStampNormalized()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_playback_sync"",""member_id"":""h1"",""current_media_id"":""m9"",""position"":4200,""is_playing"":true,""server_time"":1764000000}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        taskInboundFail("sync seconds event missing")
    else
        if ev.kind <> "playback_sync" then taskInboundFail("sync seconds kind")
        if ev.server_time_ms <> 1764000000000 then taskInboundFail("seconds stamp not normalized")
        if proto.sentBox.adjSrv <> 1764000000000 then taskInboundFail("adjusted derived from raw stamp")
        if proto.sentBox.adjPos <> 4200 then taskInboundFail("adjusted position arg")
        if ev.adjusted_ms <> 4243 then taskInboundFail("sync adjusted_ms")
        if ev.nudge <> invalid then taskInboundFail("seconds echo nudge")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestPlaybackSyncSecondsStampNormalized passed"
end sub
sub TestPlaybackSyncEpochZeroFallsBackNoTeleport()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_playback_sync"",""member_id"":""h1"",""position"":100,""is_playing"":false,""server_time"":0}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        taskInboundFail("sync epoch-zero event missing")
    else
        if ev.server_time_ms < 1700000000000 then taskInboundFail("epoch zero teleported")
        if proto.sentBox.adjSrv < 1700000000000 then taskInboundFail("epoch zero adjusted from raw")
        if ev.adjusted_ms <> 4243 then taskInboundFail("epoch zero adjusted_ms")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestPlaybackSyncEpochZeroFallsBackNoTeleport passed"
end sub
sub TestPlaybackSyncMonotonicGarbageFallsBack()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    frame = "{""type"":""syncplay_playback_sync"",""member_id"":""h1"",""position"":100,""is_playing"":false,""server_time"":900000000000}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        taskInboundFail("sync garbage event missing")
    else
        ' 9e11 is neither a ms stamp nor inside the seconds window — the
        ' deliberate LW-050 bound defeats the 9e14 ms teleport; fall back.
        if ev.server_time_ms = 900000000000 then taskInboundFail("garbage passthrough")
        if ev.server_time_ms < 1700000000000 then taskInboundFail("garbage not clock-fallback")
        if proto.sentBox.adjSrv < 1700000000000 then taskInboundFail("garbage adjusted from raw")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestPlaybackSyncMonotonicGarbageFallsBack passed"
end sub
' [S-roku-36 fix2] 2026-12-05 - device width-law pins (r2 MAJOR). Roku
' Int()/Fix()/CInt()/Round() all return a SIGNED 32-BIT Integer; the
' epoch-ms magnitudes this function must produce (1.764e12) do not fit,
' so any such hop inside ProtoServerTimeMs low-32-wraps the stamp to
' -1231558656 on firmware. The fractional legs convict ANY Int()-hop
' shape harness-side via result KIND collapse (Double -> whole
' LongInteger); the integral legs pin firmware law value/magnitude,
' which the harness keeps green even for the exact convicted shape
' because its Int() is the lax trunc one - the wrap itself convicts
' only on firmware. See the brs gap note in the header.
sub TestServerTimeMsWidthLawIntegerKinds()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    real = proto.real
    ' Live :8097 shape - Integer-kind epoch SECONDS echo (time() fits
    ' Int32): firmware returns LongInteger at full epoch-ms magnitude via
    ' the 1000& widening (repo NowMs() * 1000& precedent); the harness
    ' promotes its Int32-overflow product to Double. Kind is set
    ' membership, magnitude is exact BOTH ways - and never through an
    ' Int32 hop, which would land on -1231558656 on firmware (the value
    ' pins carry that firmware law; harness-side conviction lives in the
    ' fractional leg's KIND collapse).
    secStamp = real.ProtoServerTimeMs({ server_time: 1764000000 }, "server_time")
    secKind = type(secStamp)
    if secKind <> "LongInteger" and secKind <> "Double" then taskInboundFail("seconds stamp kind " + secKind)
    if secStamp <> 1764000000000 then taskInboundFail("seconds stamp value")
    if not (secStamp > 2147483647) then taskInboundFail("seconds stamp below 2^31")
    if secStamp = -1231558656 then taskInboundFail("seconds stamp equals device Int32 wrap")
    ' Live ms-scale echo - LongInteger-kind input (built at runtime: bare
    ' >2^31 literals parse Double in brs, firmware has no such literals
    ' from ParseJSON): round-trips LongInteger-wide in BOTH worlds.
    msIn = 1764000 * 1000000&
    msStamp = real.ProtoServerTimeMs({ server_time: msIn }, "server_time")
    if type(msStamp) <> "LongInteger" then taskInboundFail("ms stamp kind " + type(msStamp))
    if msStamp <> 1764000000000 then taskInboundFail("ms stamp value")
    if not (msStamp > 2147483647) then taskInboundFail("ms stamp below 2^31")
    if msStamp = -1231558656 then taskInboundFail("ms stamp equals device Int32 wrap")
    if GetGlobalAA().hdr_fails = 0 then print "TestServerTimeMsWidthLawIntegerKinds passed"
end sub
sub TestServerTimeMsWidthLawFractionalNoHop()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    real = proto.real
    ' Defensive fractional Double (client.ts serverTimeToMs keeps full
    ' precision - plain number math, no floor). The cured shape returns
    ' Double-kind pass-through on BOTH branches; an Int()/Fix()/CInt()/
    ' Round() hop collapses it to whole LongInteger-kind, so the KIND
    ' pins convict the moment Int() re-enters (firmware same law - plus
    ' the wrap there poisons the magnitude too). Bounds keep ms space
    ' honest either way.
    dblStamp = real.ProtoServerTimeMs({ server_time: 1764000000.1# }, "server_time")
    if type(dblStamp) <> "Double" then taskInboundFail("fractional stamp kind " + type(dblStamp) + " (Int() hop?)")
    if not (dblStamp > 1764000000000# and dblStamp < 1764000001000#) then taskInboundFail("fractional stamp magnitude")
    ' ms-window fractional pair: convicts an Int() hop re-entering the
    ' >= 1e12 branch specifically (the second convicted line) - there
    ' the fraction itself survives the + 0& pass-through, so the floor
    ' pin is an extra belt behind the kind pin.
    dblMs = real.ProtoServerTimeMs({ server_time: 1764000000000.1# }, "server_time")
    if type(dblMs) <> "Double" then taskInboundFail("ms fractional stamp kind " + type(dblMs) + " (Int() hop?)")
    if dblMs = 1764000000000# then taskInboundFail("ms fractional stamp fraction floored (Int() hop?)")
    if not (dblMs > 1764000000000# and dblMs < 1764000001000#) then taskInboundFail("ms fractional stamp magnitude")
    if GetGlobalAA().hdr_fails = 0 then print "TestServerTimeMsWidthLawFractionalNoHop passed"
end sub

sub TestNonProtocolMemberInventionsDropped()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    evJoin = BuildSceneEvent("{""type"":""syncplay_member_joined"",""member_id"":""m3""}", invalid)
    evLeft = BuildSceneEvent("{""type"":""syncplay_member_left"",""member_id"":""m3""}", invalid)
    if evJoin <> invalid then taskInboundFail("member_joined is not wire (§7)")
    if evLeft <> invalid then taskInboundFail("member_left is not wire (§7)")
    if GetGlobalAA().hdr_fails = 0 then print "TestNonProtocolMemberInventionsDropped passed"
end sub

sub TestPositionReportNotProtocol()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    ev = BuildSceneEvent("{""type"":""syncplay_position_report"",""member_id"":""h1"",""position"":100}", invalid)
    if ev <> invalid then taskInboundFail("position_report is not wire (§7)")
    if GetGlobalAA().hdr_fails = 0 then print "TestPositionReportNotProtocol passed"
end sub

sub TestHostTransferEchoNotProtocol()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    ev = BuildSceneEvent("{""type"":""syncplay_host_transfer"",""group_id"":""g7"",""current_host_id"":""h1"",""new_host_id"":""h2""}", invalid)
    if ev <> invalid then taskInboundFail("host_transfer is client->server only (§3)")
    if GetGlobalAA().hdr_fails = 0 then print "TestHostTransferEchoNotProtocol passed"
end sub

sub TestHostTransferCommandArmWritesWireMessage()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, false)
    cmd = { kind: "host_transfer", group_id: "g7", current_host_id: 42, new_host_id: "h2" }
    ok = HandleCommand(cmd)
    if ok <> true then
        taskInboundFail("host_transfer command not accepted")
    else
        json = proto.sentBox.json
        if json = invalid then
            taskInboundFail("host_transfer wrote nothing")
        else
            sent = ParseJSON(json)
            if sent = invalid then
                taskInboundFail("host_transfer json unparseable")
            else
                if sent.type <> "syncplay_host_transfer" then taskInboundFail("host_transfer type")
                if sent.group_id <> "g7" then taskInboundFail("host_transfer group_id")
                if sent.current_host_id <> "42" then taskInboundFail("host_transfer numeric id not stringified")
                if sent.new_host_id <> "h2" then taskInboundFail("host_transfer new_host_id")
                if sent.protocol_version <> 1 then taskInboundFail("host_transfer protocol_version")
                if not sent.DoesExist("timestamp") then taskInboundFail("host_transfer timestamp")
            end if
        end if
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestHostTransferCommandArmWritesWireMessage passed"
end sub

sub TestHostTransferShortWriteExitsLoop()
    proto = makeTaskInboundProto()
    seedTaskInboundGlobals(proto, true)
    cmd = { kind: "host_transfer", group_id: "g7", current_host_id: "h1", new_host_id: "h2" }
    ok = HandleCommand(cmd)
    if ok <> false then taskInboundFail("short write kept the loop alive")
    if GetGlobalAA().hdr_fails = 0 then print "TestHostTransferShortWriteExitsLoop passed"
end sub

sub RunTests()
    TestChatFrameDispatchesAuthenticatedEvent()
    TestChatFrameCarriesRawWireBytes()
    TestTypingArmReadLaw()
    TestQueueArmOpaquePassthrough()
    TestQueueArmMalformedDropped()
    TestPlaybackSyncArmRosterFields()
    TestPlaybackSyncNudgeCustody()
    TestPlaybackSyncNudgeWithoutRateSurvives()
    TestPlaybackSyncSecondsStampNormalized()
    TestPlaybackSyncEpochZeroFallsBackNoTeleport()
    TestPlaybackSyncMonotonicGarbageFallsBack()
    TestServerTimeMsWidthLawIntegerKinds()
    TestServerTimeMsWidthLawFractionalNoHop()
    TestNonProtocolMemberInventionsDropped()
    TestPositionReportNotProtocol()
    TestHostTransferEchoNotProtocol()
    TestHostTransferCommandArmWritesWireMessage()
    TestHostTransferShortWriteExitsLoop()
end sub
