' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/SyncPlayProtocol.test.brs

' ===========================================
' SyncPlayProtocol Unit Tests
' ===========================================
' [S-roku-16] Framing coverage law (phlix-roku-018 / phlix-roku-049): the
' ParseFrames family at the end of this file EXECUTES the frame-parser custody
' laws headless — the parser itself is brs-legal (it only integer-indexes its
' buffer, and brs native RoArray carries that). The roByteArray-dependent
' outbound builders (BuildClientFrame/BuildTextFrame/BuildCloseFrame/
' BuildPongFrame/NewWebSocketKey/RemainderBuffer) and the 'not'-operator
' helper (XorByte) stay per-test EXCLUDED with measured file:line evidence in
' tests/scripts/run-headless-unit.mjs (EXCLUDED_TESTS, pinned by
' EXCLUSION_CHECKS); payload-bearing ParseFrames legs need the product-
' internal payBA (:329) and continuation assembly needs m.fragBytes.Append
' (:368), so they are device-only too. Arming the harness trailer sentinel for
' this suite additionally exposed five pre-existing VACUOUS legs (the timesync
' family: TimeSyncInitialState/Max1/Reset/AddPong x2) — brs aborts on the
' product's 'as Double' typed returns the device coerces; they now sit on the
' measured EXCLUDED_TESTS list with signature pins. The full family runs
' on-box through the Rooibos device plan (tests/rooibos/unit-batch.spec.bs).
' [S-roku-038, review roku-044/roku-060] the ParseFrames belt widened: the
' 127-form now carries the payLen<0 disjunct its 126 twin ships (a defence-
' in-depth belt - unreachable from any byte vector behind the high-word and
' sign-bit guards), and RSV!=0 plus reserved opcodes 3-7 are header-level
' protocol violations closing through the existing rejectedOversize arm.
' The old ReservedOpcodeNoSlotPoison leg ROTATED with the law (silent drop
' -> rejection); the new legs are zero-payload pure-math vectors, headless-
' executable under the same framing law as the rest of this family.

sub TestSyncPlayProtocolInit()
    ' Test initialization
    proto = SyncPlayProtocol()
    assertTrue(proto <> invalid)
    assertEqual(proto.PROTOCOL_VERSION, 1)
    print "TestSyncPlayProtocolInit passed"
end sub

sub TestSyncPlayProtocolOpcodeConstants()
    ' Test opcode constants are defined
    proto = SyncPlayProtocol()
    assertEqual(proto.OP_TEXT, 1)
    assertEqual(proto.OP_CLOSE, 8)
    assertEqual(proto.OP_PING, 9)
    assertEqual(proto.OP_PONG, 10)
    print "TestSyncPlayProtocolOpcodeConstants passed"
end sub

sub TestSyncPlayProtocolTimeSyncConstants()
    ' Test TimeSync constants are defined
    proto = SyncPlayProtocol()
    assertEqual(proto.OFFSET_SAMPLE_COUNT, 5)
    assertEqual(proto.MAX_RTT, 5000)
    assertEqual(proto.DRIFT_MIN, 0.99)
    assertEqual(proto.DRIFT_MAX, 1.01)
    assertEqual(proto.DRIFT_FACTOR, 0.1)
    print "TestSyncPlayProtocolTimeSyncConstants passed"
end sub

sub TestSyncPlayProtocolNewWebSocketKey()
    ' Test NewWebSocketKey generates a base64 string
    proto = SyncPlayProtocol()
    key = proto.NewWebSocketKey()
    assertTrue(key <> invalid)
    assertTrue(key.Len() > 0)
    print "TestSyncPlayProtocolNewWebSocketKey passed"
end sub

sub TestSyncPlayProtocolNewWebSocketKeyUniqueness()
    ' Test NewWebSocketKey generates different keys
    proto = SyncPlayProtocol()
    key1 = proto.NewWebSocketKey()
    key2 = proto.NewWebSocketKey()
    ' Keys may or may not be different (random), but both should be valid base64
    assertTrue(key1 <> invalid)
    assertTrue(key2 <> invalid)
    print "TestSyncPlayProtocolNewWebSocketKeyUniqueness passed"
end sub

sub TestSyncPlayProtocolXorByte()
    ' Test XorByte function
    proto = SyncPlayProtocol()
    ' XOR of 1 and 1 should be 0
    result = proto.XorByte(1, 1)
    assertEqual(result, 0)
    ' XOR of 1 and 0 should be 1
    result = proto.XorByte(1, 0)
    assertEqual(result, 1)
    ' XOR of 255 and 255 should be 0
    result = proto.XorByte(255, 255)
    assertEqual(result, 0)
    print "TestSyncPlayProtocolXorByte passed"
end sub

sub TestSyncPlayProtocolBuildClientFrameEmpty()
    ' Test BuildClientFrame with empty payload
    proto = SyncPlayProtocol()
    empty = CreateObject("roByteArray")
    frame = proto.BuildClientFrame(proto.OP_TEXT, empty)
    assertTrue(frame <> invalid)
    assertTrue(frame.Count() >= 2)
    print "TestSyncPlayProtocolBuildClientFrameEmpty passed"
end sub

sub TestSyncPlayProtocolBuildTextFrame()
    ' Test BuildTextFrame creates a masked text frame
    proto = SyncPlayProtocol()
    frame = proto.BuildTextFrame("hello")
    assertTrue(frame <> invalid)
    assertTrue(frame.Count() > 5)
    print "TestSyncPlayProtocolBuildTextFrame passed"
end sub

sub TestSyncPlayProtocolBuildCloseFrame()
    ' Test BuildCloseFrame creates a close frame
    proto = SyncPlayProtocol()
    frame = proto.BuildCloseFrame()
    assertTrue(frame <> invalid)
    print "TestSyncPlayProtocolBuildCloseFrame passed"
