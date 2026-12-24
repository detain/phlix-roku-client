' ============================================================================
' Headless unit suite: the [finding roku-025 / S-roku-022] read-drain custody
' laws in components/SyncPlayTask.brs HandleSocketEvent.
'
' Door: components/SyncPlayTask.brs ONLY (the one-component-per-suite law —
' the SyncPlayTaskInboundLaws/OutboundLaws/TransportReplay precedent). The
' legs drive the SHIPPED HandleSocketEvent verbatim: the drain control flow
' (IsReadable probe -> Receive -> Append -> ParseFrames -> trim -> cap ->
' route -> ONE batched field write, with every death path flushing what
' already decoded) is the subject under test and is never replicated here.
'
' brs gap (measured, same family pinned in tests/scripts/run-headless-unit.mjs
' EXCLUDED_TESTS for the builder suite): brs cannot construct or read a
' roByteArray — CreateObject("roByteArray").Push faults (the identical gap
' that keeps BuildClientFrame/RemainderBuffer device-only). So the BYTE
' TRANSPORT is shimmed at exactly one seam: the fake socket's Receive stages
' the scripted chunk straight into the stand-in accumulator (whose Append is
' a counted no-op — the product still calls it once per drained chunk, and
' the legs pin that count), and the fake proto either delegates ParseFrames/
' RemainderBuffer to the REAL SyncPlayProtocol over the accumulated native
' byte array, or hands the product a canned parse verdict for the
' payload-bearing legs (payload-bearing ParseFrames is itself device-only —
' the product-internal payBA, SyncPlayProtocol.test.brs framing law). From
' the parse verdict down — route, batch, flush-before-death, caps — every
' line executed is shipped product code.
'
' The crown leg (TestDrainBurstSplitFrameCompletesInOneEvent) runs the REAL
' parser across a frame split over the chunk boundary: the pre-cure body read
' exactly one 4096-byte chunk per roSocketEvent and returned, so the trailing
' partial byte stalled as a permanent partial frame — the finding's class.
'
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' ============================================================================

' Stand-in accumulator: a native array under .data plus the two members the
' product calls on m.buffer (Append, Count). Append is a counted no-op — the
' fake Receive already staged the bytes (brs roByteArray gap, header) — and
' bumps a GLOBAL counter because the product REPLACES m.buffer with a fresh
' RemainderBuffer result after every consumed pass (per-object counts would
' only ever see the last chunk).
function drainBufWrap(bytes as Object) as Object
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
' bytes <> invalid  -> stage into the live stand-in buffer, return its length.
' bytes = invalid   -> return n verbatim (-1 would-block / 0 peer-closed).
' IsReadable answers true while steps remain — the documented non-blocking
' probe the cure adopts from DiscoveryTask.brs.
function drainSock(steps as Object) as Object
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

' Thin delegation (makeTaskInboundProto idiom): everything the route legs need
' forwards to a REAL SyncPlayProtocol(); only the brs-gap members are stood in.
' parseScript <> invalid switches ParseFrames to canned verdicts — the
' payload-bearing legs, where the real parser is device-only (payBA).
function drainProto(parseScript as Object) as Object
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
        IsSpecInboundType: function(t as String) as Boolean
            return m.real.IsSpecInboundType(t)
        end function
        SpecSceneEvent: function(msg as Object) as Object
            return m.real.SpecSceneEvent(msg)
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
            ' frames only — brs-legal per the framing law above).
            return m.real.ParseFrames(buf.data)
        end function
        RemainderBuffer: function(buf as Object, consumed as Integer) as Object
            tail = []
            i = consumed
            while i < buf.data.Count()
                tail.Push(buf.data[i])
                i = i + 1
            end while
            return drainBufWrap(tail)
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

sub seedDrainGlobals(sock as Object, proto as Object)
    g = GetGlobalAA()
    g.hdr_fails = 0
    g.appendTotal = 0
    g.proto = proto
    g.sock = sock
    g.buffer = drainBufWrap(invalid)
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

sub drainFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "DRAIN-FAIL " + note
end sub

function drainChatFrame(msgText as String) as Object
    return { opcode: 1, payload: msgText, payloadBytes: invalid }
end function

' --- Legs -------------------------------------------------------------------

