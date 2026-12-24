' ============================================================================
' Headless unit suite: the [finding roku-025 / S-roku-022] read-drain custody
' laws in components/HubCommandTask.brs HandleSocketEvent — the hub-command
' twin of the SyncPlayTaskDrainCustody legs.
'
' Door: components/HubCommandTask.brs ONLY (the one-component-per-suite law).
' The legs drive the SHIPPED HandleSocketEvent/HandleFrame/FlushPendingEvents
' verbatim: the drain (IsReadable probe -> Receive -> Append -> ParseFrames ->
' trim -> cap, handshake gate first, every death path flushing the MN-14
' queue), the per-pass ONE-write coalescing, and the relay-token command
' routing are the subject under test and are never replicated here.
'
' brs gap (measured; same family as the pinned builder exclusions in
' tests/scripts/run-headless-unit.mjs): brs cannot read a roByteArray
' (CreateObject succeeds, .Push/.Count fault), so the BYTE TRANSPORT is
' shimmed at one seam — the fake socket's Receive stages the scripted chunk
' straight into the stand-in accumulator (Append a counted no-op; the product
' still calls it once per drained chunk and the legs pin that count).
' Payload-bearing ParseFrames is device-only (product-internal payBA — the
' SyncPlayProtocol.test.brs framing law), so the command legs drive canned
' parse verdicts while the crown split-frame leg runs the REAL parser over
' zero-payload control frames. From the parse verdict down — HandleFrame,
' the pendingEvents queue, the flush-before-death custody, the caps — every
' line executed is shipped product code.
'
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' ============================================================================

' Stand-in accumulator: native array under .data plus the members the product
' calls on m.buffer (Append, Count). Append is a counted no-op — the fake
' Receive already staged the bytes (brs roByteArray gap, header) — and bumps a
' GLOBAL counter because the product REPLACES m.buffer with a fresh
' RemainderBuffer result after every consumed pass (per-object counts would
' only ever see the last chunk).
function hubDrainBuf(bytes as Object) as Object
    data = []
    if bytes <> invalid
        for each b in bytes
            data.Push(b)
        end for
    end if
    return {
        data: data
        Append: sub(src as Object)
            g = GetGlobalAA()
            if g.appendTotal <> invalid then g.appendTotal = g.appendTotal + 1
        end sub
        Count: function() as Integer
            return m.data.Count()
        end function
    }
end function

' Scripted socket. steps: array of { bytes: <native array|invalid>, n: Integer }.
' bytes <> invalid -> stage into the live stand-in buffer, return its length.
' bytes = invalid  -> return n verbatim (-1 error / 0 peer-closed).
function hubDrainSock(steps as Object) as Object
    return {
        steps: steps
        i: 0
        sendRet: invalid
        IsReadable: function() as Boolean
            return m.i < m.steps.Count()
        end function
        Receive: function(ba as Object, off as Integer, len as Integer) as Integer
            g = GetGlobalAA()
            st = m.steps[m.i]
            m.i = m.i + 1
            if st.bytes <> invalid then
                for each b in st.bytes
                    g.buffer.data.Push(b)
                end for
                return st.bytes.Count()
            end if
            return st.n
        end function
        Send: function(data as Object, off as Integer, length as Integer) as Integer
            if m.sendRet = invalid then return length
            return m.sendRet
        end function
        Close: sub()
        end sub
    }
end function