end sub

sub TestSyncPlayProtocolBuildPongFrame()
    ' Test BuildPongFrame creates a pong frame
    proto = SyncPlayProtocol()
    empty = CreateObject("roByteArray")
    frame = proto.BuildPongFrame(empty)
    assertTrue(frame <> invalid)
    print "TestSyncPlayProtocolBuildPongFrame passed"
end sub

sub TestSyncPlayProtocolBuildHandshakeRequest()
    ' Test BuildHandshakeRequest generates valid HTTP request.
    ' :8097 law since phlix-server 424c14d0: the path is the BARE "/syncplay"
    ' (no ?token= query) - the credential rides the extraHeaders carrier, pinned
    ' in TestSyncPlayProtocolBuildHandshakeRequestWithBearerOffer below.
    ' [S-roku-16] RE-ADMITTED headless: the old exclusion blamed a roByteArray
    ' .Push path inside BuildHandshakeRequest, but the builder is pure string
    ' ops (SyncPlayProtocol.brs:580-609, measured); the only real blocker was
    ' the TEST-side proto.NewWebSocketKey() call, whose key generator IS
    ' roByteArray-bound (:516/:519). A literal RFC6455 sample key makes this
    ' leg drive the shipped builder for real; key generation itself stays
    ' excluded (TestSyncPlayProtocolNewWebSocketKey*).
    proto = SyncPlayProtocol()
    keyB64 = "dGhlIHNhbXBsZSBub25jZQ=="
    req = proto.BuildHandshakeRequest("localhost", 8097, "/syncplay", keyB64)
    assertTrue(req <> invalid)
    assertTrue(req.Instr(0, "GET /syncplay HTTP/1.1") >= 0)
    assertTrue(req.Instr(0, "Upgrade: websocket") >= 0)
    assertTrue(req.Instr(0, "Connection: Upgrade") >= 0)
    assertTrue(req.Instr(0, "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==") >= 0)
    ' No credential carrier without extraHeaders, and never a URL query token.
    assertTrue(req.Instr(0, "Sec-WebSocket-Protocol") < 0)
    assertTrue(req.Instr(0, "token=") < 0)
    print "TestSyncPlayProtocolBuildHandshakeRequest passed"
end sub

sub TestSyncPlayProtocolBearerSubprotocolOffer()
    ' Two-entry offer law: marker entry first, raw JWT second, comma-space
    ' joined; "" for no credential (empty protocol-ids are an illegal offer).
    proto = SyncPlayProtocol()
    assertEqual(proto.BEARER_SUBPROTOCOL, "bearer")
    assertEqual(proto.BearerSubprotocolOffer("abc.def.ghi"), "bearer, abc.def.ghi")
    assertEqual(proto.BearerSubprotocolOffer(""), "")
    ' JWT chars are RFC 7230 token chars - verbatim, NOT url-encoded.
    jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnLXRlc3Q"
    offer = proto.BearerSubprotocolOffer(jwt)
    assertEqual(offer, "bearer, " + jwt)
    assertTrue(offer.Instr(0, "%") < 0)
    print "TestSyncPlayProtocolBearerSubprotocolOffer passed"
end sub

sub TestSyncPlayProtocolBuildHandshakeRequestWithBearerOffer()
    ' The :8097 dial puts the offer on a header line, before the terminating
    ' blank line (SyncPlayTask.WaitForConnect passes exactly this shape).
    ' [S-roku-16] RE-ADMITTED headless with the same literal sample key as
    ' TestSyncPlayProtocolBuildHandshakeRequest (builder is pure string ops;
    ' only the key generator was roByteArray-bound).
    proto = SyncPlayProtocol()
    keyB64 = "dGhlIHNhbXBsZSBub25jZQ=="
    offer = proto.BearerSubprotocolOffer("jwt.value_here")
    req = proto.BuildHandshakeRequest("localhost", 8097, "/syncplay", keyB64, { "Sec-WebSocket-Protocol": offer })
    assertTrue(req.Instr(0, "GET /syncplay HTTP/1.1") >= 0)
    assertTrue(req.Instr(0, "Sec-WebSocket-Protocol: bearer, jwt.value_here" + Chr(13) + Chr(10)) >= 0)
    ' The credential must never appear in the request-line query.
    assertTrue(req.Instr(0, "?token=") < 0)
    print "TestSyncPlayProtocolBuildHandshakeRequestWithBearerOffer passed"
end sub

sub TestSyncPlayProtocolBuildHandshakeRequestCrlfRefused()
    ' [phlix-roku-036] every spliced request field is CR/LF-screened BEFORE
    ' assembly: a lone CR, a lone LF, or a full CRLF in host, path, or the
    ' Sec-WebSocket-Key value returns invalid (typed refusal) - the crafted
    ' bytes never exist, so no caller can send them. Key stays a real String
    ' on the hostile legs (brs refuses invalid for the as-String formal -
    ' same law that excludes the key GENERATOR here; passing the poisoned
    ' literal is exactly what a hostile hub JSON / cfg.path override yields).
    proto = SyncPlayProtocol()
    keyB64 = "dGhlIHNhbXBsZSBub25jZQ=="
    crlf = Chr(13) + Chr(10)
    ' Host smuggling a whole header line - and the two lone-terminator forms.
    assertEqual(proto.BuildHandshakeRequest("evil" + crlf + "X-Injected: 1", 8097, "/syncplay", keyB64), invalid)
    assertEqual(proto.BuildHandshakeRequest("evil" + Chr(13), 8097, "/syncplay", keyB64), invalid)
    assertEqual(proto.BuildHandshakeRequest("evil" + Chr(10), 8097, "/syncplay", keyB64), invalid)
    ' Path cutting the request line short (the hub serverId ride shape - the
    ' dial site pre-refuses it via IsSafeContentId (MJ-18/CHECK77 R3); this is
    ' the codec's own second choke).
    assertEqual(proto.BuildHandshakeRequest("localhost", 8097, "/syncplay" + crlf + "GET /evil HTTP/1.1", keyB64), invalid)
    ' Key echo-carrier with a bare LF closing its header early.
    assertEqual(proto.BuildHandshakeRequest("localhost", 8097, "/syncplay", keyB64 + Chr(10)), invalid)
    print "TestSyncPlayProtocolBuildHandshakeRequestCrlfRefused passed"
