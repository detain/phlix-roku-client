' ============================================================================
' Headless unit suite: the epoch-safe ms normalization SSOT —
' [phlix-roku-006] (High) + [phlix-roku-023] + [phlix-roku-024] +
' [phlix-roku-038], landed by [S-roku-006] 2026-12-24.
'
' THE DEFECT FAMILY. Every millisecond value on the co-watch wire used to be
' coerced by a table each reader kept for itself, and two of those tables
' ended their Float/Double arm with `Int(v) + 0&`. Roku Int() returns a
' SIGNED 32-BIT Integer: an epoch-ms magnitude (1.764e12) does not fit, so on
' firmware the low-32 wrap hands back -1231558656 — and the carrier said
' degraded:false, so the corrupt stamp looked clean all the way into
' GetAdjustedPositionMs and the group desynced with no fallback signal
' (roku-006 in the task's ReadLongReported, roku-023 in the protocol's
' ProtoNum). The pong leg was the third shape of the same family: it read
' server_time with `ReadLong(msg, "server_time", 0&)` — no window at all — so
' a missing/zero stamp reached the sampler and offset = t2 - t1 + rtt/2 stored
' -t1-scale garbage that outlived its own pong by the whole rolling buffer
' (roku-024), and the play/pause/seek arms passed a raw seconds-scaled stamp
' ~1000x small (roku-038).
'
' THE CURE THIS SUITE PINS. ONE module-level table — NormalizeMsReported in
' source/lib/SyncPlayProtocol.brs (Int64 float arm + degraded flag) — reached
' from both scopes: the protocol's ProtoNum (plain-widen) and
' ProtoServerTimeMs (epoch windows), and the task's ReadMsReported, whose two
' public readers are ReadLongReported (positions: plain widen) and
' ReadStampReported (server_time: epoch windows). The pong arm now runs the
' stamp reader and refuses to sample an unsane t2, and the sampler itself
' refuses a sub-epoch t2 at its own door.
'
' HARNESS-vs-FIRMWARE WIDTH (the S-roku-36 fix2 gap note, unchanged by this
' cure and inherited by these legs): brs Int() stores Math.trunc WITHOUT the
' device's signed-32-bit wrap, bare literals above 2^31 parse Double, and
' Integer x LongInteger products that overflow Int32 promote to Double where
' firmware yields LongInteger. So no leg below pins ONE kind on an integral-
' input result — it pins the full magnitude, the absence of the wrap constant
' the fix2 prose names (-1231558656), and that the kind is never Integer/roInt
' (any Int32 hop collapses an epoch magnitude to that kind). What the harness
' DOES convict with teeth is an Int() re-entry on the fractional pass-through
' legs (kind + floor) and every scale/window decision.
'
' Door: components/SyncPlayTask.brs (the symbol index auto-resolves the
' source/lib/SyncPlayProtocol.brs closure, so the module-level SSOT and the
' task helpers are both real product code here — nothing is replicated). The
' BuildSceneEvent legs drive a thin stand-in over a REAL SyncPlayProtocol()
' that shims ONLY the brs-illegal 'as Double' members (GetOffset /
' GetAdjustedPositionMs — the measured TimeSyncDoubleReturns family, zero
' EXCLUDED growth) and records the AddPong custody; it never forwards a SANE
' pong to the real sampler (that path ends in Recompute -> Max1, the same
' brs abort), while the sampler's own sub-epoch REFUSAL is proven directly on
' a real object with inputs that return before Recompute.
' Era law (S-roku-16): every leg prints its own 'Name passed' trailer and
' NEVER resets the global hdr_fails counter.
'
' ## Could not verify: a live watch-party clock on a real Roku (no device
' here), and the sampler's happy path headless (the Max1 Double-return brs
' gap above) — the wrap constant itself is firmware-only arithmetic, pinned by
' shape and magnitude here, by the value on-box.
'
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' ============================================================================

' The signed-32-bit wrap of 1764000000000 — the value firmware delivered for
' an epoch-ms float through the old Int() arm. Every anti-wrap pin below
' demands its absence.
function WrapConstant() as LongInteger
    return -1231558656&
end function

' Display-safe stringify of any numeric kind for a failure note (brs `+` is
' homogeneous: a String <> number concat aborts, so notes route through here).
function NumText(v as Object) as String
    if v = invalid then return "invalid"
    tp = type(v)
    if tp = "String" or tp = "roString" then return v.toStr()
    return str(v).Trim()
end function

' Kind law: a 64-bit-wide numeric carrier. Integer/roInt is the Int32 hop this
' cure exists to remove.
function IsWideNumeric(v as Object) as Boolean
    tp = type(v)
    if tp = "Integer" or tp = "roInt" then return false
    return tp = "LongInteger" or tp = "roLongInteger" or tp = "Double" or tp = "roDouble" or tp = "Float" or tp = "roFloat"
end function

' Real protocol underneath, with the two brs-illegal Double members shimmed and
' the pong custody recorded so legs can prove what reached the sampler.
function makeSsotProto() as Object
    return {
        real: SyncPlayProtocol()
        box: { pongCalls: 0 }
        Decode: function(jsonText as String) as Object
            return m.real.Decode(jsonText)
        end function
        AddPong: function(t1 as LongInteger, t2 as LongInteger, t4 as LongInteger) as Void
            ' Record-only: the caller-side pins prove the t2 the arm hands the
            ' sampler is ms-scale. The real sampler's own gate is exercised
            ' directly (sub-epoch inputs) in TestPongArmRefusesUnsaneStampAtBoth-
            ' Doors — forwarding a SANE sample here would end in Recompute ->
            ' Max1, the measured TimeSyncDoubleReturns brs abort.
            m.box.pongCalls = m.box.pongCalls + 1
            m.box.t1 = t1
            m.box.t2 = t2
        end function
        NowMonoMs: function()
            ' brs gap: the real member reads roTimespan.TotalMilliseconds as a
            ' FIELD (firmware) while brs models it as a METHOD, so forwarding
            ' aborts at SyncPlayProtocol.brs:1353 (measured). The pong arm only
            ' needs a monotonic t4 on the same base as t1; the legs pin t1/t2
            ' custody, never the t4 magnitude, so a fixed stamp is honest here.
            return 500100&
        end function
        GetOffset: function()
            ' brs-gap shim (TimeSyncDoubleReturns): the real member declares
            ' 'as Double' and brs aborts the Float return.
            return 0.0
        end function
        IsStable: function() as Boolean
            return m.real.IsStable()
        end function
        GetAdjustedPositionMs: function(positionMs as LongInteger, serverTimeMs as LongInteger)
            ' brs-gap shim (same family): record the args so legs pin the
            ' drift math rode EXACTLY the normalized stamp.
            m.box.adjPos = positionMs
            m.box.adjSrv = serverTimeMs
            return 4243&
        end function
    }
end function

sub seedSsotGlobals(fakeProto as Object)
    g = GetGlobalAA()
    g.proto = fakeProto
    g.sock = invalid
    g.top = {
        event: invalid
        connectionState: "connected"
        config: { memberName: "self-1" }
        UnObserveField: sub(field as String)
        end sub
    }
    g.stopped = false
    g.missedPings = 3
    g.yourId = "self-1"
    g.lastPingT1 = 500000&
    g.replayCmd = invalid
end sub

sub ssotFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + note
end sub

sub ssotTrailer(name as String)
    if GetGlobalAA().hdr_fails = 0 then print name + " passed"
end sub

' --- The SSOT table itself ---------------------------------------------------

' roku-006/023 at the source: an epoch-ms FLOAT through the stamp window keeps
' its full magnitude, says degraded:false, and never arrives as an Int32 kind.
sub TestSsotEpochFloatStampKeepsFullMagnitude()
    r = NormalizeMsReported(1764000000000.25#, true)
    if r.degraded then ssotFail("epoch float refused as unsane")
    if not IsWideNumeric(r.value) then ssotFail("epoch float narrowed to Int32 kind: " + type(r.value))
    if r.value <> 1764000000000.25# then ssotFail("epoch float magnitude lost: " + NumText(r.value))
    if r.value = WrapConstant() then ssotFail("epoch float delivered the signed-32-bit wrap")
    ssotTrailer("TestSsotEpochFloatStampKeepsFullMagnitude")
end sub

' The same value through the plain-widen mode (a POSITION is already ms): kept,
' no scale guess, no Int32 hop.
sub TestSsotEpochFloatPositionKeepsMagnitude()
    r = NormalizeMsReported(1764000000000.25#, false)
    if r.degraded then ssotFail("position float refused")
    if not IsWideNumeric(r.value) then ssotFail("position float narrowed to Int32 kind")
    if r.value < 1764000000000# then ssotFail("position float magnitude lost: " + NumText(r.value))
    if r.value = WrapConstant() then ssotFail("position float delivered the wrap")
    ssotTrailer("TestSsotEpochFloatPositionKeepsMagnitude")
end sub

' roku-024's poison at the source: zero is NOT a clock. The window refuses it
' with degraded:true (and an invalid value), so no caller can mistake it for a
' stamp and hand the sampler an offset of -t1 + rtt/2.
sub TestSsotZeroStampRefusesWithDegradedFlag()
    r = NormalizeMsReported(0, true)
    if not r.degraded then ssotFail("zero stamp accepted as sane")
    if r.value <> invalid then ssotFail("refused zero carried a value: " + NumText(r.value))
    n = NormalizeMsReported(-5, true)
    if not n.degraded then ssotFail("negative stamp accepted")
    ' The 9e11 monotonic-garbage band sits under the ms floor and above the
    ' seconds ceiling: the bound defeats it deliberately.
    b = NormalizeMsReported(900000000000#, true)
    if not b.degraded then ssotFail("9e11 garbage band accepted")
    ssotTrailer("TestSsotZeroStampRefusesWithDegradedFlag")
end sub

' roku-038's shape: a server-written playback stamp is time() SECONDS, and the
' window scales it exactly — 1000& widens the product 64-bit-safe.
sub TestSsotSecondsStampScalesToExactMs()
    r = NormalizeMsReported(1764000000, true)
    if r.degraded then ssotFail("epoch-seconds stamp refused")
    if r.value <> 1764000000000# then ssotFail("seconds stamp mis-scaled: " + NumText(r.value))
    if not IsWideNumeric(r.value) then ssotFail("seconds product narrowed to Int32 kind")
    if r.value = WrapConstant() then ssotFail("seconds product delivered the wrap")
    ' The ceiling side: 4e9 is out of the seconds band and is refused, not
    ' scaled by a hopeful 1000.
    c = NormalizeMsReported(4000000000, true)
    if not c.degraded then ssotFail("out-of-band seconds stamp accepted")
    ssotTrailer("TestSsotSecondsStampScalesToExactMs")
end sub

' Plain-widen mode makes NO scale guess — a position is not a stamp.
sub TestSsotPlainWidenNeverRescales()
    r = NormalizeMsReported(4000, false)
    if r.degraded then ssotFail("small position refused")
    if r.value <> 4000& then ssotFail("position was rescaled: " + NumText(r.value))
    s = NormalizeMsReported(1764000000, false)
    if s.degraded then ssotFail("seconds-shaped position refused")
    if s.value <> 1764000000& then ssotFail("seconds-shaped position was rescaled: " + NumText(s.value))
    ' Non-numeric forms refuse honestly in both modes.
    t = NormalizeMsReported("1764000000000", false)
    if not t.degraded then ssotFail("string accepted in plain mode")
    u = NormalizeMsReported("1764000000000", true)
    if not u.degraded then ssotFail("string accepted in stamp mode")
    v = NormalizeMsReported(invalid, true)
    if not v.degraded then ssotFail("invalid accepted in stamp mode")
    ssotTrailer("TestSsotPlainWidenNeverRescales")
end sub

' The 64-bit narrowing boundary: a value flowing INTO an as LongInteger formal
' is coerced 64-bit-wide on both engines (measured on brs 0.45), which is what
' lets a reader that declares LongInteger floor a fractional stamp without an
' Int32 hop.
sub TestAsLong64Floors64BitWide()
    a = AsLong64(1764000000000.25#)
    if type(a) <> "LongInteger" and type(a) <> "roLongInteger" then ssotFail("AsLong64 kind: " + type(a))
    if a <> 1764000000000& then ssotFail("AsLong64 magnitude: " + NumText(a))
    b = AsLong64(1764000000000.75#)
    if b <> 1764000000000& then ssotFail("AsLong64 fractional floor: " + NumText(b))
    ssotTrailer("TestAsLong64Floors64BitWide")
end sub

' --- The task's two readers are thin wrappers over that one table -----------

function TaskStampTable() as Object
    return { sec: 1764000000, ms: 1764000000000&, fl: 1764000000000.25#, zero: 0, txt: "x", neg: -7 }
end function

' The STAMP reader runs the windows: seconds scaled, ms kept, an epoch float
' kept at full magnitude (the roku-006 vector), and every unsane form refused
' with the default + degraded:true so the caller can announce it.
sub TestTaskStampReaderRunsTheSsotWindows()
    t = TaskStampTable()
    ' NOTE: never name a local `m` here - in BrightScript m is the function
    ' context map and an assignment to it does not shadow the way a normal
    ' local would (measured: the pins silently read the global AA instead).
    s1 = ReadStampReported(t, "sec", 77&)
    if s1.degraded then ssotFail("stamp seconds refused")
    if s1.value <> 1764000000000& then ssotFail("stamp seconds mis-scaled: " + NumText(s1.value))
    s2 = ReadStampReported(t, "ms", 77&)
    if s2.degraded then ssotFail("stamp ms refused")
    if s2.value <> 1764000000000& then ssotFail("stamp ms value: " + NumText(s2.value))
    s3 = ReadStampReported(t, "fl", 77&)
    if s3.degraded then ssotFail("stamp epoch float refused")
    if s3.value <> 1764000000000& then ssotFail("stamp epoch float magnitude: " + NumText(s3.value))
    if s3.value = WrapConstant() then ssotFail("stamp epoch float delivered the wrap")
    s4 = ReadStampReported(t, "zero", 99&)
    if not s4.degraded then ssotFail("stamp zero accepted")
    if s4.value <> 99& then ssotFail("stamp zero did not take the default: " + NumText(s4.value))
    s5 = ReadStampReported(t, "txt", 88&)
    if not s5.degraded then ssotFail("stamp string accepted")
    s6 = ReadStampReported(t, "no_such_key", 66&)
    if not s6.degraded then ssotFail("absent stamp key accepted")
    if s6.value <> 66& then ssotFail("absent stamp key value")
    ssotTrailer("TestTaskStampReaderRunsTheSsotWindows")
end sub

' The POSITION reader stays honest the other way: no rescale, and the epoch
' float keeps its magnitude instead of wrapping. Parity with ReadLong, which
' delegates here, is the single-path claim.
sub TestTaskPositionReaderStaysPlainAndParity()
    t = TaskStampTable()
    p = ReadLongReported(t, "sec", 77&)
    if p.degraded then ssotFail("position seconds refused")
    if p.value <> 1764000000& then ssotFail("position was teleported: " + NumText(p.value))
    f = ReadLongReported(t, "fl", 77&)
    if f.degraded then ssotFail("position float refused")
    if f.value <> 1764000000000& then ssotFail("position float magnitude: " + NumText(f.value))
    if f.value = WrapConstant() then ssotFail("position float delivered the wrap")
    ' ReadLong is the same table one level up — value parity on every form.
    keys = ["sec", "ms", "fl", "zero", "txt", "neg"]
    for i = 0 to keys.Count() - 1
        plain = ReadLong(t, keys[i], 55&)
        reported = ReadLongReported(t, keys[i], 55&)
        if plain <> reported.value then ssotFail("ReadLong/ReadLongReported parity " + keys[i])
    end for
    ' And a non-numeric form still lands on the default through both doors.
    if ReadLong(t, "txt", 55&) <> 55& then ssotFail("string default arm")
    ssotTrailer("TestTaskPositionReaderStaysPlainAndParity")
end sub

' --- The wire arms that consumed them ---------------------------------------

' roku-024 end-to-end: a time_pong whose server_time is zero (or absent) must
' never reach the offset sampler. Both doors close — the caller skips, and the
' REAL AddPong refuses a sub-epoch t2 — while the event carries the honest
' clock_fallback flag and the pong watchdog still restarts (the route answered).
sub TestPongArmRefusesUnsaneStampAtBothDoors()
    proto = makeSsotProto()
    seedSsotGlobals(proto)
    frame = "{""type"":""syncplay_time_pong"",""client_time"":500000,""server_time"":0,""protocol_version"":1}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        ssotFail("zero-stamp pong dropped")
    else
        if ev.kind <> "timesync" then ssotFail("zero-stamp kind")
        if ev.clock_fallback <> true then ssotFail("zero-stamp not flagged")
    end if
    if proto.box.pongCalls <> 0 then ssotFail("unsane stamp reached the sampler")
    if GetGlobalAA().missedPings <> 0 then ssotFail("pong watchdog did not restart")
    ' The sampler's own door, over the REAL object: a sub-epoch t2 adds no
    ' sample. This is the pin that survives a future caller forgetting its
    ' guard. Both inputs return BEFORE Recompute (the Max1 Double brs gap), so
    ' they are headless-safe; the seconds-scale t2 (1.764e9) is likewise
    ' refused at the door — the sampler demands the ms scale SPEC §4.5 states.
    real = SyncPlayProtocol()
    before = real.offsets.Count()
    real.AddPong(500000&, 0&, 500100&)
    if real.offsets.Count() <> before then ssotFail("sampler accepted t2=0")
    real.AddPong(500000&, 1764000000&, 500100&)
    if real.offsets.Count() <> before then ssotFail("sampler accepted an unscaled seconds t2")
    ssotTrailer("TestPongArmRefusesUnsaneStampAtBothDoors")
end sub

' An ABSENT server_time on a pong is the same class as zero: refused, flagged,
' never sampled as 0.
sub TestPongArmWithoutServerTimeFlagsFallback()
    proto = makeSsotProto()
    seedSsotGlobals(proto)
    frame = "{""type"":""syncplay_time_pong"",""client_time"":500000,""protocol_version"":1}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        ssotFail("absent-stamp pong dropped")
    else
        if ev.clock_fallback <> true then ssotFail("absent stamp not flagged")
    end if
    if proto.box.pongCalls <> 0 then ssotFail("absent stamp reached the sampler")
    ssotTrailer("TestPongArmWithoutServerTimeFlagsFallback")
end sub

' A conformant pong: the ms stamp rides the sampler verbatim, the seconds echo
' is scaled first, and neither is flagged.
sub TestPongArmSamplesSaneStamps()
    proto = makeSsotProto()
    seedSsotGlobals(proto)
    msFrame = "{""type"":""syncplay_time_pong"",""client_time"":500000,""server_time"":1764000000000,""protocol_version"":1}"
    ev = BuildSceneEvent(msFrame, invalid)
    if ev = invalid then
        ssotFail("ms-stamp pong dropped")
    else
        if ev.clock_fallback <> false then ssotFail("ms stamp mis-flagged")
    end if
    if proto.box.pongCalls <> 1 then ssotFail("ms stamp not sampled")
    if proto.box.t2 <> 1764000000000& then ssotFail("ms stamp reached sampler as: " + NumText(proto.box.t2))
    ' A seconds-scale pong stamp is out of SPEC §4.5's shape (the pong is ms
    ' on both carriers), so the window scales it rather than trusting the
    ' label — the sampler then sees ms.
    proto2 = makeSsotProto()
    seedSsotGlobals(proto2)
    secFrame = "{""type"":""syncplay_time_pong"",""client_time"":500000,""server_time"":1764000000,""protocol_version"":1}"
    ev2 = BuildSceneEvent(secFrame, invalid)
    if ev2 = invalid then
        ssotFail("seconds-stamp pong dropped")
    else
        if ev2.clock_fallback <> false then ssotFail("seconds stamp mis-flagged")
    end if
    if proto2.box.pongCalls <> 1 then ssotFail("seconds stamp not sampled")
    if proto2.box.t2 <> 1764000000000& then ssotFail("seconds stamp reached sampler as: " + NumText(proto2.box.t2))
    ssotTrailer("TestPongArmSamplesSaneStamps")
end sub

' roku-038 end-to-end: the play/pause/seek arms used to pass the RAW stamped
' server_time, so a seconds-scale stamp landed ~1000x small and the drift math
' computed against a bogus 'now'. They now run the stamp window, and the
' adjusted-position call provably receives the normalized value.
sub TestPlaybackArmNormalizesSecondsStamp()
    proto = makeSsotProto()
    seedSsotGlobals(proto)
    frame = "{""type"":""syncplay_playback_seek"",""member_id"":""h1"",""position"":1000,""to_position"":25000,""server_time"":1764000000,""protocol_version"":1}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        ssotFail("seconds-stamp playback frame dropped")
    else
        if ev.kind <> "playback" then ssotFail("playback kind")
        if ev.server_time_ms <> 1764000000000& then ssotFail("playback stamp not normalized: " + NumText(ev.server_time_ms))
        if ev.clock_fallback <> false then ssotFail("seconds stamp mis-flagged")
        if ev.to_ms <> 25000& then ssotFail("seek to_ms")
    end if
    ' The drift math rode the NORMALIZED stamp, and the seek's authoritative
    ' base stayed the raw position (a position is never rescaled).
    if proto.box.adjSrv <> 1764000000000& then ssotFail("drift math rode: " + NumText(proto.box.adjSrv))
    if proto.box.adjPos <> 25000& then ssotFail("drift math position base")
    ssotTrailer("TestPlaybackArmNormalizesSecondsStamp")
end sub

' The same arm on the roku-006 vector: a float epoch-ms stamp keeps its full
' magnitude into both the event and the drift math, with no wrap and no flag.
sub TestPlaybackArmFloatStampKeepsMagnitude()
    proto = makeSsotProto()
    seedSsotGlobals(proto)
    frame = "{""type"":""syncplay_playback_play"",""member_id"":""h1"",""position"":4000,""server_time"":1764000000000.25,""protocol_version"":1}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        ssotFail("float-stamp playback frame dropped")
    else
        if ev.clock_fallback <> false then ssotFail("float stamp flagged degraded")
        if ev.server_time_ms = WrapConstant() then ssotFail("float stamp delivered the wrap")
        if ev.server_time_ms <> 1764000000000& then ssotFail("float stamp magnitude: " + NumText(ev.server_time_ms))
    end if
    if proto.box.adjSrv = WrapConstant() then ssotFail("drift math rode the wrap")
    if proto.box.adjSrv <> 1764000000000& then ssotFail("drift math stamp magnitude: " + NumText(proto.box.adjSrv))
    if proto.box.adjPos <> 4000& then ssotFail("drift math position")
    ssotTrailer("TestPlaybackArmFloatStampKeepsMagnitude")
end sub

' The degradation law S-roku-35 shipped still holds through the new reader: an
' unusable stamp falls back to the LOCAL clock and says so at the node
' boundary — the substitution is never passed off as truth.
sub TestPlaybackArmUnsaneStampStillFallsBackHonestly()
    proto = makeSsotProto()
    seedSsotGlobals(proto)
    frame = "{""type"":""syncplay_playback_pause"",""member_id"":""h1"",""position"":300,""server_time"":0,""protocol_version"":1}"
    ev = BuildSceneEvent(frame, invalid)
    if ev = invalid then
        ssotFail("zero-stamp playback frame dropped")
    else
        if ev.clock_fallback <> true then ssotFail("zero stamp not flagged")
        if ev.server_time_ms <= 0& then ssotFail("zero stamp did not take the local clock")
        if ev.server_time_ms = 0& then ssotFail("zero stamp poisoned the event")
    end if
    if proto.box.adjSrv <> ev.server_time_ms then ssotFail("drift math rode a different stamp")
    ' A String stamp is non-numeric: refused, flagged, never coerced into the
    ' drift math.
    proto2 = makeSsotProto()
    seedSsotGlobals(proto2)
    strFrame = "{""type"":""syncplay_playback_play"",""member_id"":""h1"",""position"":300,""server_time"":""1764000000000"",""protocol_version"":1}"
    ev2 = BuildSceneEvent(strFrame, invalid)
    if ev2 = invalid then
        ssotFail("string-stamp frame dropped")
    else
        if ev2.clock_fallback <> true then ssotFail("string stamp not flagged")
        if ev2.server_time_ms = 1764000000000& then ssotFail("string stamp coerced into the event")
    end if
    ssotTrailer("TestPlaybackArmUnsaneStampStillFallsBackHonestly")
end sub

' --- The single-path claim (the seat's grep census, executed) ---------------

' The dial path (SPEC §3 playback_sync through the protocol) and the legacy
' play/pause/seek path (through the task) must AGREE on the same stamp for the
' same wire value — one table, two scopes. And the protocol's position reader
' (ProtoNum, the roku-023 arm) keeps an epoch float at full magnitude.
sub TestBothScopesAgreeOnOneTable()
    proto = SyncPlayProtocol()
    stamp = 1764000000
    taskSide = ReadStampReported({ server_time: stamp }, "server_time", 0&)
    protoSide = proto.ProtoServerTimeMs({ server_time: stamp }, "server_time")
    if taskSide.degraded then ssotFail("task side refused a sane stamp")
    if taskSide.value <> protoSide then ssotFail("the two scopes disagree: " + NumText(taskSide.value) + " vs " + NumText(protoSide))
    ' roku-023: ProtoNum's float arm used to be `Int(v) + 0&`.
    big = proto.ProtoNum({ timestamp: 1764000000000.25# }, "timestamp", 0&)
    if big = WrapConstant() then ssotFail("ProtoNum delivered the wrap")
    if big <> 1764000000000& then ssotFail("ProtoNum magnitude: " + NumText(big))
    ' A small position still reads exactly, and a non-numeric form still takes
    ' the default.
    if proto.ProtoNum({ position: 4200 }, "position", 0&) <> 4200& then ssotFail("ProtoNum small position")
    if proto.ProtoNum({ position: "x" }, "position", 21&) <> 21& then ssotFail("ProtoNum default arm")
    ssotTrailer("TestBothScopesAgreeOnOneTable")
end sub