' Thin delegation (makeTaskInboundProto idiom): Decode forwards to the REAL
' SyncPlayProtocol (the pending_command read law rides it); the brs-gap
' members are stood in. parseScript <> invalid switches ParseFrames to canned
' verdicts — the payload-bearing legs (the real parser is device-only there).
function hubDrainProto(parseScript as Object) as Object
    return {
        real: SyncPlayProtocol()
        script: parseScript
        callI: 0
        parseCalls: 0
        views: []
        OP_TEXT: 1
        OP_CLOSE: 8
        OP_PING: 9
        OP_PONG: 10
        MaxFrameBytes: 1048576
        Decode: function(jsonText as String) as Object
            return m.real.Decode(jsonText)
        end function
        ParseFrames: function(buf as Object) as Object
            m.parseCalls = m.parseCalls + 1
            view = []
            for each b in buf.data
                view.Push(b)
            end for
            m.views.Push(view)
            if m.script <> invalid then
                r = m.script[m.callI]
                m.callI = m.callI + 1
                return r
            end if
            ' REAL parser over the accumulated native bytes (zero-payload
            ' control frames only — the headless-legal class).
            return m.real.ParseFrames(buf.data)
        end function
        RemainderBuffer: function(buf as Object, consumed as Integer) as Object
            tail = []
            i = consumed
            while i < buf.data.Count()
                tail.Push(buf.data[i])
                i = i + 1
            end while
            return hubDrainBuf(tail)
        end function
        BuildPongFrame: function(payloadBytes as Object) as Object
            ' Count-only stand-in (real builder is roByteArray-bound, device
            ' plan): the short-write legs compare the send count against this.
            return { Count: function() as Integer
                return 2
            end function }
        end function
    }
end function

sub hubSeedDrainGlobals(sock as Object, proto as Object, handshakeDone as Boolean)
    g = GetGlobalAA()
    g.hdr_fails = 0
    g.appendTotal = 0
    g.proto = proto
    g.sock = sock
    g.buffer = hubDrainBuf(invalid)
    g.handshakeDone = handshakeDone
    g.pendingEvents = []
    g.stopped = false
    g.top = {
        event: invalid
        connectionState: "open"
        config: { serverId: "srv-1" }
        UnObserveField: sub(field as String)
        end sub
    }
end sub

sub hubDrainFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HUBDRAIN-FAIL " + note
end sub