end sub

sub TestSyncPlayProtocolBuildHandshakeRequestHeaderCrlfRefused()
    ' [phlix-roku-036] extraHeaders screening BOTH ways: a value carrying a
    ' CRLF (the classic response-splitting shape) and a header NAME carrying
    ' a lone CR/LF (AddReplace lets any string be a key - the verbatim splice
    ' would write it into the request raw).
    proto = SyncPlayProtocol()
    keyB64 = "dGhlIHNhbXBsZSBub25jZQ=="
    crlf = Chr(13) + Chr(10)
    poisonedValue = {}
    poisonedValue.AddReplace("X-H", "a" + crlf + "injected: 1")
    assertEqual(proto.BuildHandshakeRequest("localhost", 8097, "/syncplay", keyB64, poisonedValue), invalid)
    poisonedName = {}
    poisonedName.AddReplace("Good", "ok")
    poisonedName.AddReplace("Bad" + Chr(10) + "Name", "v")
    assertEqual(proto.BuildHandshakeRequest("localhost", 8097, "/syncplay", keyB64, poisonedName), invalid)
    print "TestSyncPlayProtocolBuildHandshakeRequestHeaderCrlfRefused passed"
end sub

sub TestSyncPlayProtocolBuildHandshakeRequestCleanAdmitted()
    ' [phlix-roku-036] over-refusal guard: the sanctioned SHAPES must still
    ' assemble exactly as before the screening landed - bare path with no
    ' offer header, and the bearer offer + Authorization carriers on clean
    ' values (mirrors the assertions of the two pre-existing builder tests).
    proto = SyncPlayProtocol()
    keyB64 = "dGhlIHNhbXBsZSBub25jZQ=="
    req = proto.BuildHandshakeRequest("localhost", 8097, "/syncplay", keyB64)
    assertTrue(req <> invalid)
    assertTrue(req.Instr(0, "GET /syncplay HTTP/1.1") >= 0)
    assertTrue(req.Instr(0, "Host: localhost:8097") >= 0)
    assertTrue(req.Instr(0, "Sec-WebSocket-Key: " + keyB64) >= 0)
    assertTrue(req.Instr(0, "Sec-WebSocket-Protocol:") < 0)
    assertTrue(req.Instr(0, "?token=") < 0)
    req2 = proto.BuildHandshakeRequest("localhost", 8097, "/syncplay", keyB64, { "Authorization": "Bearer x.y.z" })
    assertTrue(req2 <> invalid)
    assertTrue(req2.Instr(0, "Authorization: Bearer x.y.z" + Chr(13) + Chr(10)) >= 0)
    assertTrue(req2.Instr(0, Chr(13) + Chr(10) + Chr(13) + Chr(10)) >= 0)
    print "TestSyncPlayProtocolBuildHandshakeRequestCleanAdmitted passed"
end sub

sub TestSyncPlayProtocolHandshakeAcceptedToleratesBearerEcho()
    ' phlix-server 424c14d0 answers a bearer-offering handshake with exactly
    ' one echoed `Sec-WebSocket-Protocol: bearer` response line. The 101 check
    ' is status-line-only, so the echo (and any other response header) must be
    ' TOLERATED - this pins that contract so no future hardening chokes on it.
    proto = SyncPlayProtocol()
    crlf = Chr(13) + Chr(10)
    echoed = "HTTP/1.1 101 Switching Protocols" + crlf
    echoed = echoed + "Upgrade: websocket" + crlf
    echoed = echoed + "Connection: Upgrade" + crlf
    echoed = echoed + "Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=" + crlf
    echoed = echoed + "Sec-WebSocket-Protocol: bearer" + crlf
    echoed = echoed + crlf
    assertTrue(proto.HandshakeAccepted(echoed))
    ' The echo never carries the token - and an un-offered (legacy) 101 without
    ' the echo must keep passing too (byte-identical old shape).
    plain = "HTTP/1.1 101 Switching Protocols" + crlf + "Upgrade: websocket" + crlf + crlf
    assertTrue(proto.HandshakeAccepted(plain))
    print "TestSyncPlayProtocolHandshakeAcceptedToleratesBearerEcho passed"
end sub

sub TestSyncPlayProtocolHandshakeAccepted101()
    ' Test HandshakeAccepted recognizes 101 response
    proto = SyncPlayProtocol()
    assertTrue(proto.HandshakeAccepted("HTTP/1.1 101 Switching Protocols"))
    assertTrue(proto.HandshakeAccepted("HTTP/1.1 101"))
    print "TestSyncPlayProtocolHandshakeAccepted101 passed"
end sub

sub TestSyncPlayProtocolHandshakeAcceptedInvalid()
    ' Test HandshakeAccepted rejects invalid responses
    proto = SyncPlayProtocol()
    assertFalse(proto.HandshakeAccepted(invalid))
    assertFalse(proto.HandshakeAccepted(""))
    assertFalse(proto.HandshakeAccepted("HTTP/1.1 200 OK"))
    assertFalse(proto.HandshakeAccepted("HTTP/1.1 404 Not Found"))
    print "TestSyncPlayProtocolHandshakeAcceptedInvalid passed"
end sub

