'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/SyncPlayProtocol.brs

' copyright 2026 Joe Huss
'

' @fileoverview SyncPlayProtocol - PURE BrightScript helpers for the Phlix
'   SyncPlay (watch-together) WebSocket protocol. NO I/O, NO UI, NO node access.
' @module SyncPlayProtocol
'
' @description
' This module is intentionally pure so it is reviewable on paper despite being
' un-runnable off-device. It provides three things:
'
'   1. A hand-rolled RFC6455 WebSocket framing codec. The Roku roStreamSocket is
'      a plaintext TCP byte stream with NO TLS and NO WebSocket layer, so we
'      build/parse frames ourselves. CLIENT frames are MASKED (RFC6455 §5.3
'      requires every client->server frame to be masked); SERVER frames arrive
'      unmasked. Opcodes used: text 0x1, close 0x8, ping 0x9, pong 0xA. Length
'      encodings: <126 inline | 126 -> 2-byte big-endian | 127 -> 8-byte BE.
'      Control frames (opcode >= 0x8) carry AT MOST 125 payload bytes
'      (RFC6455 §5.5, `MaxControlFrameBytes`): a longer DECLARED control
'      payload is a protocol error and rejects the stream at parse time
'      [phlix-roku-035].
'
'   2. The canonical FLAT SyncPlay JSON codec (Encode/Decode). Every SyncPlay
'      message is a single flat JSON object: { type:"syncplay_<name>",
'      protocol_version:1, timestamp:<ms>, ...payload }. Decode also defensively
'      unwraps a legacy {type,data} envelope (pre-SP2 server) so an old frame
'      still decodes.
'
'   3. An NTP-style TimeSync sub-object (offset + drift), milliseconds scale,
'      implementing the @phlix/syncplay SPEC §5 algorithm exactly.
'
' All positions/durations on the SyncPlay wire are MILLISECONDS; the Roku Video
' node uses SECONDS, so the SCENE converts at the boundary (this module stays ms).
'
' @example
' ```brightscript
' proto = SyncPlayProtocol()
' key = proto.NewWebSocketKey()
' offer = proto.BearerSubprotocolOffer(jwt)   ' -> "bearer, <jwt>" (two entries)
' headers = { "Sec-WebSocket-Protocol": offer }
' req = proto.BuildHandshakeRequest("192.168.1.5", 8097, "/syncplay", key, headers)
'   (the two-entry bearer subprotocol IS :8097 server law since phlix-server
'    424c14d0 - see docs/dev/WEBSOCKET_AUTH_CARRIERS.md; the legacy ?token=
'    query carrier is still accepted server-side TRANSITIONALLY for older
'    builds but this client no longer emits it)
' frame = proto.BuildTextFrame(proto.Encode("syncplay_time_ping", { client_time: NowMs() }))
' ```