function hubCmdFrame(mediaId as String) as Object
    return {
        opcode: 1
        payload: "{""type"":""pending_command"",""command"":""play_media"",""media_id"":""" + mediaId + """,""title"":""T""}"
        payloadBytes: invalid
    }
end function

' --- Legs -------------------------------------------------------------------

' The crown (finding roku-025): ONE roSocketEvent covering a burst whose
' second frame is SPLIT across the chunk boundary. Zero-payload control
' frames ride the REAL parser (measured headless-legal; payload-bearing
' frames are device-only under the brs roByteArray gap). Chunk A =
' [pong complete + the FIRST byte of the close header], chunk B = [the close
' length byte]. Pre-cure the body read chunk A only: the lone 0x88 stalled
' forever (no follow-up event is guaranteed for the rest of the burst — the
' Alexa push silently never arriving). Post-cure the whole burst drains in
' one pass: two parses, the split close completed by the SAME pass, the
' accumulator empty, the connection kept (a close frame is not a command-
' channel death — this consumer drops only on a real socket death).
sub TestHubDrainSplitFrameCompletesInOneEvent()
    proto = hubDrainProto(invalid)
    sock = hubDrainSock([
        { bytes: [138, 0, 136], n: 0 },
        { bytes: [0], n: 0 }
    ])
    hubSeedDrainGlobals(sock, proto, true)
    ret = HandleSocketEvent()
    if ret <> true then hubDrainFail("a drained control-frame burst must keep the socket up")
    if sock.i <> 2 then hubDrainFail("drain read " + Str(sock.i).Trim() + " chunks, expected 2 in one event")
    if proto.parseCalls <> 2 then hubDrainFail("ParseFrames called " + Str(proto.parseCalls).Trim() + " times, expected 2")
    if GetGlobalAA().buffer.Count() <> 0 then hubDrainFail("residual " + Str(GetGlobalAA().buffer.Count()).Trim() + " bytes stalled after a fully consumed burst")
    if GetGlobalAA().appendTotal <> 2 then hubDrainFail("product Append ran " + Str(GetGlobalAA().appendTotal).Trim() + " times, expected once per drained chunk")
    ' The second parse view must carry the split header byte from chunk A
    ' (trimmed remainder 1 + the length byte from chunk B): the parser can
    ' only complete the close because the drain fed it the SAME stream.
    if proto.views.Count() = 2 and proto.views[1].Count() <> 2 then hubDrainFail("second parse saw " + Str(proto.views[1].Count()).Trim() + " bytes, expected the 2-byte continuation of the same stream")
    if GetGlobalAA().top.event <> invalid then hubDrainFail("spurious scene event on a payload-free burst")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubDrainSplitFrameCompletesInOneEvent passed"
end sub

' MN-14 coalescing across the drain: the whole drain is ONE recv pass, so
' commands decoded in chunk A and chunk B ship as a SINGLE {kind:"batch"}
' field write — never racing same-field writes SceneGraph would coalesce
' into (at most) the last.
sub TestHubDrainBatchAcrossChunksOneWrite()
    script = [
        { frames: [ hubCmdFrame("m1") ], consumed: 5, rejectedOversize: false },
        { frames: [ hubCmdFrame("m2"), hubCmdFrame("m3") ], consumed: 5, rejectedOversize: false }
    ]
    proto = hubDrainProto(script)
    sock = hubDrainSock([
        { bytes: [1, 2, 3, 4, 5], n: 0 },
        { bytes: [6, 7, 8, 9, 10], n: 0 }
    ])
    hubSeedDrainGlobals(sock, proto, true)
    ret = HandleSocketEvent()
    if ret <> true then hubDrainFail("a clean drained burst must keep the socket up")
    ev = GetGlobalAA().top.event
    if ev = invalid then hubDrainFail("burst emitted no field write at all")
    if ev <> invalid and ev.kind <> "batch" then hubDrainFail("burst wrote kind " + ev.kind + " — per-chunk writes are back")
    if ev <> invalid and ev.kind = "batch" and ev.items.Count() <> 3 then hubDrainFail("batch carries " + Str(ev.items.Count()).Trim() + " events, expected 3")
    if ev <> invalid and ev.kind = "batch" and ev.items[0].mediaId <> "m1" then hubDrainFail("batch lost scene order")
    if ev <> invalid and ev.kind = "batch" and ev.items[0].serverId <> "srv-1" then hubDrainFail("command lost its serverId")
    if GetGlobalAA().buffer.Count() <> 0 then hubDrainFail("consumed bytes were not trimmed from the accumulator")
    if GetGlobalAA().pendingEvents.Count() <> 0 then hubDrainFail("the flush left the queue non-empty")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubDrainBatchAcrossChunksOneWrite passed"
end sub

' Peer close MID-DRAIN: the commands already decoded in this pass ship before
' the drop (MN-14 custody extended across the drain — pre-cure the death
' could only strand them when it came on a later chunk, since the body never
' read one).
sub TestHubDrainPeerCloseShipsDecodedBeforeDeath()
    script = [ { frames: [ hubCmdFrame("m1") ], consumed: 10, rejectedOversize: false },
               { frames: [], consumed: 0, rejectedOversize: false } ]
    proto = hubDrainProto(script)
    sock = hubDrainSock([
        { bytes: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], n: 0 },
        { bytes: invalid, n: 0 }
    ])
    hubSeedDrainGlobals(sock, proto, true)
    ret = HandleSocketEvent()
    if ret <> false then hubDrainFail("peer close must drop to the ladder")
    ev = GetGlobalAA().top.event
    if ev = invalid then hubDrainFail("the decoded command was stranded by the mid-drain death")
    if ev <> invalid and ev.kind <> "pending_command" then hubDrainFail("flushed event kind " + ev.kind)
    if ev <> invalid and ev.mediaId <> "m1" then hubDrainFail("flushed command lost its mediaId")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubDrainPeerCloseShipsDecodedBeforeDeath passed"
end sub

' A negative read on a socket the probe said readable keeps THIS file's
' posture (unchanged by the cure): an error, not a transient — drop into the
' ladder. (The SyncPlayTask sibling keeps the connection on would-block; the
' divergence is the shipped law of each file and is deliberate.)
sub TestHubDrainNegativeReadDrops()
    proto = hubDrainProto(invalid)
    sock = hubDrainSock([{ bytes: invalid, n: -1 }])
    hubSeedDrainGlobals(sock, proto, true)
    ret = HandleSocketEvent()
    if ret <> false then hubDrainFail("a negative read must drop the hub command socket (file posture)")
    if proto.parseCalls <> 0 then hubDrainFail("a failed read was parsed anyway")
    if GetGlobalAA().top.event <> invalid then hubDrainFail("failed read emitted a scene event")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubDrainNegativeReadDrops passed"
end sub

' The handshake gate sits BEFORE the drain: while the 101 is still being
' read by WaitForConnect, a stray socket event costs zero probes and zero
' reads (the old body consumed a Receive whose bytes it then threw away —
' the gate relocation is the belt that stops that loss class).
sub TestHubHandshakeGateSkipsDrain()
    proto = hubDrainProto(invalid)
    sock = hubDrainSock([{ bytes: [1, 2, 3], n: 0 }])
    hubSeedDrainGlobals(sock, proto, false)
    ret = HandleSocketEvent()
    if ret <> true then hubDrainFail("a pre-handshake event must keep the connection up")
    if sock.i <> 0 then hubDrainFail("the pre-handshake gate read " + Str(sock.i).Trim() + " chunks it will throw away")
    if proto.parseCalls <> 0 then hubDrainFail("pre-handshake bytes were parsed")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubHandshakeGateSkipsDrain passed"
end sub

' Pong short-write mid-pass (MN-11): HandleFrame invalidates the socket; the
' death path must ship the command already queued in the SAME pass before
' returning false.
sub TestHubPongShortWriteShipsPendingFirst()
    script = [ { frames: [ hubCmdFrame("m1"), { opcode: 9, payload: "", payloadBytes: invalid } ], consumed: 5, rejectedOversize: false } ]
    proto = hubDrainProto(script)
    sock = hubDrainSock([{ bytes: [1, 2, 3, 4, 5], n: 0 }])
    sock.sendRet = 0 ' short write: 0 < pong.Count() = 2
    hubSeedDrainGlobals(sock, proto, true)
    ret = HandleSocketEvent()
    if ret <> false then hubDrainFail("a short pong write must drop to the ladder")
    ev = GetGlobalAA().top.event
    if ev = invalid or ev.kind <> "pending_command" then hubDrainFail("the short-write death stranded the decoded command")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubPongShortWriteShipsPendingFirst passed"
end sub

' ParseFrames rejection (M-ROKU-39 parity, CHECK66 R3 class) mid-drain drops
' the desynced stream — and flushes what already decoded first.
sub TestHubRejectedOversizeDropsWithFlush()
    script = [
        { frames: [ hubCmdFrame("m1") ], consumed: 5, rejectedOversize: false },
        { frames: [], consumed: 0, rejectedOversize: true }
    ]
    proto = hubDrainProto(script)
    sock = hubDrainSock([
        { bytes: [1, 2, 3, 4, 5], n: 0 },
        { bytes: [6, 7, 8, 9, 10], n: 0 }
    ])
    hubSeedDrainGlobals(sock, proto, true)
    ret = HandleSocketEvent()
    if ret <> false then hubDrainFail("a rejected declared length must drop the socket")
    ev = GetGlobalAA().top.event
    if ev = invalid or ev.kind <> "pending_command" then hubDrainFail("the rejection drop stranded the decoded command")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubRejectedOversizeDropsWithFlush passed"
end sub

' An event that fires with nothing readable (spurious/coalesced
' roSocketEvent) costs ONE probe and zero reads — the no-spin half of the
' DiscoveryTask drain pattern.
sub TestHubIdleEventProbesWithoutReading()
    proto = hubDrainProto(invalid)
    sock = hubDrainSock([])
    hubSeedDrainGlobals(sock, proto, true)
    ret = HandleSocketEvent()
    if ret <> true then hubDrainFail("an idle event must keep the connection up")
    if sock.i <> 0 then hubDrainFail("the idle pass read " + Str(sock.i).Trim() + " times without a readable probe answering first")
    if proto.parseCalls <> 0 then hubDrainFail("the idle pass parsed")
    if GetGlobalAA().top.event <> invalid then hubDrainFail("the idle pass emitted a scene event")
    if GetGlobalAA().hdr_fails = 0 then print "TestHubIdleEventProbesWithoutReading passed"
end sub