sub TestSyncPlayProtocolHandshakeAcceptedRejectsMidStream101()
    ' [S-roku-34 / phlix-roku-067] the 101 check is status-line ANCHORED. A
    ' non-101 response carrying " 101 " inside a HEADER VALUE — well within the
    ' era's 64-byte scan window — must NOT pass. RED against the unanchored
    ' Instr body; the Sec-WebSocket-Accept backstop never made the shape ok.
    proto = SyncPlayProtocol()
    crlf = Chr(13) + Chr(10)
    forged = "HTTP/1.1 200 OK" + crlf
    forged = forged + "X-Candidate-Status: 101 Switching Protocols" + crlf
    forged = forged + crlf
    assertFalse(proto.HandshakeAccepted(forged))
    ' Bare-LF line terminators carry the same law.
    lfOnly = "HTTP/1.1 200 OK" + Chr(10) + "X-Candidate-Status: 101 noise" + Chr(10)
    assertFalse(proto.HandshakeAccepted(lfOnly))
    ' A status line with no HTTP-version prefix is not a switch response.
    assertFalse(proto.HandshakeAccepted("101 SWITCHING PROTOCOLS"))
    ' The anchored shape still accepts the real thing, header lines and all.
    assertTrue(proto.HandshakeAccepted("HTTP/1.1 101 Switching Protocols" + crlf + "Upgrade: websocket" + crlf))
    print "TestSyncPlayProtocolHandshakeAcceptedRejectsMidStream101 passed"
end sub

sub TestSyncPlayProtocolEncodeDecode()
    ' Test Encode produces JSON with required fields
    proto = SyncPlayProtocol()
    json = proto.Encode("syncplay_test", { foo: "bar" })
    assertTrue(json <> invalid)
    assertTrue(json.Instr(0, "syncplay_test") >= 0)
    ' [S-roku-16] trailer name fixed (was "TestSyncPlayProtocolEncode passed",
    ' which cannot satisfy the harness completion sentinel for this sub).
    print "TestSyncPlayProtocolEncodeDecode passed"
end sub

sub TestSyncPlayProtocolEncodeWithInvalidPayload()
    ' Test Encode handles invalid payload
    proto = SyncPlayProtocol()
    json = proto.Encode("syncplay_test", invalid)
    assertTrue(json <> invalid)
    assertTrue(json.Instr(0, "syncplay_test") >= 0)
    print "TestSyncPlayProtocolEncodeWithInvalidPayload passed"
end sub

sub TestSyncPlayProtocolDecodeInvalidInput()
    ' Test Decode handles invalid input
    proto = SyncPlayProtocol()
    result = proto.Decode(invalid)
    assertEqual(result, invalid)
    result = proto.Decode("")
    assertEqual(result, invalid)
    print "TestSyncPlayProtocolDecodeInvalidInput passed"
end sub

sub TestSyncPlayProtocolDecodeValidJson()
    ' Test Decode parses valid JSON
    proto = SyncPlayProtocol()
    result = proto.Decode("{}")
    assertTrue(result <> invalid)
    print "TestSyncPlayProtocolDecodeValidJson passed"
end sub

sub TestSyncPlayProtocolDecodeLegacyEnvelope()
    ' Test Decode unwraps legacy {data:{...}} envelope
    proto = SyncPlayProtocol()
    result = proto.Decode("{""type"":""syncplay_test"",""data"":{""foo"":""bar""}}")
    assertTrue(result <> invalid)
    assertEqual(result.foo, "bar")
    print "TestSyncPlayProtocolDecodeLegacyEnvelope passed"
end sub

sub TestSyncPlayProtocolDecodeEnvelopeTypeWins()
    ' [S-roku-34 / phlix-roku-065] the legacy {type,data} unwrap is
    ' envelope-AUTHORITATIVE on every shared key, mirroring @phlix/syncplay
    ' decodeMessage's `{ ...data, ...rest }` (framing.ts): a legacy sender that
    ' contradicts its own envelope no longer gets the inner copy silently
    ' promoted over the stamped outer truth. RED against the inner-wins body.
    proto = SyncPlayProtocol()
    result = proto.Decode("{""type"":""syncplay_group_state"",""data"":{""type"":""syncplay_error"",""x"":1}}")
    assertTrue(result <> invalid)
    assertEqual(result.type, "syncplay_group_state")
    ' Non-conflicting inner fields still lift to the top level.
    assertEqual(result.x, 1)
    print "TestSyncPlayProtocolDecodeEnvelopeTypeWins passed"
end sub

sub TestSyncPlayProtocolBackoffLadderIsZeroBased()
    ' [S-roku-34 / phlix-roku-064] the ladder is indexed 0-BASED: callers hold a
    ' 1-based failure count and pass `attempt - 1` (SyncPlayTask, HubCommandTask),
    ' so rung index 0 is the FIRST retry at 1000ms and the table's tail is the
    ' 16000ms ceiling forever after. Behavior pin for the corrected docblock —
    ' honest note: this leg passes pre-fix too (the bug was the comment, not the
    ' math); it exists so the comment can never drift from the table again.
    assertEqual(SyncPlayBackoffMs(0), 1000)
    assertEqual(SyncPlayBackoffMs(1), 2000)
    assertEqual(SyncPlayBackoffMs(4), 16000)
    assertEqual(SyncPlayBackoffMs(7), 16000)
    print "TestSyncPlayProtocolBackoffLadderIsZeroBased passed"
end sub

sub TestSyncPlayProtocolTimeSyncInitialState()
    ' Test TimeSync initial state
    proto = SyncPlayProtocol()
    assertEqual(proto.GetOffset(), 0.0)
    assertEqual(proto.GetLatency(), 0.0)
    assertEqual(proto.GetDriftRate(), 1.0)
    print "TestSyncPlayProtocolTimeSyncInitialState passed"
end sub

sub TestSyncPlayProtocolIsStableInitially()
    ' Test IsStable returns false initially (not enough samples)
    proto = SyncPlayProtocol()
    assertFalse(proto.IsStable())
    print "TestSyncPlayProtocolIsStableInitially passed"