function SyncPlayProtocol() as Object
    obj = {
        ' Protocol constants.
        PROTOCOL_VERSION: 1
        OP_TEXT: 1
        OP_CLOSE: 8
        OP_PING: 9
        OP_PONG: 10

        ' MJ-12: ParseFrames continuation-reassembly state (opcode 0 frames
        ' append here until FIN=1 assembles ONE frame). The task resets both
        ' per dial - a fresh handshake must never inherit a half-frame.
        ' MJ-15: monoClock backs NowMonoMs (roTimespan: NTP-step immune).
        fragOpcode: invalid
        fragBytes: invalid
        monoClock: invalid

        ' [minors W-min95 M-ROKU-24/M-ROKU-39, review roku__exploiter m3 /
        ' roku__secnet m3] the two accumulator ceilings, canonical here so
        ' BOTH WS consumers (SyncPlayTask, HubCommandTask) and this module's
        ' own ParseFrames quote ONE source of truth:
        '   MaxHandshakeHeaderBytes - the HTTP 101 handshake must terminate
        '     within this many bytes; more pre-terminator data is a drip-fed
        '     garbage stream and the dial is refused.
        '   MaxFrameBytes - the estate frame maximum. A declared payload
        '     beyond it is rejected (W-min93, review roku__crossfe m8); an
        '     INCOMPLETE accumulator that grows past frame-max + headroom
        '     can never complete honestly, so the socket is dropped instead
        '     of buffering forever.
        MaxHandshakeHeaderBytes: 65536
        MaxFrameBytes: 1048576

        ' [phlix-roku-035, review roku__fuzz] RFC 6455 §5.5 control-
        ' frame ceiling: a frame whose opcode is a control (>= 0x8) MUST NOT
        ' carry more than 125 payload bytes — an endpoint that receives one
        ' MUST fail the connection. ParseFrames enforces it at the DECLARED
        ' length, before any payload assembly, so the PING->PONG echo path
        ' (SyncPlayTask/HubCommandTask BuildPongFrame) can never be made to
        ' copy an oversized control payload.
        MaxControlFrameBytes: 125

        ' Bearer credential carrier law: the marker subprotocol offered FIRST in
        ' the two-entry Sec-WebSocket-Protocol handshake (["bearer", <jwt>]).
        ' Mirrors SyncPlayAuthMiddleware::BEARER_SUBPROTOCOL on the server.
        BEARER_SUBPROTOCOL: "bearer"

        ' RFC6455 §1.3 magic GUID: concatenated to the offered Sec-WebSocket-Key
        ' before the SHA-1 whose Base64 the server must echo in
        ' Sec-WebSocket-Accept (VerifyHandshakeAccept, M-ROKU-14). Fixed by the
        ' RFC — never a value either peer chooses.
        WS_ACCEPT_GUID: "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

        ' TimeSync tuning (see GetAdjustedPositionMs / AddPong).
        OFFSET_SAMPLE_COUNT: 5
        ' MN-13: 1000 ms starved the offset estimator on congested Wi-Fi (every
        ' sample over one second was dropped, IsStable never true, the party
        ' ran uncorrected). 5000 ms still rejects pathological junk.
        MAX_RTT: 5000
        DRIFT_MIN: 0.99
        DRIFT_MAX: 1.01
        DRIFT_FACTOR: 0.1

        ' TimeSync rolling state. timestamps stored as NowMonoMs()/1000 (seconds;
        ' MJ-15 - the drift slope is base-free, the step-immunity is the point).
        ' offsets[] keeps recent computed offsets (ms); rtts[] the matching rtts
        ' (ms); samples[] the {offset,timestamp} pairs used for drift. We keep at
        ' most 2*OFFSET_SAMPLE_COUNT entries (small rolling buffer).
        offsets: []
        rtts: []
        samples: []
        currentOffset: 0.0
        currentLatency: 0.0
        driftRate: 1.0

        ' -----------------------------------------------------------------
        ' WebSocket framing
        ' -----------------------------------------------------------------

        ' Build a MASKED client frame for the given opcode + payload bytes.
        ' FIN=1, byte0 = 0x80 OR opcode. The length byte carries the MASK bit
        ' (0x80). 4 random mask bytes follow, then payload XOR mask[i mod 4].
        ' @param opcode Integer - 0x1 text / 0x8 close / 0xA pong / ...
        ' @param payloadBA Object - an roByteArray (may be empty)
        ' @return Object - an roByteArray holding the complete frame
        BuildClientFrame: function(opcode as Integer, payloadBA as Object) as Object
            frame = CreateObject("roByteArray")

            payLen = 0
            if payloadBA <> invalid then payLen = payloadBA.Count()

            ' byte0: FIN + opcode.
            frame.Push(128 + opcode)

            ' Length encoding with the MASK bit (0x80) always set on the length
            ' byte (client frames are always masked).
            if payLen < 126 then
                frame.Push(128 + payLen)
            else if payLen < 65536 then
                frame.Push(128 + 126)
                frame.Push(Int(payLen / 256) and 255)
                frame.Push(payLen and 255)
            else
                ' 64-bit length. High 4 bytes are 0 in practice (payloads are tiny
                ' JSON), low 4 bytes carry the length big-endian.
                frame.Push(128 + 127)
                frame.Push(0)
                frame.Push(0)
                frame.Push(0)
                frame.Push(0)
                frame.Push((Int(payLen / 16777216)) and 255)
                frame.Push((Int(payLen / 65536)) and 255)
                frame.Push((Int(payLen / 256)) and 255)
                frame.Push(payLen and 255)
            end if

            ' 4 random mask bytes.
            mask = [m.RandomByte(), m.RandomByte(), m.RandomByte(), m.RandomByte()]
            frame.Push(mask[0])
            frame.Push(mask[1])
            frame.Push(mask[2])
            frame.Push(mask[3])

            ' Masked payload.
            if payLen > 0 then
                i = 0
                while i < payLen
                    frame.Push(m.XorByte(payloadBA[i], mask[i mod 4]))
                    i = i + 1
                end while
            end if

            return frame
        end function

        ' Build a masked text (opcode 0x1) frame from a UTF-8 string.
        BuildTextFrame: function(text as String) as Object
            ba = CreateObject("roByteArray")
            ba.FromAsciiString(text)
            return m.BuildClientFrame(m.OP_TEXT, ba)
        end function

        ' Build a masked close (opcode 0x8) frame with an empty payload.
        BuildCloseFrame: function() as Object
            empty = CreateObject("roByteArray")
            return m.BuildClientFrame(m.OP_CLOSE, empty)
        end function

        ' Build a masked pong (opcode 0xA) frame echoing the ping payload bytes.
        BuildPongFrame: function(payloadBA as Object) as Object
            return m.BuildClientFrame(m.OP_PONG, payloadBA)
        end function

        ' A pseudo-random byte 0..255 (Rnd(256) returns 1..256).
        ' MJ-17: the stream is re-seeded per dial by SeedWebSocketEntropy.
        RandomByte: function() as Integer
            return Rnd(256) - 1
        end function

        ' Bitwise XOR of two bytes. BrightScript has NO native `xor` operator, so
        ' it is composed from and/or/not: a XOR b = (a OR b) AND NOT (a AND b).
        ' Masked back to a single byte (0..255).
        XorByte: function(a as Integer, b as Integer) as Integer
            return ((a or b) and (not (a and b))) and 255
        end function

        ' Parse as many COMPLETE WebSocket frames as are present in the accumulator
        ' byte buffer. Returns { frames:[{opcode,payload}], consumed:<bytes> } where
        ' `consumed` is the number of leading bytes the caller should drop (the
        ' caller rebuilds the remainder buffer via RemainderBuffer). Text payloads
        ' are decoded to a String; non-text payloads (close/ping/pong) carry the
        ' raw roByteArray under `payloadBytes`.
        ' [phlix-roku-066 / S-roku-34] TEXT DECODE IS BYTE-LOSSY: the String comes
        ' from roByteArray.ToAsciiString(), which maps ONE BYTE to ONE CHARACTER —
        ' a multi-byte UTF-8 sequence (anything outside ASCII: the S-36 chat-text
        ' leg is the first producer of such frames) degrades character-by-character
        ' rather than surviving as text. The byte array itself is carried untouched
        ' under `payloadBytes`, so nothing is lost to a consumer that decodes
        ' properly. A char-preserving swap to ToUTF8String() was REJECTED in this
        ' lane, not overlooked: brs 0.45 has no roByteArray component at all, so
        ' neither the old nor the new conversion is executable headless — the swap
        ' would be an untested change on the frame path that today answers JSON
        ' (ASCII wire) traffic correctly on device. Gate it on a device probe (see
        ' docs/device-verification posture, S-36 follow-up), not on a blind edit. Server frames are unmasked; if the
        ' MASK bit happens to be set we still unmask defensively.
        ' @param buffer Object - the accumulator roByteArray
        ' @return Object - { frames:[...], consumed:Integer }
        ParseFrames: function(buffer as Object) as Object
            frames = []
            consumed = 0
            ' [W-min93 M-ROKU-16 (part), review roku__crossfe m8] a crafted/garbage
            ' 127-extended header used to overflow to a NEGATIVE payLen with plain
            ' Int math (b6 >= 128 * 16777216 walks off the integer range), letting
            ' frameEnd run backwards into buffer[-n] — runtime error. Declared
            ' lengths beyond the RFC's 2^31 bound or a sane SyncPlay maximum are
            ' now a REJECTION: no frame is produced and the caller closes.
            ' [phlix-roku-005] FIN=0 control frames join the rejection class:
            ' a fragmented control opcode is a connection error per RFC6455
            ' 5.5, reported under the SAME rejectedOversize key that BOTH
            ' task consumers (SyncPlayTask, HubCommandTask) already treat as
            ' "desynced/hostile peer - drop into the ladder".
            rejected = false
            total = 0
            if buffer <> invalid then total = buffer.Count()

            cur = 0
            keepGoing = true
            while keepGoing
                ' Need at least 2 bytes for the minimal header.
                if cur + 2 > total then
                    keepGoing = false
                else
                    byte0 = buffer[cur]
                    byte1 = buffer[cur + 1]
                    opcode = byte0 and 15
                    isFIN = (byte0 and 128) = 128
                    masked = (byte1 and 128) = 128
                    len = byte1 and 127

                    headerLen = 2
                    if len = 126 then
                        headerLen = 4
                    else if len = 127 then
                        headerLen = 10
                    end if

                    ' Need the full extended-length header.
                    if cur + headerLen > total then
                        keepGoing = false
                    else
                        ' Resolve the actual payload length.
                        payLen = len
                        if len = 126 then
                            payLen = (buffer[cur + 2] * 256) + buffer[cur + 3]
                            ' [W-min93 M-ROKU-16 (part), review roku__crossfe m8]
                            ' RFC6455 minimality + sane SyncPlay maximum bound.
                            if payLen < 126 or payLen > m.MaxFrameBytes then
                                rejected = true
                            end if
                        else if len = 127 then
                            ' [W-min93 M-ROKU-16 (part)] the OLD plain-Int math
                            ' overflowed to NEGATIVE payLen when b6 >= 128, letting
                            ' frameEnd walk backwards into buffer[-n] (runtime
                            ' error). 64-bit lengths are now consumed only with
                            ' zero high word, clear top bit, and a sane bound.
                            if buffer[cur + 2] <> 0 or buffer[cur + 3] <> 0 or buffer[cur + 4] <> 0 or buffer[cur + 5] <> 0 or (buffer[cur + 6] and 128) <> 0 then
                                rejected = true
                            else
                                payLen = (buffer[cur + 6] * 16777216) + (buffer[cur + 7] * 65536) + (buffer[cur + 8] * 256) + buffer[cur + 9]
                                ' [S-roku-038, review roku-044] symmetric belt:
                                ' the 126-form carries an explicit lower-bound
                                ' disjunct (`payLen < 126` above); this arm now
                                ' mirrors it with `payLen < 0`. The high-word
                                ' and sign-bit guards above make a negative
                                ' sum unreachable from any byte vector, so the
                                ' disjunct is defence-in-depth, not a new
                                ' conviction - and CHECK66 R4 still counts
                                ' exactly two MaxFrameBytes bound sites.
                                if payLen < 0 or payLen > m.MaxFrameBytes then
                                    rejected = true
                                end if
                            end if
                        end if

                        ' [S-roku-038, review roku-044/roku-060] two header-
                        ' level protocol violations join the same rejection
                        ' class (produce nothing; both consumers drop the
                        ' socket via rejectedOversize):
                        '   RSV != 0 - RFC6455 5.2: with no extension
                        '     negotiated every RSV bit MUST be clear, and a
                        '     set bit is a protocol error, not noise to skip.
                        '     byte0 bits 4-6 (mask 112) carry RSV1-3.
                        '   opcode 3-7 - RFC6455 5.2: a non-control frame
                        '     whose opcode is reserved MUST close the
                        '     connection. The old parser silently dropped
                        '     these, so a hostile host could mask violations
                        '     inside otherwise-clean traffic.
                        ' Like the roku-035 control ceiling, the conviction
                        ' fires at the header, BEFORE the frameEnd wait, so
                        ' withholding the declared bytes cannot dodge it.
                        if (byte0 and 112) <> 0 then
                            rejected = true
                        end if
                        if opcode >= 3 and opcode <= 7 then
                            rejected = true
                        end if

                        ' [phlix-roku-035] RFC 6455 §5.5 control ceiling: a
                        ' control frame declaring more than MaxControlFrameBytes
                        ' of payload is a protocol error no matter how much of
                        ' it has actually arrived — reject at the DECLARED
                        ' length, before payload assembly. Fail-fast joins the
                        ' existing rejectedOversize class (produce nothing; both
                        ' consumers drop the socket), and it happens BEFORE the
                        ' frameEnd wait so a hostile host cannot drip-feed the
                        ' declared bytes. The 7-bit inline form encodes lengths
                        ' up to 125 exactly, so only the 126/127 extended forms
                        ' can trip this arm.
                        if opcode >= 8 and payLen > m.MaxControlFrameBytes then
                            rejected = true
                        end if

                        maskLen = 0
                        if masked then maskLen = 4

                        frameEnd = cur + headerLen + maskLen + payLen
                        if rejected then
                            ' Hostile/garbage declared length: produce NOTHING,
                            ' tell the caller via rejectedOversize to close.
                            keepGoing = false
                        else if frameEnd > total then
                            ' Incomplete frame - wait for more bytes.
                            keepGoing = false
                        else
                            dataStart = cur + headerLen + maskLen
                            maskBytes = invalid
                            if masked then
                                maskBytes = [buffer[cur + headerLen], buffer[cur + headerLen + 1], buffer[cur + headerLen + 2], buffer[cur + headerLen + 3]]
                            end if

                            payBA = CreateObject("roByteArray")
                            i = 0
                            while i < payLen
                                b = buffer[dataStart + i]
                                if masked then b = m.XorByte(b, maskBytes[i mod 4])
                                payBA.Push(b)
                                i = i + 1
                            end while

                            ' MJ-12: RFC6455 FIN custody. A FIN=0 DATA frame
                            ' OPENS a fragment; opcode 0 frames APPEND; the
                            ' FIN=1 closer emits ONE assembled frame. Orphans
                            ' (continuation with no open fragment, or a fresh
                            ' data frame mid-fragment) are hostile noise -
                            ' dropped, parsing continues. [phlix-roku-005]
                            ' The fragment slot admits DATA opcodes ONLY, and
                            ' a control frame (opcode >= 8) with FIN=0 is a
                            ' protocol error per RFC6455 5.5: it REJECTS the
                            ' connection (same caller contract as the oversize
                            ' class) instead of parking a control opcode in
                            ' the slot - the old slot-open for any FIN=0 frame
                            ' let one crafted frame poison the parser, and
                            ' every later FIN=1 data frame then died silently
                            ' in the isFIN arm's empty-slot test: the session
                            ' went dead-but-open, ingest starved forever. A
                            ' FIN=1 control frame passes through mid-fragment
                            ' as well (RFC6455 5.4 interleaves control frames
                            ' into fragmented messages; the open fragment
                            ' stays untouched).
                            if opcode >= 8 and not isFIN then
                                ' fragmented control frame: connection error,
                                ' not a frame to drop - reject like the
                                ' oversize class so the caller re-dials.
                                rejected = true
                                keepGoing = false
                            else if opcode = 0 then
                                if m.fragOpcode = invalid then
                                    ' orphan continuation: drop it.
                                else
                                    m.fragBytes.Append(payBA)
                                    if m.fragBytes.Count() > m.MaxFrameBytes then
                                        ' fragment flood: same ceiling as a
                                        ' single frame, same caller contract.
                                        rejected = true
                                        keepGoing = false
                                    else if isFIN then
                                        frame = { opcode: m.fragOpcode, payloadBytes: m.fragBytes }
                                        if m.fragOpcode = m.OP_TEXT then
                                            ' Byte-lossy on non-ASCII UTF-8 — see
                                            ' the ParseFrames header law (066);
                                            ' bytes survive under payloadBytes.
                                            frame.payload = m.fragBytes.ToAsciiString()
                                        else
                                            frame.payload = ""
                                        end if
                                        frames.Push(frame)
                                        m.fragOpcode = invalid
                                        m.fragBytes = invalid
                                    end if
                                end if
                            else if opcode >= 8 then
                                ' FIN=1 control (close/ping/pong, and the
                                ' reserved 11-15 the consumer ignores): pass
                                ' through whether or not a fragment is open;
                                ' control frames never touch fragment state.
                                frame = { opcode: opcode, payloadBytes: payBA }
                                frame.payload = ""
                                frames.Push(frame)
                            else if isFIN then
                                if m.fragOpcode = invalid then
                                    frame = { opcode: opcode, payloadBytes: payBA }
                                    if opcode = m.OP_TEXT then
                                        ' Byte-lossy on non-ASCII UTF-8 — see
                                        ' the ParseFrames header law (066);
                                        ' bytes survive under payloadBytes.
                                        frame.payload = payBA.ToAsciiString()
                                    else
                                        frame.payload = ""
                                    end if
                                    frames.Push(frame)
                                end if
                                ' (fresh data frame mid-fragment: dropped above)
                            else
                                if m.fragOpcode = invalid then
                                    ' the slot opens for DATA opcodes only
                                    ' (text 1 / binary 2); reserved 3-7 with
                                    ' FIN=0 cannot park here to poison the
                                    ' parser - dropped as hostile noise.
                                    if opcode = m.OP_TEXT or opcode = 2 then
                                        m.fragOpcode = opcode
                                        m.fragBytes = payBA
                                    end if
                                end if
                            end if

                            cur = frameEnd
                            consumed = cur
                        end if
                    end if
                end if
            end while

            return { frames: frames, consumed: consumed, rejectedOversize: rejected }
        end function

        ' Return a NEW roByteArray containing buffer[consumed..end]. roByteArray has
        ' no slice, so copy byte-by-byte. Used by the caller to retain the
        ' unparsed remainder after ParseFrames.
        ' @param buffer Object - the accumulator roByteArray
        ' @param consumed Integer - leading bytes to drop
        ' @return Object - the remainder roByteArray
        RemainderBuffer: function(buffer as Object, consumed as Integer) as Object
            out = CreateObject("roByteArray")
            if buffer = invalid then return out
            total = buffer.Count()
            i = consumed
            while i < total
                out.Push(buffer[i])
                i = i + 1
            end while
            return out
        end function

        ' -----------------------------------------------------------------
        ' Handshake
        ' -----------------------------------------------------------------

        ' Seed the Rnd stream from entropy the wire cannot see, immediately
        ' before every fresh key draw (MJ-17). The factory's Rnd(0) re-seeds
        ' from a SECONDS-granularity system clock — an LCG family predictable
        ' inside a coarse boot-time window is exactly what let a blind LAN
        ' injector guess our Sec-WebSocket-Key and forge the matching accept,
        ' hollowing out the R-ROKU-05 defense-in-depth. The brighterscript
        ' callable corpus declares Rnd(x <= 0) as the seeding verb: 'Generates
        ' a pseudo-random number using the current pseudo-random "seed number"
        ' (generated internally and not accessible to user)' — so we seed via
        ' Rnd(-n) with n folded from a SHA-1 over the per-install channel
        ' client id, the device model, and the millisecond wall clock.
        ' RT-038 truth pass on what that buys: this is predictable-by-design
        ' hygiene, NOT secrecy. The platform exposes no CSPRNG and Rnd stays
        ' a documented LCG, so everything rides on the fold's inputs — the
        ' model string is public, the millisecond term is only hidden inside
        ' an observer's dial-time window, and an attacker who could also
        ' learn the install's channel client id could reproduce the stream.
        ' That adversary model is acceptable because nothing drawn from this
        ' stream is a credential: frame masks and the Sec-WebSocket-Key are
        ' liveness proofs (the accept hash shows the peer saw our key, not
        ' that the key was high-entropy), the bearer JWT rides the same
        ' socket under TLS-or-refused custody, and this client negotiates no
        ' compression and talks to no cache — the BREACH class does not
        ' exist here. What the re-roll DOES defeat is the convicted MJ-17
        ' failure: the factory's seconds-granularity Rnd(0) seed, enumerable
        ' from a boot-time window by an off-device observer. roEVPDigest
        ' absence degrades to the time-only seed: still per-dial, never
        ' constant. If firmware ever exposes a documented random source,
        ' move to it.
        SeedWebSocketEntropy: function() as Void
            dev = CreateObject("roDeviceInfo")
            clientId = ""
            model = ""
            if dev <> invalid then
                clientId = dev.GetChannelClientId()
                model = dev.GetModel()
            end if
            seedVal = CInt(NowMs() and 2147483647)
            digest = ""
            evp = CreateObject("roEVPDigest")
            if evp <> invalid then
                if evp.Setup("sha1") = 0 then
                    src = CreateObject("roByteArray")
                    src.fromAsciiString(clientId + "|" + model + "|" + seedVal)
                    hexStr = evp.Process(src)
                    if hexStr <> invalid then
                        digest = hexStr.Trim()
                    end if
                end if
            end if
            if digest.Len() = 40 then
                hexba = CreateObject("roByteArray")
                hexba.fromHexString(digest)
                if hexba.Count() = 20 then
                    ' Low 4 digest bytes, top bit cleared, as a safe positive
                    ' Integer (pure-Int arithmetic, no 32-bit overflow).
                    seedVal = ((hexba[16] and 127) * 16777216) + (hexba[17] * 65536) + (hexba[18] * 256) + hexba[19]
                end if
            end if
            if seedVal = 0 then seedVal = 1
            Rnd(-seedVal)
        end function

        ' A fresh Sec-WebSocket-Key: 16 random bytes -> base64.
        NewWebSocketKey: function() as String
            m.SeedWebSocketEntropy()
            ba = CreateObject("roByteArray")
            i = 0
            while i < 16
                ba.Push(m.RandomByte())
                i = i + 1
            end while
            return ba.ToBase64String()
        end function

        ' The Sec-WebSocket-Protocol OFFER value carrying the bearer JWT: the
        ' TWO-ENTRY form "bearer, <jwt>" (marker entry first, credential entry
        ' second — NEVER the dotted single-entry 'bearer.<jwt>' shape). This is
        ' :8097 server law since phlix-server 424c14d0 (estate policy
        ' WEBSOCKET_URL_QUERY_REFUSED: the token must not ride the URL query;
        ' the server still accepts the legacy ?token= carrier TRANSITIONALLY
        ' for older builds, and rejects a handshake whose two carriers disagree).
        ' A JWT is base64url + dots — all RFC 7230 token chars — so it needs no
        ' encoding here. Returns "" for an empty token: the caller then sends NO
        ' offer header at all (an empty protocol-id entry is an illegal offer;
        ' the unauthenticated dial fails server-side exactly as an empty
        ' ?token= did before).
        ' @param token String - the bearer JWT ("" when absent)
        ' @return String - "bearer, <jwt>" or ""
        BearerSubprotocolOffer: function(token as String) as String
            if Len(token) = 0 then return ""
            return m.BEARER_SUBPROTOCOL + ", " + token
        end function

        ' [phlix-roku-036, review roku__fuzz] lone CR or lone LF in
        ' any field spliced into the upgrade request closes the request line
        ' or a header early — header injection and, once a body follows,
        ' request smuggling. The hub relay's path embeds the server-assigned
        ' serverId, and a SyncPlay dial echoes server/hub-supplied strings,
        ' so these fields ARE attacker-influenceable even though every dial
        ' site also pre-screens its inputs (IsSafeContentId on serverId).
        ' This is the codec's own choke: presence test only (a real CRLF is
        ' never reflowed — the dial refuses outright, typed invalid).
        HasHttpCrlf: function(value as Dynamic) as Boolean
            t = type(value)
            if t <> "roString" and t <> "String" then return false
            return value.Instr(0, Chr(13)) >= 0 or value.Instr(0, Chr(10)) >= 0
        end function

        ' Build the GET upgrade request string (CRLF-joined, trailing blank line).
        ' The path already carries the relay path (`/syncplay/{server_id}`, built
        ' by the caller). We send a valid random key; the caller validates the
        ' response with HandshakeAccepted (101 status line) AND
        ' VerifyHandshakeAccept (RFC6455 accept hash) before treating the
        ' socket as a session.
        ' `extraHeaders` is an OPTIONAL assocarray of { name: value } added
        ' verbatim before the terminating blank line — the sanctioned carriers
        ' live here: the hub relay puts `Authorization: Bearer <token>` on it
        ' (S298), and the :8097 SyncPlay dial puts the two-entry bearer
        ' subprotocol offer `Sec-WebSocket-Protocol: bearer, <jwt>` on it
        ' (BearerSubprotocolOffer; server law since phlix-server 424c14d0).
        ' @param host String - the server host
        ' @param port Integer - the plaintext WS port (8097 / 8804)
        ' @param path String - the request path
        ' @param keyB64 String - NewWebSocketKey()
        ' @param extraHeaders Object - optional { "Authorization": "Bearer x" }
        ' @return Object - String raw request bytes to Send, or invalid as a
        '   typed refusal [phlix-roku-036] when any spliced field (host, path,
        '   keyB64, or an extraHeaders name/value) carries CR/LF — callers MUST
        '   treat invalid as "refuse this dial" and send nothing.
        BuildHandshakeRequest: function(host as String, port as Integer, path as String, keyB64 as String, extraHeaders = invalid as Object) as Object
            ' [phlix-roku-036] choke BEFORE any splice: every field below is
            ' written into the request VERBATIM, so a CR/LF anywhere in any of
            ' them is refused outright (never reflowed, never sent).
            if m.HasHttpCrlf(host) or m.HasHttpCrlf(path) or m.HasHttpCrlf(keyB64) then
                return invalid
            end if
            if extraHeaders <> invalid then
                for each h in extraHeaders
                    if m.HasHttpCrlf(h) or m.HasHttpCrlf(extraHeaders[h]) then
                        return invalid
                    end if
                end for
            end if
            crlf = Chr(13) + Chr(10)
            hostHeader = host + ":" + str(port).Trim()
            req = "GET " + path + " HTTP/1.1" + crlf
            req = req + "Host: " + hostHeader + crlf
            req = req + "Upgrade: websocket" + crlf
            req = req + "Connection: Upgrade" + crlf
            req = req + "Sec-WebSocket-Key: " + keyB64 + crlf
            req = req + "Sec-WebSocket-Version: 13" + crlf
            if extraHeaders <> invalid then
                for each h in extraHeaders
                    req = req + h + ": " + extraHeaders[h] + crlf
                end for
            end if
            req = req + crlf
            return req
        end function

        ' True when the HTTP response indicates a successful upgrade (status 101).
        ' This is the STATUS-LINE gate only. The Sec-WebSocket-Accept hash has
        ' its own fail-closed check (VerifyHandshakeAccept below) — callers run
        ' BOTH before consuming the stream as a session (M-ROKU-14 cured the
        ' era that sent a key and accepted the 101 unverified).
        ' [phlix-roku-067 / S-roku-34] ANCHORED LAW: the status line is the
        ' FIRST line, cut at its terminator (CR or LF, whichever comes first);
        ' shape must be HTTP-version token, space, status-code token "101".
        ' The era's scan (Instr over the first 64 bytes for "HTTP/1.1 101",
        ' falling back to an unanchored " 101 ") let any header VALUE carrying
        ' that text inside the window masquerade as an upgrade response — the
        ' hash backstop kept it non-exploitable, but the shape was wrong.
        ' ECHO TOLERANCE: when the client OFFERED the bearer subprotocol the
        ' server answers the 101 with exactly one `Sec-WebSocket-Protocol:
        ' bearer` response header line (marker only, never the token — phlix-
        ' server 424c14d0). This check inspects ONLY the status line, so any
        ' extra response headers — the echo included —
        ' neither affect it nor desync the byte-based header terminator scan in
        ' the caller. Do not harden this into strict header matching without
        ' re-proving the echo path.
        ' @param responseText String - the upgrade response text
        ' @return Boolean - true when the first line is a "… 101 …" status line
        HandshakeAccepted: function(responseText as String) as Boolean
            if responseText = invalid or responseText = "" then return false
            ' Cut the status line: first CR or LF (either terminator shape).
            head = responseText
            cr = Instr(1, head, Chr(13))
            lf = Instr(1, head, Chr(10))
            cutAt = 0
            if cr > 0 then cutAt = cr
            if lf > 0 and (cutAt = 0 or lf < cutAt) then cutAt = lf
            if cutAt > 0 then head = Left(head, cutAt - 1)
            head = UCase(head.Trim())
            ' Version token then status-code token; nothing else passes.
            if Left(head, 5) <> "HTTP/" then return false
            sp = Instr(1, head, " ")
            if sp = 0 then return false
            rest = Mid(head, sp + 1).Trim()
            sp2 = Instr(1, rest, " ")
            code = rest
            if sp2 > 0 then code = Left(rest, sp2 - 1)
            return code = "101"
        end function

        ' Extract the Sec-WebSocket-Accept response header value: first line of
        ' the HEADER BLOCK (bytes before the first blank line — a body may never
        ' impersonate a header), name matched case-insensitively, value Trimmed.
        ' Returns "" when the header is absent.
        ' @param responseText String - the raw upgrade response header block
        ' @return String - the accept value, or "" when absent
        SecWebSocketAcceptValue: function(responseText as String) as String
            if responseText = invalid or responseText = "" then return ""
            nl = Chr(10)
            name = "sec-websocket-accept:"
            for each line in responseText.Split(nl)
                ' .Trim() removes the CR of each CRLF pair (and the padding
                ' around the value) before comparing — Trim() is an roString
                ' method, not a global.
                cut = line.Trim()
                ' The first blank line ENDS the header block. The handshake's
                ' CRLF-CRLF terminator arrives as an empty (or CR-only) entry
                ' here — Trim() makes both shapes testable the same way, and
                ' bare-LF terminations match too — so the scan stops there and
                ' a body line can never impersonate a header. (M-ROKU-14
                ' MAJOR-1: the earlier Instr(nl + nl) truncation was dead
                ' against CRLF bytes and never fired; this stop is what makes
                ' the docblock claim above true.)
                if cut = "" then exit for
                probe = UCase(Left(cut, Len(name)))
                if probe = UCase(name) then return Mid(cut, Len(name) + 1).Trim()
            end for
            return ""
        end function

        ' True when s is exactly 40 hexadecimal characters — the canonical
        ' output shape of ifEVPDigest.Process (hex ASCII of the SHA-1 digest).
        ' Internal helper for ExpectedSecWebSocketAccept's shape gate.
        IsHex40: function(s as String) as Boolean
            if s = invalid or s.Len() <> 40 then return false
            upper = UCase(s)
            for i = 1 to 40
                c = Mid(upper, i, 1)
                if not ((c >= "0" and c <= "9") or (c >= "A" and c <= "F")) then return false
            end for
            return true
        end function

        ' The RFC6455 §1.3 accept value an honest server must answer for the
        ' key we offered: Base64(SHA1(secKey + WS_ACCEPT_GUID)).
        ' The platform digest is roEVPDigest (ifEVPDigest contract, pinned
        ' from the Roku reference): Setup("sha1") returns 0 on success, and
        ' Process(roByteArray) returns the digest as a HEX STRING. Shape gate:
        ' exactly 40 hex chars, decoded via fromHexString and length-checked
        ' before ToBase64String. Any other shape — missing component, Setup
        ' refusal, junk output — yields "" and "" FAILS the caller's check
        ' (fail-closed): a device that cannot compute SHA-1 cannot prove the
        ' server saw our key, so the dial is refused rather than trusted
        ' blindly.
        ' @param secKey String - the offered Sec-WebSocket-Key (base64, 24 chars)
        ' @return String - the expected accept value (base64) or ""
        ExpectedSecWebSocketAccept: function(secKey as String) as String
            if secKey = invalid or secKey = "" then return ""
            evp = CreateObject("roEVPDigest")
            if evp = invalid then return ""
            if evp.Setup("sha1") <> 0 then return ""
            src = CreateObject("roByteArray")
            src.fromAsciiString(secKey + m.WS_ACCEPT_GUID)
            hexStr = evp.Process(src)
            if hexStr = invalid then return ""
            hexStr = hexStr.Trim()
            if not m.IsHex40(hexStr) then return ""
            hexba = CreateObject("roByteArray")
            hexba.fromHexString(hexStr)
            if hexba = invalid or hexba.Count() <> 20 then return ""
            return hexba.ToBase64String()
        end function

        ' Fail-CLOSED RFC6455 handshake proof: the server's Sec-WebSocket-Accept
        ' MUST equal Base64(SHA1(offered key + magic GUID)). An absent header, a
        ' non-computable expectation (no roEVPDigest / Setup refusal / empty key)
        ' or any mismatch returns false and the caller must tear the socket
        ' down. A blind LAN injector that forges a `101` status line cannot
        ' forge this hash without having seen our random key on the wire —
        ' exactly the passive-sniff class review roku__exploiter M3 named.
        ' base64 is case-sensitive: the comparison is verbatim.
        ' @param responseText String - the raw upgrade response header block
        ' @param secKey String - the Sec-WebSocket-Key offered in THIS handshake
        ' @return Boolean - true only when the accept value matches
        VerifyHandshakeAccept: function(responseText as String, secKey as String) as Boolean
            if secKey = invalid then return false
            offered = secKey.Trim()
            if offered = "" then return false
            got = m.SecWebSocketAcceptValue(responseText)
            if got = "" then return false
            expected = m.ExpectedSecWebSocketAccept(offered)
            if expected = "" then return false
            return got = expected
        end function

        ' -----------------------------------------------------------------
        ' SyncPlay flat JSON codec
        ' -----------------------------------------------------------------

        ' Encode a flat SyncPlay message: the payload fields plus type +
        ' protocol_version + timestamp at the TOP LEVEL. Returns the JSON string
        ' (feed to BuildTextFrame). A nil payload is treated as {}.
        ' @param typeStr String - "syncplay_<name>"
        ' @param payload Object - the flat payload assoc (may be invalid)
        ' @return String - the JSON text
        Encode: function(typeStr as String, payload as Object) as String
            msg = {}
            if payload <> invalid and type(payload) = "roAssociativeArray" then
                for each k in payload
                    msg[k] = payload[k]
                end for
            end if
            msg.type = typeStr
            msg.protocol_version = m.PROTOCOL_VERSION
            msg.timestamp = NowMs()
            return FormatJSON(msg)
        end function

        ' Decode a SyncPlay frame to a flat assoc (or invalid on parse failure).
        ' Defensively unwraps a legacy {type,data} envelope (pre-SP2 server): if a
        ' `data` assoc is present its fields are lifted to the top level so
        ' callers always read flat fields — with the ENVELOPE winning every
        ' shared key. [phlix-roku-065 / S-roku-34] the era's copy order let the
        ' inner payload overwrite the stamped outer `type`, so a legacy sender
        ' contradicting its own envelope was masked; the authority here is
        ' @phlix/syncplay decodeMessage (framing.ts), whose unwrap returns
        ' { ...data, ...rest } — the envelope-minus-`data` spread LAST, keys
        ' authoritative. (Its S39 defineProperty copy law answers the JS
        ' Object.prototype.__proto__ setter; roAssociativeArray keys are inert
        ' data, so plain assignment carries the same intent here.)
        ' @param jsonText String - the frame text payload
        ' @return Object - the flat assoc, or invalid
        Decode: function(jsonText as String) as Object
            if jsonText = invalid or jsonText = "" then return invalid
            parsed = ParseJSON(jsonText)
            if parsed = invalid then return invalid
            if type(parsed) <> "roAssociativeArray" then return invalid

            ' Legacy envelope: lift {data:{...}} fields to the top level, then
            ' re-assert every envelope key over them (envelope wins conflicts).
            if parsed.DoesExist("data") and type(parsed.data) = "roAssociativeArray" then
                flat = {}
                for each k in parsed.data
                    flat[k] = parsed.data[k]
                end for
                for each k in parsed
                    if k <> "data" then flat[k] = parsed[k]
                end for
                return flat
            end if

            return parsed
        end function

        ' -----------------------------------------------------------------
        ' SPEC §3 inbound catalog - decoder passthrough for the watch-party
        ' broadcasts ([phlix-roku-040] / S-roku-36, 2026-12-04). Decode above
        ' is already a flat type-agnostic passthrough; these members give the
        ' task dispatch an AUTHORITY for which SPEC server->group broadcasts
        ' must never be silently dropped, and build their scene events PURELY
        ' (no TimeSync, no I/O, no roByteArray) so every leg stays headless-
        ' executable through the component door.
        '
        ' Deliberately NOT inbound (SPEC §6/§7 decision record):
        ' syncplay_member_joined / syncplay_member_left /
        ' syncplay_position_report are NOT wire types - the SPEC §7 names them
        ' client inventions (Tizen/Windows). Joins ride syncplay_info with
        ' member_id/member_name (§6; the info arm already renders them),
        ' roster changes ride the group_state diff, and the periodic position
        ' cadence is syncplay_playback_sync. syncplay_host_transfer is
        ' CLIENT->SERVER only (voluntary §3 hand-off): HostTransferPayload
        ' builds its outbound frame, there is no inbound arm.
        ' -----------------------------------------------------------------

        ' The four server->group SPEC broadcasts a conformant client must
        ' dispatch. @param t String - wire type @return Boolean
        IsSpecInboundType: function(t as String) as Boolean
            return t = "syncplay_chat" or t = "syncplay_typing" or t = "syncplay_playback_queue" or t = "syncplay_playback_sync"
        end function

        ' Build the scene event for a decoded SPEC inbound frame. Field law
        ' per SPEC §3: chat.member_id is SERVER-AUTHENTICATED (a client's own
        ' self-assertion is ignored server-side); typing.is_typing honors the
        ' read law (Boolean true, or the legacy "1" string - consumers MUST
        ' expire stale indicators themselves, the wire has no cleanup floor;
        ' expiry is UI/sibling territory); queue items are OPAQUE (media_info
        ' is host-supplied with no minimum keys) and pass through UNVALIDATED
        ' on purpose - this broadcast is the only live queue-change signal;
        ' a playback_sync ECHO never carries nudge (a present nudge assoc is
        ' the unicast soft-desync correction - suggested_rate is guidance,
        ' never a command, and the Roku rate/ignore fallback stays the
        ' R-SP-W2-04 posture). Chat TEXT custody: the String field rides
        ' ParseFrames' ToAsciiString decode (byte-lossy outside ASCII,
        ' [phlix-roku-066]) - the task attaches the untouched frame bytes as
        ' messageBytes so a device consumer can UTF-8 decode properly; the
        ' ToUTF8String frame-path swap stays gated on the S-34 device probe,
        ' this builder never sees bytes.
        ' @param msg Object - the flat decoded frame
        ' @return Object - the scene event, or invalid (non-catalog type or
        '         malformed queue frame - an arrayless queue carries nothing
        '         a scene could honour, so the drop is honest, not silent)
        SpecSceneEvent: function(msg as Object) as Object
            if msg = invalid or type(msg) <> "roAssociativeArray" then return invalid
            t = m.ProtoText(msg, "type", "")

            if t = "syncplay_chat" then
                return {
                    kind: "chat"
                    member_id: m.ProtoId(msg, "member_id")
                    member_name: m.ProtoText(msg, "member_name", "")
                    message: m.ProtoText(msg, "message", "")
                    timestamp_ms: m.ProtoNum(msg, "timestamp", 0&)
                }
            end if

            if t = "syncplay_typing" then
                return {
                    kind: "typing"
                    member_id: m.ProtoId(msg, "member_id")
                    is_typing: m.ProtoFlag(msg, "is_typing")
                }
            end if

            if t = "syncplay_playback_queue" then
                if not msg.DoesExist("queue") then return invalid
                q = msg.queue
                if type(q) <> "roArray" then return invalid
                return { kind: "queue", queue: q }
            end if

            if t = "syncplay_playback_sync" then
                ev = {
                    kind: "playback_sync"
                    member_id: m.ProtoId(msg, "member_id")
                    current_media_id: m.ProtoId(msg, "current_media_id")
                    position_ms: m.ProtoNum(msg, "position", 0&)
                    is_playing: m.ProtoFlag(msg, "is_playing")
                    ' [S-roku-36 fix1] normalized per LW-050 so the _ms label
                    ' is truthful and the task-side adjusted_ms derives ONLY
                    ' from trustworthy ms (one point covers the echo and the
                    ' S446 nudge unicast; the play/pause/seek ?? time() shape
                    ' stays sibling-era/out of scope, fallback-path exposure).
                    server_time_ms: m.ProtoServerTimeMs(msg, "server_time")
                    nudge: invalid
                }
                if msg.DoesExist("nudge") and type(msg.nudge) = "roAssociativeArray" then
                    n = msg.nudge
                    ' tolerance/cooldown carry the SPEC §3 defaults
                    ' (2000ms / 1000ms) when absent.
                    ev.nudge = {
                        direction: m.ProtoText(n, "direction", "")
                        drift_ms: m.ProtoNum(n, "drift_ms", 0&)
                        tolerance_ms: m.ProtoNum(n, "tolerance_ms", 2000&)
                        cooldown_ms: m.ProtoNum(n, "cooldown_ms", 1000&)
                    }
                    ' suggested_rate passes through RAW and ONLY when present:
                    ' it is guidance (producer band [0.9,1.1]), never a
                    ' command, and a literal read of an absent member would
                    ' throw on device — so the key's absence is preserved.
                    if n.DoesExist("suggested_rate") then
                        ev.nudge.suggested_rate = n.suggested_rate
                    end if
                end if
                return ev
            end if

            return invalid
        end function

        ' Outbound syncplay_host_transfer payload (SPEC §3 voluntary hand-off;
        ' every id stringified defensively so a numeric id never reaches
        ' FormatJSON as a raw Integer the receivers would have to re-read).
        ' @param cmd Object - scene command (group_id/current_host_id/new_host_id)
        ' @return Object - the flat payload assoc
        HostTransferPayload: function(cmd as Object) as Object
            if cmd = invalid or type(cmd) <> "roAssociativeArray" then cmd = {}
            return {
                group_id: m.ProtoId(cmd, "group_id")
                current_host_id: m.ProtoId(cmd, "current_host_id")
                new_host_id: m.ProtoId(cmd, "new_host_id")
            }
        end function

        ' [S-roku-36c] Outbound syncplay_chat payload (SPEC §3 client->server
        ' {group_id, member_id, message}; the scenario spec is the wire
        ' authority). member_id is CUSTODY-CONFORMANT: the server ignores a
        ' self-asserted one (S289) and answers with the session-derived id,
        ' so the caller passes the task-held id and no cmd field can forge
        ' it. Blank law: a message that is empty after trim never reaches
        ' the wire — the server drops it IN SILENCE, so sending it spends a
        ' frame for a guaranteed nothing; the builder returns invalid and
        ' the task arm treats that as a conformant silent drop. Long text
        ' is NOT client-truncated: the server truncates to 2048 bytes on a
        ' UTF-8 boundary (plus a whitespace-after-truncation silent drop),
        ' and the scene composer caps length; re-deriving a byte budget in
        ' BrightScript would only risk disagreeing with the authority.
        ' @param cmd Object - scene command (message)
        ' @param groupId String - the task-learned group id
        ' @param memberId String - the task-held own member id
        ' @return Object|invalid - the flat payload, or invalid when the
        '         message carries nothing sendable (missing/non-string/blank)
        ChatPayload: function(cmd as Object, groupId as String, memberId as String) as Object
            if cmd = invalid or type(cmd) <> "roAssociativeArray" then return invalid
            ' CHECK43 choke law: the message lift goes through the guarded
            ' ProtoText reader (the derived-signature family self-exempts)
            ' rather than a raw `.message` read; non-String and absent both
            ' land on the empty default and fail the blank gate below.
            text = m.ProtoText(cmd, "message", "").Trim()
            if text = "" then return invalid
            return {
                group_id: groupId
                member_id: memberId
                message: text
            }
        end function

        ' [S-roku-36c] Outbound syncplay_typing payload (SPEC §3
        ' client->server {group_id, member_id, is_typing}). WRITE law is the
        ' strict Boolean: the read side tolerates legacy "1" strings because
        ' foreign producers exist, but this client emits the typed value so
        ' no receiver ever has to run the legacy branch on our traffic.
        ' Fan-out EXCLUDES the sender (SPEC §3 typing block): our own echo
        ' never returns, so this is an announcement, not a receipt — peers
        ' expire the indicator locally on their own TTL (no protocol
        ' cleanup floor), which is why the composer self-retracts on idle.
        ' @param cmd Object - scene command (is_typing)
        ' @param groupId String - the task-learned group id
        ' @param memberId String - the task-held own member id
        ' @return Object - the flat payload (false for absent/non-Boolean)
        TypingPayload: function(cmd as Object, groupId as String, memberId as String) as Object
            flag = false
            if cmd <> invalid and type(cmd) = "roAssociativeArray" then
                if cmd.DoesExist("is_typing") then
                    v = cmd.is_typing
                    if type(v) = "Boolean" then flag = v
                end if
            end if
            return {
                group_id: groupId
                member_id: memberId
                is_typing: flag
            }
        end function

        ' --- SPEC-builder readers (self-contained: a source/lib module never
        ' depends on component-scope helpers; these mirror the task file's
        ' ReadStr/ReadLong/StringifyId semantics under distinct names).

        ProtoId: function(msg as Object, key as String) as String
            if not msg.DoesExist(key) then return ""
            v = msg[key]
            if v = invalid then return ""
            tp = type(v)
            if tp = "String" or tp = "roString" then return v
            if tp = "Integer" or tp = "roInt" then return str(v).Trim()
            if tp = "LongInteger" or tp = "roLongInteger" then return str(v).Trim()
            if tp = "Float" or tp = "roFloat" or tp = "Double" or tp = "roDouble" then return str(Int(v)).Trim()
            return ""
        end function

        ProtoText: function(msg as Object, key as String, dflt as String) as String
            if not msg.DoesExist(key) then return dflt
            v = msg[key]
            if type(v) = "String" or type(v) = "roString" then return v
            return dflt
        end function

        ' [phlix-roku-023] S-roku-006: the float arm used to be `Int(v) + 0&`,
        ' the same epoch-ms wrap roku-006 convicts in the task's reader — a
        ' timestamp/position arriving as a JSON float above 2^31 low-32-wraps
        ' on firmware while the carrier still looked clean. This is now a thin
        ' wrapper over the module-level SSOT (NormalizeMsReported, plain-widen
        ' mode: a position/duration is already ms, so no scale guess). Values
        ' are unchanged for every magnitude the old table handled right; the
        ' Float/Double arm is where the cure bites.
        ProtoNum: function(msg as Object, key as String, dflt as LongInteger) as LongInteger
            if not msg.DoesExist(key) then return dflt
            reported = NormalizeMsReported(msg[key], false)
            if reported.degraded then return dflt
            return AsLong64(reported.value)
        end function

        ProtoFlag: function(msg as Object, key as String) as Boolean
            if not msg.DoesExist(key) then return false
            v = msg[key]
            if type(v) = "Boolean" then return v
            ' SPEC §3 typing read law: legacy producers sent "1" as a string.
            if (type(v) = "String" or type(v) = "roString") and v = "1" then return true
            return false
        end function

        ' [S-roku-36 fix1] 2026-12-05 - LW-050 server-stamp normalization,
        ' mirroring @phlix/syncplay src/client.ts saneServerStamp (1893-1916).
        ' SPEC §4: the :8097 server stamps time() UNIX SECONDS on every
        ' server-written server_time (SyncPlayManager handlePlaybackSync
        ' broadcasts it unconditionally; the S446 nudge unicast shares the
        ' field), while position itself is milliseconds. Consuming the raw
        ' value under a _ms label teleports adjusted_ms by ~1.76e12 per
        ' frame. Trust windows (finite-only in practice: ParseJSON carries
        ' no infinities; NaN fails every comparison and falls back):
        ' v >= 1e12 already ms-scale -> keep; 1e9 <= v < 4e9 epoch-seconds
        ' -> *1000; anything else (epoch-zero, negatives, the 9e11
        ' monotonic-garbage band the bound deliberately defeats) -> honest
        ' local NowMs() estimate. @return 64-bit-wide numeric ms:
        ' LongInteger-kind for integral input on firmware; a fractional
        ' pass-through stays IEEE-64 until coerced at 64-bit boundaries.
        ' [S-roku-36 fix2] 2026-12-05 - device width law (r2 MAJOR). The
        ' fix1 landing routed the accepted windows through Int() before the
        ' + 0& conversion. Roku Int() returns Integer = SIGNED 32-BIT: an
        ' epoch-ms magnitude (1.764e12) does not fit, so on firmware the
        ' low-32 wrap delivers -1231558656 and every adjusted_ms rides the
        ' poisoned stamp again - the exact r1 symptom. The harness cannot
        ' convict the WRAP in-test: brs Int() stores Math.trunc WITHOUT the
        ' wrap (gap note in tests/unit/SyncPlayTaskInboundLaws.test.brs
        ' header; the width-law result-KIND pins convict any Int()
        ' re-entry harness-side on the fractional pass-through legs, while
        ' an integral-input Int() hop stays harness-invisible and convict
        ' only on firmware via the wrap-value pins). Device-safe shape: widen in the INTEGER
        ' domain - `v + 0&` and the repo's own NowMs() AsSeconds() * 1000&
        ' LongInteger-literal idiom - window tests run on the value itself
        ' (NaN fails every comparison and falls back). NO Int()/Fix()/CInt()/Round() hop anywhere
        ' near epoch magnitudes: each returns a 32-bit Integer. For an
        ' integral Integer/LongInteger stamp (every real :8097 shape -
        ' time() seconds, epoch ms) firmware returns the LongInteger-kind
        ' full ms magnitude; the harness widens its overflow products and
        ' oversized bare literals to Double instead (IEEE-64 both ways,
        ' never wrap). A fractional float-kind stamp (defensive only: the
        ' library mirror client.ts serverTimeToMs does plain number math,
        ' no floor) stays a full-magnitude Double/Float pass-through on
        ' both sides and is coerced 64-bit-wide at the
        ' GetAdjustedPositionMs LongInteger parameter boundary - never
         ' through an Int32 hop. The @return declaration is Dynamic
        ' because bsc's numeric type chart resolves fractional-member
        ' widening (Double `+ 0&`) to the Double family, which a
        ' LongInteger-declared return statically rejects (measured; the
        ' declaration performs no coercion in either runtime - brs
        ' measured NO boxing of the returned numbers).
        ' [S-roku-006] 2026-12-24 - SSOT delegation (findings roku-006/023/024/
        ' 038). The window table lived HERE and nowhere else, which is exactly
        ' why the family survived: the task's ReadLongReported and this module's
        ' ProtoNum each kept their own `Int(v) + 0&` float arm, and the pong leg
        ' read server_time past this helper entirely. The windows now have ONE
        ' home - module-level NormalizeMsReported (epochWindow := true) - which
        ' every ms reader on the wire calls, from either scope (the task's XML
        ' script closure carries this file). Values are byte-identical to the
        ' inlined table for every input shape (an Integer-kind stamp cannot
        ' reach the >=1e12 arm on firmware, so the seconds band decides it both
        ' ways); an unsane stamp keeps its honest local NowMs() estimate.
        ' @return Dynamic - see the fix2 width law above; the SSOT returns
        '         LongInteger-kind for an integral stamp and leaves a
        '         fractional pass-through IEEE-64, coerced 64-bit-wide only at
        '         the consumer's LongInteger boundary (AsLong64).
        ProtoServerTimeMs: function(msg as Object, key as String) as Dynamic
            if msg.DoesExist(key) then
                reported = NormalizeMsReported(msg[key], true)
                if not reported.degraded then return reported.value
            end if
            return NowMs()
        end function

        ' -----------------------------------------------------------------
        ' TimeSync (NTP-style offset + drift, milliseconds scale)
        ' Implements @phlix/syncplay SPEC §5 exactly.
        ' -----------------------------------------------------------------

        ' Record a pong sample. t1=client_time(ms), t2=server_time(ms, server
        ' RECEIVE time; t3 == t2 since there is no separate server_receive field),
        ' t4=NowMonoMs() at receipt (MJ-15: SAME monotonic base as t1, so an NTP step
        ' can no longer forge or poison an rtt). rtt = t4 - t1. Rejects
        ' rtt<0 or rtt>MAX_RTT. offset = t2 - t1 + rtt/2. Keeps a rolling buffer of
        ' the last 2*OFFSET_SAMPLE_COUNT and recomputes the weighted-mean offset.
        ' @param t1 LongInteger - echoed client_time (ms)
        ' @param t2 LongInteger - server_time (ms)
        ' @param t4 LongInteger - local receive time (ms)
        AddPong: function(t1 as LongInteger, t2 as LongInteger, t4 as LongInteger) as Void
            ' [S-roku-006] finding roku-024: the sampler used to take ANY t2.
            ' A pong whose server_time was missing or zero reached the caller
            ' as the 0& default and stored offset = 0 - t1 + rtt/2 — a
            ' -t1-scale garbage sample that outlives its own pong by the whole
            ' rolling window (2*OFFSET_SAMPLE_COUNT entries) and drags the
            ' weighted mean, the variance gate and every adjusted_ms with it.
            ' A seconds-scaled stamp (1.764e9 under an _ms label) passed the
            ' same way and teleported the group clock by ~1000x. SPEC §4.5:
            ' the pong's server_time is epoch MILLISECONDS on both carriers
            ' (the §4 seconds exception does NOT cover time_pong), so the
            ' sampler demands that scale. The wire boundary has already run
            ' the trust windows (NormalizeMsReported, the SSOT every reader
            ' now calls); anything still below 1e12 here is not a server
            ' clock and never enters the buffer.
            if t2 < 1000000000000# then return

            rtt# = t4 - t1
            if rtt# < 0 then return
            if rtt# > m.MAX_RTT then return

            oneWay# = rtt# / 2.0
            offset# = (t2 - t1) + oneWay#

            ' Append to the rolling buffers (cap at 2*OFFSET_SAMPLE_COUNT).
            m.offsets.Push(offset#)
            m.rtts.Push(rtt#)
            cap = 2 * m.OFFSET_SAMPLE_COUNT
            while m.offsets.Count() > cap
                m.offsets.Delete(0)
                m.rtts.Delete(0)
            end while

            ' Drift sample: { offset, timestamp(seconds) }.
            nowSec# = m.NowMonoMs() / 1000.0
            m.samples.Push({ offset: offset#, timestamp: nowSec# })
            while m.samples.Count() > cap
                m.samples.Delete(0)
            end while

            m.Recompute()
        end function

        ' Recompute currentOffset (weighted mean over the last OFFSET_SAMPLE_COUNT,
        ' weight 1/max(1,rtt)), currentLatency (mean of rtt/2), and the drift EMA.
        Recompute: function() as Void
            n = m.offsets.Count()
            if n = 0 then return

            ' Use the last OFFSET_SAMPLE_COUNT samples.
            startIdx = n - m.OFFSET_SAMPLE_COUNT
            if startIdx < 0 then startIdx = 0

            weightedSum# = 0.0
            weightTotal# = 0.0
            latencySum# = 0.0
            count = 0
            i = startIdx
            while i < n
                rtt# = m.rtts[i]
                w# = 1.0 / m.Max1(rtt#)
                weightedSum# = weightedSum# + (m.offsets[i] * w#)
                weightTotal# = weightTotal# + w#
                latencySum# = latencySum# + (rtt# / 2.0)
                count = count + 1
                i = i + 1
            end while

            if weightTotal# > 0 then m.currentOffset = weightedSum# / weightTotal#
            if count > 0 then m.currentLatency = latencySum# / count

            ' Drift EMA: driftRate = 1.0 + DRIFT_FACTOR*(offsetDelta/timeDelta)/1000
            ' (timeDelta in SECONDS), clamped to [DRIFT_MIN, DRIFT_MAX]. Needs >= 2
            ' drift samples.
            sc = m.samples.Count()
            if sc >= 2 then
                first = m.samples[sc - 2]
                last = m.samples[sc - 1]
                timeDelta# = last.timestamp - first.timestamp
                if timeDelta# > 0 then
                    offsetDelta# = last.offset - first.offset
                    raw# = 1.0 + m.DRIFT_FACTOR * (offsetDelta# / timeDelta#) / 1000.0
                    if raw# < m.DRIFT_MIN then raw# = m.DRIFT_MIN
                    if raw# > m.DRIFT_MAX then raw# = m.DRIFT_MAX
                    m.driftRate = raw#
                end if
            end if
        end function

        ' max(1, x) helper used for the 1/rtt weight.
        Max1: function(x as Double) as Double
            if x < 1.0 then return 1.0
            return x
        end function

        ' The current weighted-mean clock offset (ms): serverClock ~= localClock + offset.
        GetOffset: function() as Double
            return m.currentOffset
        end function

        ' The current mean one-way latency (ms).
        GetLatency: function() as Double
            return m.currentLatency
        end function

        ' Stable when we have >= OFFSET_SAMPLE_COUNT samples AND the variance of the
        ' recent offsets is < 50 (ms^2).
        IsStable: function() as Boolean
            n = m.offsets.Count()
            if n < m.OFFSET_SAMPLE_COUNT then return false

            startIdx = n - m.OFFSET_SAMPLE_COUNT
            if startIdx < 0 then startIdx = 0

            sum# = 0.0
            count = 0
            i = startIdx
            while i < n
                sum# = sum# + m.offsets[i]
                count = count + 1
                i = i + 1
            end while
            if count = 0 then return false
            mean# = sum# / count

            varSum# = 0.0
            i = startIdx
            while i < n
                d# = m.offsets[i] - mean#
                varSum# = varSum# + (d# * d#)
                i = i + 1
            end while
            variance# = varSum# / count

            return (variance# < 50.0)
        end function

        ' The current drift rate (clamped [0.99, 1.01]).
        GetDriftRate: function() as Double
            return m.driftRate
        end function

        ' Drift-correct a host position (ms) to where it should be NOW locally.
        '   synchronizedNow = NowMonoMs() + offset (MJ-15: same base as the
        '   offset's t1/t4 stamps; the anchor cancels, steps cannot)
        '   adjusted = positionMs + (synchronizedNow - serverTimeMs) * driftRate
        ' The scene converts the result ms->seconds before video.seek.
        ' @param positionMs LongInteger - the host playback position (ms)
        ' @param serverTimeMs LongInteger - the server_time on that message (ms)
        ' @return Double - the drift-corrected local position (ms)
        GetAdjustedPositionMs: function(positionMs as LongInteger, serverTimeMs as LongInteger) as Double
            synchronizedNow# = m.NowMonoMs() + m.currentOffset
            elapsed# = (synchronizedNow# - serverTimeMs) * m.driftRate
            return positionMs + elapsed#
        end function

        ' MJ-15: monotonic milliseconds since THIS protocol object was born,
        ' via roTimespan. client_time is an OPAQUE ECHO server-side (phlix-
        ' server TimeSync::processPing casts it verbatim, never arithmetic),
        ' so ping stamps, pong stamps, drift samples and the adjusted-position
        ' "now" all ride this one base; the constant epoch-mono anchor cancels
        ' inside offset = t2 - t1 + rtt/2 and NTP steps can no longer poison
        ' the rolling buffer mid-session. The invalid-clock branch is the
        ' brs-headless gap (unmodeled components return invalid - same class
        ' as the era's roByteArray exclusions): fall back to the wall clock,
        ' which is exactly the pre-MJ-15 behavior.
        NowMonoMs: function() as LongInteger
            if m.monoClock = invalid then
                m.monoClock = CreateObject("roTimespan")
            end if
            if m.monoClock = invalid then
                return NowMs()
            end if
            return m.monoClock.TotalMilliseconds
        end function

        ' Clear all TimeSync state (on disconnect / leave).
        Reset: function() as Void
            m.offsets = []
            m.rtts = []
            m.samples = []
            m.currentOffset = 0.0
            m.currentLatency = 0.0
            m.driftRate = 1.0
        end function
    }

    ' Seed the RNG once so the WS mask keys (and Sec-WebSocket-Key) vary across
    ' runs. Rnd(0) reseeds from the system clock.
    Rnd(0)

    return obj
end function

' Module-level wall-clock milliseconds as a LongInteger. The `&` literal forces
' LongInteger arithmetic so the AsSeconds()*1000 term does not overflow a 32-bit
' Integer (~24.8 days past the epoch in seconds would overflow ms otherwise).
' @return LongInteger - current time in milliseconds since the epoch
function NowMs() as LongInteger
    dt = CreateObject("roDateTime")
    return (dt.AsSeconds() * 1000&) + dt.GetMilliseconds()
end function

' === EPOCH-SAFE MS NORMALIZATION SSOT =========================================
' [phlix-roku-006] S-roku-006 (findings roku-006 High, roku-023, roku-024,
' roku-038). ONE coercion table for every millisecond value the co-watch wire
' carries, reached from both scopes that read one: this module's ProtoNum /
' ProtoServerTimeMs members and the task's ReadLong / ReadLongReported helpers
' (components/SyncPlayTask.xml carries this file in its script closure, so the
' table has exactly one home for the party leg too - the same trick
' ProtocolChannelVersion is for the dial sides).
'
' WHY IT EXISTS. Both readers used to end their Float/Double arm with
' `Int(v) + 0&`. Roku Int() returns a SIGNED 32-BIT Integer, so a JSON float
' carrying an epoch-ms magnitude (1.764e12 - a live server_time shape) does not
' fit: on firmware the low-32 wrap hands back -1231558656, and the carrier
' still said degraded:false. Everything downstream (GetAdjustedPositionMs, the
' TimeSync offset) then rode a corrupt stamp that looked clean - the group
' desynced with no fallback signal. The headless harness cannot convict the
' WRAP (brs Int() stores Math.trunc without it - the gap note in
' tests/unit/SyncPlayTaskInboundLaws.test.brs), so the cure is shape-law: the
' repo's own fix2 rule, widen in the INTEGER domain with the 0& / 1000&
' LongInteger literals and never hop through Int()/Fix()/CInt()/Round() near
' epoch magnitudes.
'
' SCALE LAW (SPEC §4.2 + §4.5, mirrored server-side by phlix-server
' src/Session/SyncPlay/SyncPlayManager.php and src/Session/SyncPlay/TimeSync.php):
' a server-WRITTEN playback server_time is time() SECONDS (SyncPlayManager.php
' echoes the client stamp when the payload carries one and stamps `time()`
' when it does not), while a client echo and the time_pong t2 are epoch
' MILLISECONDS (§4.5 - the seconds exception does NOT cover time_pong). So a
' STAMP consumer must decide the scale by magnitude, and a POSITION consumer
' must not rescale what it is told: epochWindow=true applies the two trust
' windows, epochWindow=false is the plain 64-bit widen.
'
' The windows (epochWindow = true):
'   v >= 1e12         -> already ms; kept, widened 64-bit
'   1e9 <= v < 4e9    -> epoch seconds; scaled by 1000& (64-bit product)
'   anything else     -> REFUSED: degraded:true, value invalid. That covers
'                        zero (the roku-024 poison: offset = t2 - t1 + rtt/2
'                        with t2 = 0 stores -t1-scale garbage), negatives, the
'                        9e11 monotonic-garbage band, NaN (fails every
'                        comparison), a String, invalid and an absent member.
'
' KINDS. The value is LongInteger-kind for every Integer/LongInteger input and
' stays IEEE-64 (Double/Float) for a fractional one - never through an Int32
' hop. A reader that must hand back a LongInteger takes it through AsLong64
' below, which is the same 64-bit-wide coercion firmware performs at a typed
' parameter boundary (measured on brs 0.45: 1764000000000.25# arrives as
' 1764000000&; the truncation difference on NEGATIVE floats the S-roku-35 note
' recorded stays unreachable - position/server_time/client_time are
' non-negative ms on the wire).
'
' @param raw Dynamic - the raw wire member (or a bare stamp value); pass
'        invalid for an absent member
' @param epochWindow Boolean - true for a server_time stamp, false for a
'        position/duration/client_time read
' @return Object - { value: <64-bit-wide ms numeric, or invalid>,
'                    degraded: Boolean }
function NormalizeMsReported(raw as Dynamic, epochWindow as Boolean) as Object
    if raw = invalid then return { value: invalid, degraded: true }
    tp = type(raw)
    isLong = (tp = "LongInteger" or tp = "roLongInteger")
    isInt = (tp = "Integer" or tp = "roInt")
    isFloat = (tp = "Float" or tp = "roFloat" or tp = "Double" or tp = "roDouble")
    if not isInt and not isLong and not isFloat then return { value: invalid, degraded: true }

    if not epochWindow then
        ' Plain widen - no scale guess. A LongInteger is already 64-bit; every
        ' other numeric kind rides the 0& literal.
        if isLong then return { value: raw, degraded: false }
        return { value: raw + 0&, degraded: false }
    end if

    ' Stamp windows. A live Integer-kind stamp is the server time() seconds
    ' echo (epoch seconds fit Int32 until 2038 and firmware Integer cannot hold
    ' >=1e12 - that IS the wrap class); a live LongInteger is the ms echo.
    if raw >= 1000000000000# then
        if isLong then return { value: raw, degraded: false }
        return { value: raw + 0&, degraded: false }
    end if
    if raw >= 1000000000# and raw < 4000000000# then
        return { value: raw * 1000&, degraded: false }
    end if
    return { value: invalid, degraded: true }
end function

' The 64-bit-wide floor a typed reader needs, taken through the parameter
' boundary instead of through Int32: BrightScript coerces a value flowing INTO
' an `as LongInteger` formal 64-bit-wide on both engines (measured on brs
' 0.45), while a function may not RETURN a Double through that declaration
' (brs aborts it - the same enforcement the TimeSyncDoubleReturns exclusion
' cites). So a reader that declares LongInteger narrows here, and no epoch
' magnitude ever passes through a 32-bit floor again.
' @param x LongInteger - the value, coerced on the way in
' @return LongInteger - the same value, 64-bit kind
function AsLong64(x as LongInteger) as LongInteger
    return x
end function

' M-ROKU-11: channel identity for the WS DIAL sides. The two roSocket tasks
' (SyncPlayTask, HubCommandTask) hand-roll their TCP stacks on purpose and
' their component scopes deliberately exclude AppContext.brs (bsc resolves
' function calls per scope: AppContext's bodies reference ApiClient and
' LoadLocaleStrings, which those thin task scopes do not include). This leaf
' is the sanctioned escape from that scoping: it reads the SAME firmware
' primitive GetChannelVersion() reads - roAppInfo.GetVersion(), the stamped
' manifest major.minor.build - so the X-Phlix-Client-Version that rides the
' RFC6455 handshakes can never disagree with the REST header or the About
' screen. CHECK44 R3 pins both dial sites to this function; no task may send a
' literal version. Docs: ifappinfo (vendored in brighterscript's
' roku-types/data.json, CHECK37 surface law).
' @return String - e.g. "1.0.1"; "unknown" only if firmware returns nothing
function ProtocolChannelVersion() as String
    version = CreateObject("roAppInfo").GetVersion()
    if version = invalid or version = "" then return "unknown"
    return version
end function
' === MJ-8 SHARED RECONNECT RUNGS =============================================
' The syncplay party leg (SyncPlayTask) and the hub command consumer
' (HubCommandTask) reconnect with ONE law: the table used to live inside
' HubCommandTask alone, and the asymmetry (hub ladders, party single-shots)
' was the MJ-8 review finding. Rungs mirror the ui's capped ladder.
' [phlix-roku-064 / S-roku-34] the index is 0-BASED (prose said 1-based while
' the body indexes delays[attempt] and BOTH callers already convert: SyncPlayTask
' and HubCommandTask pass SyncPlayBackoffMs(m.attempt - 1)). Rung 0 = first
' retry = 1000ms; attempts past the table ride the 16000ms ceiling. Pinned by
' TestSyncPlayProtocolBackoffLadderIsZeroBased so prose and table cannot drift
' apart again.
' @param attempt Integer - 0-based rung index (pass failure-count minus 1)
' @return Integer - the wait window in milliseconds for that rung
function SyncPlayBackoffMs(attempt as Integer) as Integer
    delays = [1000, 2000, 4000, 8000, 16000]
    if attempt < delays.Count() then return delays[attempt]
    return 16000
end function

' Max reconnect attempts before the ladder is spent.
function SyncPlayMaxAttempts() as Integer
    return 5
end function