' The crown (finding roku-025): ONE roSocketEvent covering a burst whose
' second frame is SPLIT across the chunk boundary. Zero-payload control
' frames ride the REAL parser (measured headless-legal: pong/close carry no
' payBA decode; a TEXT frame is device-only under the brs roByteArray gap,
' so the payload-bearing legs below drive canned parse verdicts instead).
' Chunk A = [pong complete + the FIRST byte of the close header], chunk B =
' [the close length byte]. Pre-cure the body read chunk A only: the lone
' 0x88 stalled forever (no follow-up event is guaranteed for the rest of the
' burst). Post-cure the whole burst drains in one pass: two parses, the
' close frame completed and seen, the accumulator empty, the connection
' dropped through the ladder arm.
sub TestDrainBurstSplitFrameCompletesInOneEvent()
    proto = drainProto(invalid)
    sock = drainSock([
        { bytes: [138, 0, 136], n: 0 },
        { bytes: [0], n: 0 }
    ])
    seedDrainGlobals(sock, proto)
    ret = HandleSocketEvent()
    if ret <> false then drainFail("close frame in chunk B must drop to the ladder")
    if sock.i <> 2 then drainFail("drain read " + Str(sock.i).Trim() + " chunks, expected 2 in one event")
    if proto.parseCalls <> 2 then drainFail("ParseFrames called " + Str(proto.parseCalls).Trim() + " times, expected 2")
    if GetGlobalAA().buffer.Count() <> 0 then drainFail("residual " + Str(GetGlobalAA().buffer.Count()).Trim() + " bytes stalled after a fully consumed burst")
    if GetGlobalAA().appendTotal <> 2 then drainFail("product Append ran " + Str(GetGlobalAA().appendTotal).Trim() + " times, expected once per drained chunk")
    ' The second parse view must carry the split header byte from chunk A
    ' (trimmed remainder 1 + the length byte from chunk B): the parser can
    ' only complete the close because the drain fed it the SAME stream.
    if proto.views.Count() = 2 and proto.views[1].Count() <> 2 then drainFail("second parse saw " + Str(proto.views[1].Count()).Trim() + " bytes, expected the 2-byte continuation of the same stream")
    if GetGlobalAA().top.event <> invalid then drainFail("spurious scene event on a payload-free burst")
    if GetGlobalAA().hdr_fails = 0 then print "TestDrainBurstSplitFrameCompletesInOneEvent passed"
end sub

' Would-block (n < 0) ENDS the pass quietly: the burst is drained, nothing
' decoded is lost, and the connection STAYS UP (the file's own posture for a
' negative receive — the old body returned true here; the drain keeps it).
sub TestDrainWouldBlockEndsPassQuietly()
    proto = drainProto(invalid)
    sock = drainSock([{ bytes: invalid, n: -1 }])
    seedDrainGlobals(sock, proto)
    ret = HandleSocketEvent()
    if ret <> true then drainFail("would-block must not drop the socket")
    if proto.parseCalls <> 0 then drainFail("a would-block read was parsed anyway")
    if GetGlobalAA().appendTotal <> 0 then drainFail("nothing was received but Append ran")
    if GetGlobalAA().top.event <> invalid then drainFail("would-block emitted a scene event")
    if GetGlobalAA().hdr_fails = 0 then print "TestDrainWouldBlockEndsPassQuietly passed"
end sub

' Peer close MID-DRAIN: the events already decoded in this pass ship before
' the drop (MN-14 custody extended across the drain — the old body could only
' strand them when the death came on a later chunk, since it never read one).
sub TestDrainPeerCloseShipsDecodedBeforeDeath()
    chat = "{""type"":""syncplay_chat"",""member_id"":""m1"",""member_name"":""Ada"",""message"":""hi""}"
    script = [
        { frames: [ drainChatFrame(chat) ], consumed: 10, rejectedOversize: false },
        { frames: [], consumed: 0, rejectedOversize: false }
    ]
    proto = drainProto(script)
    sock = drainSock([
        { bytes: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], n: 0 },
        { bytes: invalid, n: 0 }
    ])
    seedDrainGlobals(sock, proto)
    ret = HandleSocketEvent()
    if ret <> false then drainFail("peer close must drop to the ladder")
    ev = GetGlobalAA().top.event
    if ev = invalid then drainFail("the decoded chat event was stranded by the mid-drain death")
    if ev <> invalid and ev.kind <> "chat" then drainFail("flushed event kind " + ev.kind)
    if ev <> invalid and ev.message <> "hi" then drainFail("flushed chat lost its message")
    if GetGlobalAA().hdr_fails = 0 then print "TestDrainPeerCloseShipsDecodedBeforeDeath passed"
end sub