end sub

sub TestSyncPlayProtocolMax1()
    ' Test Max1 helper
    proto = SyncPlayProtocol()
    assertEqual(proto.Max1(0.5), 1.0)
    assertEqual(proto.Max1(1.0), 1.0)
    assertEqual(proto.Max1(5.0), 5.0)
    print "TestSyncPlayProtocolMax1 passed"
end sub

sub TestSyncPlayProtocolReset()
    ' Test Reset clears TimeSync state
    proto = SyncPlayProtocol()
    proto.Reset()
    assertEqual(proto.GetOffset(), 0.0)
    assertEqual(proto.GetLatency(), 0.0)
    assertEqual(proto.GetDriftRate(), 1.0)
    print "TestSyncPlayProtocolReset passed"
end sub

sub TestSyncPlayProtocolAddPongRejectsNegativeRtt()
    ' Test AddPong rejects negative RTT
    proto = SyncPlayProtocol()
    proto.AddPong(1000, 100, 50)  ' t4 - t1 = negative
    ' Should not crash, state unchanged
    assertEqual(proto.GetOffset(), 0.0)
    print "TestSyncPlayProtocolAddPongRejectsNegativeRtt passed"
end sub

sub TestSyncPlayProtocolAddPongRejectsExcessiveRtt()
    ' Test AddPong rejects RTT > MAX_RTT
    proto = SyncPlayProtocol()
    proto.AddPong(0, 0, 6000)  ' t4 - t1 = 6000 > MN-13's widened 5000
    ' Should not crash, state unchanged
    assertEqual(proto.GetOffset(), 0.0)
    print "TestSyncPlayProtocolAddPongRejectsExcessiveRtt passed"
end sub

sub TestSyncPlayProtocolRemainderBuffer()
    ' Test RemainderBuffer creates a new buffer without leading bytes
    proto = SyncPlayProtocol()
    buf = CreateObject("roByteArray")
    buf.Push(1)
    buf.Push(2)
    buf.Push(3)
    buf.Push(4)
    buf.Push(5)
    remainder = proto.RemainderBuffer(buf, 2)
    assertEqual(remainder.Count(), 3)
    print "TestSyncPlayProtocolRemainderBuffer passed"
end sub

sub TestSyncPlayProtocolRemainderBufferWithInvalid()
    ' Test RemainderBuffer handles invalid input
    proto = SyncPlayProtocol()
    remainder = proto.RemainderBuffer(invalid, 0)
    assertTrue(remainder <> invalid)
    assertEqual(remainder.Count(), 0)
    print "TestSyncPlayProtocolRemainderBufferWithInvalid passed"
end sub

' ===========================================
' ParseFrames framing family [S-roku-16]
' ===========================================
' Every vector and expectation below was MEASURED on brs 0.45 against the
' shipped product before it was written into this file (scratch probe under
' /tmp/opencode, harness PRELUDE + real SyncPlayProtocol.brs). All legs drive
' zero-payload frames so the product-internal roByteArray (payBA at
' SyncPlayProtocol.brs:329) is never method-touched; payload-bearing and
' continuation-assembly legs are device-only (see the file header).

sub TestSyncPlayProtocolParseFramesEmptyClose()
    ' FIN=1 CLOSE with empty payload: one delivered frame, 2 bytes consumed.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([136, 0])
    assertEqual(r.frames.Count(), 1)
    assertEqual(r.consumed, 2)
    assertFalse(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 8)
    assertEqual(r.frames[0].payload, "")
    print "TestSyncPlayProtocolParseFramesEmptyClose passed"
end sub

sub TestSyncPlayProtocolParseFramesEmptyAndInvalidBuffers()
    ' Nothing to parse: empty buffer and an invalid buffer both answer
    ' zero frames / zero consumed / no rejection (caller keeps the buffer).
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([])
    assertEqual(r.frames.Count(), 0)
    assertEqual(r.consumed, 0)
    r2 = proto.ParseFrames(invalid)
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    assertFalse(r2.rejectedOversize)
    print "TestSyncPlayProtocolParseFramesEmptyAndInvalidBuffers passed"
end sub

sub TestSyncPlayProtocolParseFramesFragmentedControlRejected()
    ' CROWN LEG (S-roku-05 / phlix-roku-005): CLOSE (opcode 8) with FIN clear
    ' is a connection error - rejected like the oversize class so the caller
    ' re-dials, and the fragment slot must NEVER open for a control opcode.
    ' The pre-cure poison parked opcode 8 in m.fragOpcode and starved ingest.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([8, 0])
    assertEqual(r.frames.Count(), 0)
    assertEqual(r.consumed, 2)
    assertTrue(r.rejectedOversize)
    assertTrue(proto.fragOpcode = invalid)
    print "TestSyncPlayProtocolParseFramesFragmentedControlRejected passed"
end sub

sub TestSyncPlayProtocolParseFramesFragmentedPingPongRejected()
    ' Same law for PING (9) and PONG (10) with FIN clear.
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([9, 0])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 2)
    assertTrue(r1.rejectedOversize)
    assertTrue(p1.fragOpcode = invalid)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([10, 0])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 2)
    assertTrue(r2.rejectedOversize)
    assertTrue(p2.fragOpcode = invalid)
    print "TestSyncPlayProtocolParseFramesFragmentedPingPongRejected passed"
end sub

sub TestSyncPlayProtocolParseFramesMultipleFrames()
    ' Two back-to-back empty controls: both delivered, both consumed.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([136, 0, 138, 0])
    assertEqual(r.frames.Count(), 2)
    assertEqual(r.consumed, 4)
    assertFalse(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 8)
    assertEqual(r.frames[1].opcode, 10)
    print "TestSyncPlayProtocolParseFramesMultipleFrames passed"
