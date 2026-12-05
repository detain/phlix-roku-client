' ============================================================================
' Headless unit suite: SPEC §3 OUTBOUND sender laws for the chat + typing
' legs in components/SyncPlayTask.brs — the [phlix-roku-040] cure's third
' part ([S-roku-36c] 2026-12-05). [S-roku-36] landed the four inbound
' dispatch arms plus the host_transfer wire arm; the scene half of chat/
' typing consumption landed in [S-roku-36b]; THIS proves the missing sender
' half: the command arms that WRITE syncplay_chat and syncplay_typing.
'
' Door: components/SyncPlayTask.brs ONLY. Payload shape lives in source/lib/
' SyncPlayProtocol.brs (loaded through the closure index) and is driven
' through the REAL SyncPlayProtocol() via a thin stand-in that only replaces
' Encode/BuildTextFrame custody — the legs convict product logic, never a
' copy of it. Era law (S-roku-16 discovery): every leg prints its own
' 'Name passed' trailer and NEVER resets the global hdr_fails counter, so a
' silently aborted leg reddens the runner instead of vacuously passing.
'
' The laws these legs pin:
'   - chat carries the task-held member identity (m.yourId), never a
'     command-carried one: SPEC S289 makes member_id self-asserted and
'     server-ignored, so the client must still send its OWN id and nothing
'     in the scene chain is allowed to substitute one (identity custody).
'   - blank/whitespace/non-string/missing message never spends a frame
'     (server drops blanks IN SILENCE — the client must not fabricate the
'     round-trip) and the dispatch loop stays alive (HandleCommand TRUE).
'   - the typing write law is strict Boolean: the legacy "1" string is a
'     READER concession (SPEC §4.3), not a producer form — an outbound
'     is_typing of "1" frames FALSE.
'   - a short write exits the task loop (return false) on BOTH arms.
'   - builders are pure: same inputs, identical outputs; invalid cmd is
'     invalid chat, never a coercion.
'
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' ============================================================================

' Thin delegation: every member the outbound path touches forwards to a REAL
' SyncPlayProtocol() instance; Encode captures the exact JSON the task would
' have written, BuildTextFrame hands back a counted stand-in.
function makeTaskOutboundProto() as Object
    return {
        real: SyncPlayProtocol()
        sentBox: {}
        ChatPayload: function(cmd as Object, groupId as String, memberId as String) as Object
            return m.real.ChatPayload(cmd, groupId, memberId)
        end function
        TypingPayload: function(cmd as Object, groupId as String, memberId as String) as Object
            return m.real.TypingPayload(cmd, groupId, memberId)
        end function
        Encode: function(typeStr as String, payload as Object) as Object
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
    }
end function

' Seed WITHOUT touching hdr_fails (era law — see header).
sub seedTaskOutboundGlobals(fakeProto as Object, full as Boolean)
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
end sub

sub taskOutboundFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + note
end sub

' --- Legs -------------------------------------------------------------------

' chat write: SPEC §3 shape {type, group_id, member_id(task-held), message},
' protocol_version + timestamp ride Encode. A command-carried member_id is
' IGNORED (identity custody: the task's own id always rides).
sub TestChatCommandArmWritesWireMessage()
    proto = makeTaskOutboundProto()
    seedTaskOutboundGlobals(proto, true)
    cmd = { kind: "chat", group_id: "g7", message: "hi there", member_id: "evil" }
    ok = HandleCommand(cmd)
    if ok <> true then
        taskOutboundFail("chat command not accepted")
    else
        sent = ParseJSON(proto.sentBox.json)
        if sent = invalid then
            taskOutboundFail("chat json unparseable")
        else
            if sent.type <> "syncplay_chat" then taskOutboundFail("chat type")
            if sent.group_id <> "g7" then taskOutboundFail("chat group_id")
            if sent.member_id <> "self-1" then taskOutboundFail("chat member_id not task-held")
            if sent.message <> "hi there" then taskOutboundFail("chat message")
            if sent.protocol_version <> 1 then taskOutboundFail("chat protocol_version")
            if not sent.DoesExist("timestamp") then taskOutboundFail("chat timestamp")
        end if
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestChatCommandArmWritesWireMessage passed"
end sub