' One recv pass = ONE field write, even when the pass spans several chunks:
' chunk A decodes one chat, chunk B decodes two more — the scene must see a
' single {kind:"batch"} envelope of THREE, never three racing same-field
' writes (SceneGraph coalescing law, MN-14).
sub TestDrainBatchEmitsOneFieldWriteForBurst()
    c1 = "{""type"":""syncplay_chat"",""member_id"":""m1"",""message"":""one""}"
    c2 = "{""type"":""syncplay_chat"",""member_id"":""m2"",""message"":""two""}"
    c3 = "{""type"":""syncplay_chat"",""member_id"":""m3"",""message"":""three""}"
    script = [
        { frames: [ drainChatFrame(c1) ], consumed: 5, rejectedOversize: false },
        { frames: [ drainChatFrame(c2), drainChatFrame(c3) ], consumed: 5, rejectedOversize: false }
    ]
    proto = drainProto(script)
    sock = drainSock([
        { bytes: [1, 2, 3, 4, 5], n: 0 },
        { bytes: [6, 7, 8, 9, 10], n: 0 }
    ])
    seedDrainGlobals(sock, proto)
    ret = HandleSocketEvent()
    if ret <> true then drainFail("a clean drained burst must keep the socket up")
    ev = GetGlobalAA().top.event
    if ev = invalid then drainFail("burst emitted no field write at all")
    if ev <> invalid and ev.kind <> "batch" then drainFail("burst wrote kind " + ev.kind + " — coalescing regrown per chunk")
    if ev <> invalid and ev.kind = "batch" and ev.items.Count() <> 3 then drainFail("batch carries " + Str(ev.items.Count()).Trim() + " events, expected 3")
    if GetGlobalAA().buffer.Count() <> 0 then drainFail("consumed bytes were not trimmed from the accumulator")
    if GetGlobalAA().hdr_fails = 0 then print "TestDrainBatchEmitsOneFieldWriteForBurst passed"
end sub

' Pong short-write mid-pass (MN-11): the drop must still ship the chat event
' decoded earlier in the SAME pass — pre-cure this path returned false with
' the pending batch stranded (only reachable across chunks now, but the
' custody law is what the leg pins).
sub TestDrainPongShortWriteShipsPendingFirst()
    c1 = "{""type"":""syncplay_chat"",""member_id"":""m1"",""message"":""hi""}"
    script = [ { frames: [ drainChatFrame(c1), { opcode: 9, payload: "", payloadBytes: invalid } ], consumed: 5, rejectedOversize: false } ]
    proto = drainProto(script)
    sock = drainSock([{ bytes: [1, 2, 3, 4, 5], n: 0 }])
    sock.sendRet = 0 ' short write: 0 < pong.Count() = 2
    seedDrainGlobals(sock, proto)
    ret = HandleSocketEvent()
    if ret <> false then drainFail("a short pong write must drop to the ladder")
    ev = GetGlobalAA().top.event
    if ev = invalid or ev.kind <> "chat" then drainFail("the short-write death stranded the decoded chat event")
    if GetGlobalAA().hdr_fails = 0 then print "TestDrainPongShortWriteShipsPendingFirst passed"
end sub

' The M-ROKU-39 residual cap is enforced INSIDE the drain (per drained chunk,
' not once per event): an incomplete-frame flood past MaxFrameBytes + one
' chunk + headroom drops even though the socket is still readable. (Green at
' base too — the cap posture is unchanged; the leg pins the relocation.)
sub TestDrainResidualCapTripsMidDrain()
    proto = drainProto([{ frames: [], consumed: 0, rejectedOversize: false }])
    proto.MaxFrameBytes = 8 ' cap = 8 + 4096 + 64 = 4168
    junk = CreateObject("roArray", 0, true)
    for i = 1 to 4200
        junk.Push(65)
    end for
    sock = drainSock([
        { bytes: junk, n: 0 },
        { bytes: [1], n: 0 }
    ])
    seedDrainGlobals(sock, proto)
    ret = HandleSocketEvent()
    if ret <> false then drainFail("the over-bound residual must drop the socket")
    if sock.i <> 1 then drainFail("the drain kept reading past the cap drop (" + Str(sock.i).Trim() + " chunks)")
    if proto.parseCalls <> 1 then drainFail("cap tripped without the parse verdict that grew the buffer")
    if GetGlobalAA().hdr_fails = 0 then print "TestDrainResidualCapTripsMidDrain passed"
end sub

' An event that fires with nothing readable (spurious/coalesced roSocketEvent)
' costs ONE probe and zero reads — the no-spin half of the DiscoveryTask
' drain pattern. Pre-cure this leg convicts differently: the old body read
' unconditionally (a Receive on an empty socket burns a syscall and returns
' would-block); the drain pattern's contract is probe-first.
sub TestDrainIdleEventProbesWithoutReading()
    proto = drainProto(invalid)
    sock = drainSock([])
    seedDrainGlobals(sock, proto)
    ret = HandleSocketEvent()
    if ret <> true then drainFail("an idle event must keep the connection up")
    if sock.i <> 0 then drainFail("the idle pass read " + Str(sock.i).Trim() + " times without a readable probe answering first")
    if proto.parseCalls <> 0 then drainFail("the idle pass parsed")
    if GetGlobalAA().top.event <> invalid then drainFail("the idle pass emitted a scene event")
    if GetGlobalAA().hdr_fails = 0 then print "TestDrainIdleEventProbesWithoutReading passed"
end sub