end sub

sub TestSyncPlayProtocolParseFramesMidStreamRejectHalts()
    ' A healthy CLOSE followed by a fragmented PING: the good frame IS
    ' delivered (framing before the error stands), the poisoned one halts
    ' the parse loop - consumed covers the whole buffer by measured shape and
    ' rejectedOversize is true so the caller re-dials.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([136, 0, 8, 0])
    assertEqual(r.frames.Count(), 1)
    assertEqual(r.consumed, 4)
    assertTrue(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 8)
    print "TestSyncPlayProtocolParseFramesMidStreamRejectHalts passed"
end sub

sub TestSyncPlayProtocolParseFrames126NonMinimalRejected()
    ' Extended-16 length carrying a value that fits the 7-bit form (100 < 126)
    ' breaks RFC6455 5.2 minimality: rejected, nothing consumed, nothing
    ' delivered.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([137, 254, 0, 100])
    assertEqual(r.frames.Count(), 0)
    assertEqual(r.consumed, 0)
    assertTrue(r.rejectedOversize)
    print "TestSyncPlayProtocolParseFrames126NonMinimalRejected passed"
end sub

sub TestSyncPlayProtocolParseFrames127RejectedForms()
    ' Extended-64 hostilities, each on a fresh parser: a nonzero high word
    ' (bytes 3-6), the sign bit set in byte 7, and an in-range-encoding size
    ' over MaxFrameBytes - all rejected with nothing consumed or delivered.
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([137, 255, 0, 0, 1, 0, 0, 0, 0, 0])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 0)
    assertTrue(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([137, 255, 0, 0, 0, 0, 130, 0, 0, 0])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    assertTrue(r2.rejectedOversize)
    p3 = SyncPlayProtocol()
    r3 = p3.ParseFrames([137, 255, 0, 0, 0, 0, 1, 0, 0, 0])
    assertEqual(r3.frames.Count(), 0)
    assertEqual(r3.consumed, 0)
    assertTrue(r3.rejectedOversize)
    print "TestSyncPlayProtocolParseFrames127RejectedForms passed"
end sub

sub TestSyncPlayProtocolParseFrames127ZeroLengthAccepted()
    ' The parser's 126-form enforces minimality, but the 127-form ships no
    ' such floor (device parity: a 127-encoded zero-length PING is delivered,
    ' 10 bytes consumed, not rejected). Pinned as-is for wire-shape drift.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([137, 127, 0, 0, 0, 0, 0, 0, 0, 0])
    assertEqual(r.frames.Count(), 1)
    assertEqual(r.consumed, 10)
    assertFalse(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 9)
    print "TestSyncPlayProtocolParseFrames127ZeroLengthAccepted passed"
end sub

sub TestSyncPlayProtocolParseFramesControl126CeilingRejected()
    ' [phlix-roku-035] RFC6455 §5.5: a control frame declaring MORE than 125
    ' payload bytes is rejected at the declared length, before payload
    ' assembly and before the frameEnd wait (a hostile host cannot drip-feed
    ' toward it). Extended-16 CLOSE declaring exactly 126, and extended-16
    ' PING declaring 300, each on a fresh parser: nothing delivered, nothing
    ' consumed, rejectedOversize true (same class as 126NonMinimalRejected).
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([136, 126, 0, 126])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 0)
    assertTrue(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([137, 126, 1, 44])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    assertTrue(r2.rejectedOversize)
    print "TestSyncPlayProtocolParseFramesControl126CeilingRejected passed"
end sub

sub TestSyncPlayProtocolParseFramesControl127CeilingRejected()
    ' [phlix-roku-035] the same ceiling on the other shapes: extended-64
    ' PONG declaring 200, and a MASKED extended-16 CLOSE declaring 126 (mask
    ' bytes present, refused pre-assembly like the unmasked case).
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([138, 127, 0, 0, 0, 0, 0, 0, 0, 200])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 0)
    assertTrue(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([136, 254, 0, 126, 1, 2, 3, 4])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    assertTrue(r2.rejectedOversize)
    print "TestSyncPlayProtocolParseFramesControl127CeilingRejected passed"
end sub

sub TestSyncPlayProtocolParseFramesControlCeilingMidStream()
    ' [phlix-roku-035] a healthy empty CLOSE then an oversized PING: the good
    ' frame stands (delivered, consumed covers its 2 bytes), the poisoned
    ' control halts the loop. The ceiling fires BEFORE assembly, so unlike
    ' the fragmented-control case in TestSyncPlayProtocolParseFramesMidStream-
    ' RejectHalts (whose rejection lands after assembly and skips to the
    ' declared end), the rejected frame's declared bytes are NOT skipped -
    ' the caller drops the whole socket on rejectedOversize anyway.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([136, 0, 137, 126, 0, 200])
    assertEqual(r.frames.Count(), 1)
    assertEqual(r.consumed, 2)
    assertTrue(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 8)
    print "TestSyncPlayProtocolParseFramesControlCeilingMidStream passed"
end sub

sub TestSyncPlayProtocolParseFramesControlAtCeilingWaits()
    ' [phlix-roku-035] boundary: 125 is ON the ceiling, not past it — the
    ' parser must WAIT for such a frame's bytes, never convict it. Extended-64
    ' PING declaring 125 (10-byte header present, payload incomplete) and the
    ' inline 125 form both wait: nothing consumed, nothing rejected. (Full
    ' delivery of a 125-payload control needs the product's roByteArray
    ' assembly - device-only per the payload-bearing exclusion law in this
    ' file's header; the zero-length 127-form delivery stays pinned by
    ' TestSyncPlayProtocolParseFrames127ZeroLengthAccepted, which the ceiling
    ' must not convict - payLen 0 is well under 125.)
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([137, 127, 0, 0, 0, 0, 0, 0, 0, 125])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 0)
    assertFalse(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([137, 125])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    assertFalse(r2.rejectedOversize)
    print "TestSyncPlayProtocolParseFramesControlAtCeilingWaits passed"
end sub

sub TestSyncPlayProtocolParseFramesWaitsForMoreBytes()
    ' Partial headers are waits, not errors: a lone first byte, a truncated
    ' 126 header, a masked 127 header missing its mask bytes - each consumes
    ' nothing and rejects nothing; a whole frame ahead of a partial tail
    ' still delivers its good prefix.
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([137])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 0)
    assertFalse(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([137, 254, 5])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    p3 = SyncPlayProtocol()
    r3 = p3.ParseFrames([137, 130])
    assertEqual(r3.frames.Count(), 0)
    assertEqual(r3.consumed, 0)
    p4 = SyncPlayProtocol()
    r4 = p4.ParseFrames([138, 0, 137])
    assertEqual(r4.frames.Count(), 1)
    assertEqual(r4.consumed, 2)
    assertEqual(r4.frames[0].opcode, 10)
    print "TestSyncPlayProtocolParseFramesWaitsForMoreBytes passed"
end sub

sub TestSyncPlayProtocolParseFramesMaskedEmptyControl()
    ' A masked empty CLOSE (server-to-client frames are never masked on the
    ' wire, but the parser must still account the 4 mask bytes): delivered,
    ' 6 consumed, no payload bytes touched (zero-length mask loop).
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([136, 128, 1, 2, 3, 4])
    assertEqual(r.frames.Count(), 1)
    assertEqual(r.consumed, 6)
    assertFalse(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 8)
    print "TestSyncPlayProtocolParseFramesMaskedEmptyControl passed"
end sub

sub TestSyncPlayProtocolParseFramesMasked127Control()
    ' Masked extended-64 empty PING: 14 bytes consumed (2+10+mask), frame
    ' delivered - pins the 127-form arithmetic through the masked path.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([137, 255, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4])
    assertEqual(r.frames.Count(), 1)
    assertEqual(r.consumed, 14)
    assertFalse(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 9)
    print "TestSyncPlayProtocolParseFramesMasked127Control passed"
end sub

sub TestSyncPlayProtocolParseFramesOrphanContinuations()
    ' Continuation frames with no open fragment slot are dropped: FIN=1
    ' (128) and FIN=0 (0) header shapes alike - nothing delivered, header
    ' consumed, no rejection (an orphan is not a protocol error to the
    ' parser; the old poison made it one, the cure ignores it).
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([128, 0])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 2)
    assertFalse(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([0, 0])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 2)
    assertFalse(r2.rejectedOversize)
    assertTrue(p2.fragOpcode = invalid)
    print "TestSyncPlayProtocolParseFramesOrphanContinuations passed"