' Server-side law it mirrors: blank chat is dropped IN SILENCE before
' broadcast — the writer trims first so peers never see a whitespace tail.
sub TestChatCommandTrimsMessage()
    proto = makeTaskOutboundProto()
    seedTaskOutboundGlobals(proto, true)
    ok = HandleCommand({ kind: "chat", group_id: "g7", message: "  spaced  " })
    if ok <> true then
        taskOutboundFail("trim command not accepted")
    else
        sent = ParseJSON(proto.sentBox.json)
        if sent = invalid then
            taskOutboundFail("trim json unparseable")
        else
            if sent.message <> "spaced" then taskOutboundFail("trim not whitespace-stripped")
        end if
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestChatCommandTrimsMessage passed"
end sub

' Blank family: "", whitespace-only and key-absent all frame NOTHING and
' keep the loop alive (TRUE). The capture box is reset per case (never the
' global counter) so every case is proven independently unwritten.
sub TestChatBlankFamilyNeverSpendsFrame()
    cases = [ "", "   ", chr(9) + chr(10) + " ", invalid ]
    for each text in cases
        proto = makeTaskOutboundProto()
        seedTaskOutboundGlobals(proto, true)
        cmd = { kind: "chat", group_id: "g7" }
        if text <> invalid then cmd.message = text
        ok = HandleCommand(cmd)
        if ok <> true then taskOutboundFail("blank family killed the loop")
        if proto.sentBox.json <> invalid then taskOutboundFail("blank family spent a frame")
    end for
    ' invalid cmd overall: the existing top guard keeps the loop alive.
    proto = makeTaskOutboundProto()
    seedTaskOutboundGlobals(proto, true)
    ok = HandleCommand(invalid)
    if ok <> true then taskOutboundFail("invalid cmd killed the loop")
    if proto.sentBox.json <> invalid then taskOutboundFail("invalid cmd spent a frame")
    if GetGlobalAA().hdr_fails = 0 then print "TestChatBlankFamilyNeverSpendsFrame passed"
end sub

' A non-string message is not the client's to stringify: Integer/Float/
' Boolean/Array forms frame nothing (the server's MAX_CHAT_MESSAGE_BYTES
' custody starts from a String; coercing would launder garbage round-trips).
sub TestChatNonStringMessageNeverSpendsFrame()
    bads = [ 7, 1.5, True, [ 1 ] ]
    for each v in bads
        proto = makeTaskOutboundProto()
        seedTaskOutboundGlobals(proto, true)
        ok = HandleCommand({ kind: "chat", group_id: "g7", message: v })
        if ok <> true then taskOutboundFail("non-string killed the loop")
        if proto.sentBox.json <> invalid then taskOutboundFail("non-string spent a frame")
    end for
    if GetGlobalAA().hdr_fails = 0 then print "TestChatNonStringMessageNeverSpendsFrame passed"
end sub

' Short write = dead socket mid-flush: the loop must exit (false).
sub TestChatShortWriteExitsLoop()
    proto = makeTaskOutboundProto()
    seedTaskOutboundGlobals(proto, false)
    ok = HandleCommand({ kind: "chat", group_id: "g7", message: "bye" })
    if ok <> false then taskOutboundFail("chat short write kept the loop alive")
    if GetGlobalAA().hdr_fails = 0 then print "TestChatShortWriteExitsLoop passed"
end sub

' typing write: true / false / absent all frame; absent defaults false (the
' retract form). member_id custody + type pins on each shape.
sub TestTypingCommandArmWritesTrueFalseAbsent()
    flags = [ True, False ]
    for each flag in flags
        proto = makeTaskOutboundProto()
        seedTaskOutboundGlobals(proto, true)
        ok = HandleCommand({ kind: "typing", group_id: "g7", is_typing: flag })
        if ok <> true then
            taskOutboundFail("typing command not accepted")
        else
            sent = ParseJSON(proto.sentBox.json)
            if sent = invalid then
                taskOutboundFail("typing json unparseable")
            else
                if sent.type <> "syncplay_typing" then taskOutboundFail("typing type")
                if sent.group_id <> "g7" then taskOutboundFail("typing group_id")
                if sent.member_id <> "self-1" then taskOutboundFail("typing member_id not task-held")
                if sent.is_typing <> flag then taskOutboundFail("typing value")
                if sent.protocol_version <> 1 then taskOutboundFail("typing protocol_version")
            end if
        end if
    end for
    proto = makeTaskOutboundProto()
    seedTaskOutboundGlobals(proto, true)
    ok = HandleCommand({ kind: "typing", group_id: "g7" })
    if ok <> true then
        taskOutboundFail("absent typing not accepted")
    else
        sent = ParseJSON(proto.sentBox.json)
        if sent = invalid then
            taskOutboundFail("absent typing json unparseable")
        else
            if sent.is_typing <> false then taskOutboundFail("absent is_typing must default false")
        end if
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestTypingCommandArmWritesTrueFalseAbsent passed"
end sub