end sub

sub TestSyncPlayProtocolParseFramesFragmentCustody()
    ' Open a fragment slot with an empty FIN=0 BINARY header (opcode 2 -
    ' legal opener, fragBytes untouched headless since no payload exists),
    ' then prove: fresh unfragmented data arriving mid-fragment is DROPPED
    ' (no double-delivery), and a FIN=1 control passes THROUGH while the
    ' open fragment slot stays intact (RFC6455 5.4 interleaving).
    proto = SyncPlayProtocol()
    r1 = proto.ParseFrames([2, 0])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 2)
    assertEqual(proto.fragOpcode, 2)
    r2 = proto.ParseFrames([130, 0])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 2)
    assertEqual(proto.fragOpcode, 2)
    r3 = proto.ParseFrames([136, 0])
    assertEqual(r3.frames.Count(), 1)
    assertEqual(r3.frames[0].opcode, 8)
    assertEqual(proto.fragOpcode, 2)
    print "TestSyncPlayProtocolParseFramesFragmentCustody passed"
end sub

sub TestSyncPlayProtocolParseFramesReservedOpcodeNoSlotPoison()
    ' [S-roku-038 ROTATED] Reserved non-control opcode 3 with FIN clear used
    ' to be dropped like an orphan; RFC6455 5.2 says a reserved opcode MUST
    ' close the connection, so it now REJECTS through the header-level class
    ' (nothing consumed). The slot law survives in substance: the fragment
    ' slot stays invalid - the frame never reaches the slot-open arm because
    ' the header conviction halts the parse first.
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([3, 0])
    assertEqual(r.frames.Count(), 0)
    assertEqual(r.consumed, 0)
    assertTrue(r.rejectedOversize)
    assertTrue(proto.fragOpcode = invalid)
    print "TestSyncPlayProtocolParseFramesReservedOpcodeNoSlotPoison passed"
end sub

sub TestSyncPlayProtocolParseFramesEmptyBinaryFrame()
    ' FIN=1 empty BINARY (opcode 2): delivered with payload "" - pins the
    ' non-text payload arm of the data-frame path (the OP_TEXT FIN=1 arm
    ' needs ToAsciiString on the device and stays device-only).
    proto = SyncPlayProtocol()
    r = proto.ParseFrames([130, 0])
    assertEqual(r.frames.Count(), 1)
    assertEqual(r.consumed, 2)
    assertFalse(r.rejectedOversize)
    assertEqual(r.frames[0].opcode, 2)
    assertEqual(r.frames[0].payload, "")
    print "TestSyncPlayProtocolParseFramesEmptyBinaryFrame passed"
end sub

sub TestSyncPlayProtocolParseFrames127NegativeBeltPinsLegalShapes()
    ' [S-roku-038, review roku-044] the 127-form now carries the payLen<0
    ' disjunct its 126 twin ships. The high-word and sign-bit guards bound
    ' the sum to [0, 2^31-1], so NO byte vector can drive payLen negative -
    ' the disjunct is a belt, not a new conviction. These legs pin that the
    ' belt does not over-convict the honest 127 shapes: zero-length delivery
    ' unmasked and masked, exactly-MaxFrameBytes declaring a WAIT (byte 8 =
    ' 16 -> 16*65536 = 1048576 = the ceiling, at the ceiling is legal), and
    ' the two hostile shapes (one over, sign bit set) still rejected.
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([137, 127, 0, 0, 0, 0, 0, 0, 0, 0])
    assertEqual(r1.frames.Count(), 1)
    assertEqual(r1.consumed, 10)
    assertFalse(r1.rejectedOversize)
    assertEqual(r1.frames[0].opcode, 9)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([137, 255, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4])
    assertEqual(r2.frames.Count(), 1)
    assertEqual(r2.consumed, 14)
    assertFalse(r2.rejectedOversize)
    p3 = SyncPlayProtocol()
    r3 = p3.ParseFrames([130, 127, 0, 0, 0, 0, 0, 16, 0, 0])
    assertEqual(r3.frames.Count(), 0)
    assertEqual(r3.consumed, 0)
    assertFalse(r3.rejectedOversize)
    p4 = SyncPlayProtocol()
    r4 = p4.ParseFrames([130, 127, 0, 0, 0, 0, 0, 17, 0, 0])
    assertEqual(r4.frames.Count(), 0)
    assertEqual(r4.consumed, 0)
    assertTrue(r4.rejectedOversize)
    p5 = SyncPlayProtocol()
    ' The W-min93 overflow shape (byte 6 = 130, sign bit set): the guard
    ' chain rejects it BEFORE the sum, which is what keeps payLen >= 0.
    r5 = p5.ParseFrames([130, 127, 0, 0, 0, 0, 130, 0, 0, 0])
    assertEqual(r5.frames.Count(), 0)
    assertEqual(r5.consumed, 0)
    assertTrue(r5.rejectedOversize)
    print "TestSyncPlayProtocolParseFrames127NegativeBeltPinsLegalShapes passed"
end sub

sub TestSyncPlayProtocolParseFramesRsvBitsRejected()
    ' [S-roku-038, review roku-044] RFC6455 5.2: this client negotiates no
    ' extension in the handshake, so every RSV bit (byte0 mask 112) MUST be
    ' clear - a set bit is a protocol error and joins the rejectedOversize
    ' class both consumers already honour (produce nothing, drop the
    ' socket). Each RSV bit alone and all three at once, on zero-payload
    ' frames; plus the fail-fast shape - the conviction fires at the HEADER
    ' before the frameEnd wait, so withholding the declared bytes cannot
    ' dodge it (the same vector with RSV clear is an honest wait, pinned
    ' by TestSyncPlayProtocolParseFramesWaitsForMoreBytes).
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([200, 0])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 0)
    assertTrue(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([169, 0])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    assertTrue(r2.rejectedOversize)
    p3 = SyncPlayProtocol()
    r3 = p3.ParseFrames([146, 0])
    assertEqual(r3.frames.Count(), 0)
    assertEqual(r3.consumed, 0)
    assertTrue(r3.rejectedOversize)
    p4 = SyncPlayProtocol()
    r4 = p4.ParseFrames([248, 0])
    assertEqual(r4.frames.Count(), 0)
    assertEqual(r4.consumed, 0)
    assertTrue(r4.rejectedOversize)
    p5 = SyncPlayProtocol()
    ' RSV1 TEXT declaring 300 payload bytes, none arrived: rejected, not
    ' waited. (byte1 126 = extended-16, unmasked.)
    r5 = p5.ParseFrames([193, 126, 1, 44])
    assertEqual(r5.frames.Count(), 0)
    assertEqual(r5.consumed, 0)
    assertTrue(r5.rejectedOversize)
    print "TestSyncPlayProtocolParseFramesRsvBitsRejected passed"
end sub

sub TestSyncPlayProtocolParseFramesReservedOpcodesRejected()
    ' [S-roku-038, review roku-060] RFC6455 5.2: a non-control frame with a
    ' reserved opcode (3-7) MUST close the connection. Before this step a
    ' FIN=1 reserved opcode was DELIVERED to consumers and a FIN=0 one was
    ' silently dropped; both now reject through the header-level class.
    ' Opcodes 3, 4 and the 7 boundary, the FIN=0 shape (slot stays invalid),
    ' and a mid-stream conviction that leaves the healthy prefix standing
    ' (same shape as ControlCeilingMidStream).
    p1 = SyncPlayProtocol()
    r1 = p1.ParseFrames([131, 0])
    assertEqual(r1.frames.Count(), 0)
    assertEqual(r1.consumed, 0)
    assertTrue(r1.rejectedOversize)
    p2 = SyncPlayProtocol()
    r2 = p2.ParseFrames([132, 0])
    assertEqual(r2.frames.Count(), 0)
    assertEqual(r2.consumed, 0)
    assertTrue(r2.rejectedOversize)
    p3 = SyncPlayProtocol()
    r3 = p3.ParseFrames([135, 0])
    assertEqual(r3.frames.Count(), 0)
    assertEqual(r3.consumed, 0)
    assertTrue(r3.rejectedOversize)
    p4 = SyncPlayProtocol()
    r4 = p4.ParseFrames([7, 0])
    assertEqual(r4.frames.Count(), 0)
    assertEqual(r4.consumed, 0)
    assertTrue(r4.rejectedOversize)
    assertTrue(p4.fragOpcode = invalid)
    p5 = SyncPlayProtocol()
    r5 = p5.ParseFrames([136, 0, 131, 0])
    assertEqual(r5.frames.Count(), 1)
    assertEqual(r5.consumed, 2)
    assertTrue(r5.rejectedOversize)
    assertEqual(r5.frames[0].opcode, 8)
    print "TestSyncPlayProtocolParseFramesReservedOpcodesRejected passed"
end sub