' "1"-as-true is a READER concession (SPEC §4.3); the producer must never
' emit one. Strict Boolean outbound: "1" frames false (the safe/idle leg).
sub TestTypingLegacyStringNotHonoredOutbound()
    proto = makeTaskOutboundProto()
    seedTaskOutboundGlobals(proto, true)
    ok = HandleCommand({ kind: "typing", group_id: "g7", is_typing: "1" })
    if ok <> true then
        taskOutboundFail("legacy string not accepted")
    else
        sent = ParseJSON(proto.sentBox.json)
        if sent = invalid then
            taskOutboundFail("legacy string json unparseable")
        else
            if sent.is_typing <> false then taskOutboundFail("legacy string laundered to true")
        end if
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestTypingLegacyStringNotHonoredOutbound passed"
end sub

sub TestTypingShortWriteExitsLoop()
    proto = makeTaskOutboundProto()
    seedTaskOutboundGlobals(proto, false)
    ok = HandleCommand({ kind: "typing", group_id: "g7", is_typing: true })
    if ok <> false then taskOutboundFail("typing short write kept the loop alive")
    if GetGlobalAA().hdr_fails = 0 then print "TestTypingShortWriteExitsLoop passed"
end sub

' Builder purity: identical inputs, identical (or invalid) output; groupId/
' memberId are written in verbatim — the builders own message custody only.
' The task arm is exercised elsewhere; direct builder legs pin the shapes
' without the socket layer (product code, real instance).
sub TestChatPayloadBuilderPurity()
    proto = SyncPlayProtocol()
    p1 = proto.ChatPayload({ message: " x " }, "g1", "m1")
    p2 = proto.ChatPayload({ message: " x " }, "g1", "m1")
    if p1 = invalid or p2 = invalid then
        taskOutboundFail("chat builder lost a valid message")
    else
        if p1.message <> "x" or p2.message <> "x" then taskOutboundFail("chat builder trim")
        if p1.group_id <> "g1" or p1.member_id <> "m1" then taskOutboundFail("chat builder custody")
    end if
    if proto.ChatPayload({ }, "g1", "m1") <> invalid then taskOutboundFail("chat builder key-absent")
    if proto.ChatPayload({ message: "  " }, "g1", "m1") <> invalid then taskOutboundFail("chat builder blank")
    if proto.ChatPayload({ message: 9 }, "g1", "m1") <> invalid then taskOutboundFail("chat builder non-string")
    if proto.ChatPayload(invalid, "g1", "m1") <> invalid then taskOutboundFail("chat builder invalid cmd")
    if GetGlobalAA().hdr_fails = 0 then print "TestChatPayloadBuilderPurity passed"
end sub

sub TestTypingPayloadBuilderPurity()
    proto = SyncPlayProtocol()
    t = proto.TypingPayload({ is_typing: True }, "g1", "m1")
    f = proto.TypingPayload({ is_typing: False }, "g1", "m1")
    a = proto.TypingPayload({ }, "g1", "m1")
    l = proto.TypingPayload({ is_typing: "1" }, "g1", "m1")
    n = proto.TypingPayload(invalid, "g1", "m1")
    if t = invalid or f = invalid or a = invalid or l = invalid or n = invalid then
        taskOutboundFail("typing builder shape")
    else
        if t.is_typing <> true then taskOutboundFail("typing builder true")
        if f.is_typing <> false then taskOutboundFail("typing builder false")
        if a.is_typing <> false then taskOutboundFail("typing builder absent defaults false")
        if l.is_typing <> false then taskOutboundFail("typing builder laundered string")
        if n.is_typing <> false then taskOutboundFail("typing builder invalid cmd")
        if t.group_id <> "g1" or t.member_id <> "m1" then taskOutboundFail("typing builder custody")
    end if
    if GetGlobalAA().hdr_fails = 0 then print "TestTypingPayloadBuilderPurity passed"
end sub

sub RunTests()
    TestChatCommandArmWritesWireMessage()
    TestChatCommandTrimsMessage()
    TestChatBlankFamilyNeverSpendsFrame()
    TestChatNonStringMessageNeverSpendsFrame()
    TestChatShortWriteExitsLoop()
    TestTypingCommandArmWritesTrueFalseAbsent()
    TestTypingLegacyStringNotHonoredOutbound()
    TestTypingShortWriteExitsLoop()
    TestChatPayloadBuilderPurity()
    TestTypingPayloadBuilderPurity()
end sub
