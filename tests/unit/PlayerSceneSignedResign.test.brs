' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneSignedResign.test.brs

' ===============================================================
' S-roku-052 [phlix-roku-059] LOW - proactive re-sign of the
' signed direct-play URL during long playback. Pre-step the only
' re-sign path was reactive (Video error -> transcode fallback),
' so a multi-hour item whose minted ?exp= bound passed mid-play
' stalled until that leg recovered. The server TTL fact the seat
' NOTE demanded is confirmed from phlix-server disk (SignedUrl.php
' DEFAULT_TTL = 21600, PHLIX_SIGNED_URL_TTL override, exp rides
' the wire), so the cure reads the bound off the client's OWN
' answer and re-mints inside SignedStreamRefreshMargin of it.
' components/PlayerScene.brs rides the EXTRA_SOURCES door (one
' component per suite, per the W14L1 name-collision law; the
' ProgressBaseline/SessionClassification/FinalizeOrder/Trickplay/
' UpNext/SyncPlay/QualitySwitchGuard/DurationGuard/ChapterBelt/
' TranscodePollExit/UpNextStopCustody/CrownPicker/BoxedMasterUrl
' suites own the other entries - this file never touches them).
'
' Legs: the three pure leaves (SignedUrlExpiry's exp parse, the
' SignedUrlRefreshDue truth table, SignedStreamRefreshMargin's
' quarter-TTL clamp), the cadence matrix (inert without a wire
' bound / inert on the transcode lane / skips the busy latch,
' the last-minute Up Next tail and the 30 s clock floor / fires
' near the bound / retires at the budget), and the response arm
' (fresh extended mint swaps the source through the proven
' quality-switch seam: guard armed, playhead carried, ledger
' re-stamped; a foreign id, a same-or-earlier bound and a
' degraded answer each decline; three declines retire the leg
' silently and the reactive arm keeps ownership).
'
' Observation seams (brs-safe per the measured gap families):
'   - the clock is real (CreateObject("roDateTime").AsSeconds()
'     is the documented epoch-seconds API the CacheNowSeconds
'     leaf proves runs headless), so every seed is RELATIVE to
'     now - no frozen-clock mock exists.
'   - the swap legs hand the response an ABSOLUTE http url: the
'     clean registry answers GetServerUrl() = "" (the
'     BoxedMasterUrl note), and AbsolutizeStreamUrl passes an
'     absolute URL through unchanged, so the MJ-19/MN-24/RT-092
'     admission gates are met exactly as on a device whose
'     origin is set.
'   - the swap seam is what PlayHls's own play leg proves
'     headless-drivable: videoPlayer.content (the built mock
'     ContentNode, streamformat readable), control "play" and
'     isPlaying - none of which a decline writes. The url
'     byte-custody stays device-only (the measured boxed-write
'     drop the BoxedMasterUrl header records).
'   - the door-file walker indexes source/ only and does not
'     chase the door file's outbound refs, so the names the legs
'     reach are seeded into the load set by naming them here
'     (the ShowErrorDialog/GetToastManager idiom).
' ===============================================================

sub seedResign(g as Object)
    ' Mid-direct-playback state: 300! of a 600! item, the mint stamped
    ' 5 h 50 min ago (observed TTL 21600 -> margin 900), the bound 600 s
    ' away - DUE. Every field MaybeRefreshSignedStream and OnResignResponse
    ' evaluate is seeded, including the operands behind `and` chains, which
    ' BrightScript evaluates even when the left side is false.
    g.itemId = "media-uuid-s052"
    g.isPlaying = true
    g.transcodeAttempted = false
    g.signedExpirySeen = 0
    g.signedExpiryAnchor = 0
    g.directStreamFormat = "mp4"
    g.resignInFlight = false
    g.resignFailures = 0
    g.resignLastAttempt = 0
    g.resignLastCheckPos = 0
    g.videoPlayer = { position: 300!, duration: 600!, content: invalid, control: "" }
    g.resignTask = { state: "", control: "", request: invalid }
    g.subtitleTracks = []
    g.switchingQuality = false
    g.resumeSeconds = 0.0
    g.resumeApplied = true
    g.lastReportedPosition = 295!
    g.progressTask = { state: "", control: "", request: invalid }
    g.currentOp = ""
    g.apiSessionReady = false
    g.waitingForApiSession = false
    g.bufferedPosition = 0!
    ' Load-set seeds: the walker indexes source/ only, so name the functions
    ' the legs reach. GetServerUrl answers "" on the clean registry (a
    ' String, never invalid - no typed-formal wall).
    GetServerUrl()
    SidecarSubtitleTrackList([], "")
    SignedUrlExpiry("")
    SignedUrlRefreshDue(0, 0, 0)
    SignedStreamRefreshMargin(0)
end sub

sub seedDueMint(g as Object)
    ' The due state: exp is now+600, anchored at now-21000 (the 6 h mint
    ' 5 h 50 min into playback). Margin from the OBSERVED TTL is 900, so
    ' 600 < 900 is due.
    nowSec = CreateObject("roDateTime").AsSeconds()
    g.signedExpiryAnchor = nowSec - 21000
    g.signedExpirySeen = nowSec + 600
end sub

function resignEvent(resp as Object) as Object
    return {
        getData: function() as Object
            return m.respBox
        end function
        respBox: resp
    }
end function

' ---------------- the pure leaves ----------------

sub TestSignedUrlExpiryParsesWireBound()
    g = GetGlobalAA()
    seedResign(g)
    assertEqual(SignedUrlExpiry("/media/x/stream?exp=1234&sig=abc"), 1234)
    ' The absolute shape the client actually holds after the S-roku-26 join.
    assertEqual(SignedUrlExpiry("http://srv.test/media/x/stream?exp=99&sig=z"), 99)
    ' A sig containing "=" or "&" must not confuse the pair walk: exp is
    ' matched by KEY, and the first exp pair wins (the conservative bound).
    assertEqual(SignedUrlExpiry("http://s/x?sig=a=b&exp=55&exp=99"), 55)
    ' Fragment ends the query.
    assertEqual(SignedUrlExpiry("http://s/x?exp=77#frag"), 77)
    print "TestSignedUrlExpiryParsesWireBound passed"
end sub

sub TestSignedUrlExpiryAnswersZeroForUnvouchableShapes()
    g = GetGlobalAA()
    seedResign(g)
    ' No query, no exp, empty/foreign value, beyond-Float custody, zero.
    assertEqual(SignedUrlExpiry("http://s/x"), 0)
    assertEqual(SignedUrlExpiry("http://s/x?sig=abc"), 0)
    assertEqual(SignedUrlExpiry("http://s/x?exp="), 0)
    assertEqual(SignedUrlExpiry("http://s/x?exp=abc"), 0)
    assertEqual(SignedUrlExpiry("http://s/x?exp=1234567890123"), 0)
    assertEqual(SignedUrlExpiry("http://s/x?exp=0"), 0)
    assertEqual(SignedUrlExpiry("http://s/x?exp=-5"), 0)
    assertEqual(SignedUrlExpiry(invalid), 0)
    assertEqual(SignedUrlExpiry(""), 0)
    print "TestSignedUrlExpiryAnswersZeroForUnvouchableShapes passed"
end sub

sub TestSignedUrlRefreshDueTruthTable()
    g = GetGlobalAA()
    seedResign(g)
    ' No bound on the wire is never due; an untrustworthy clock never fires.
    assertTrue(not SignedUrlRefreshDue(0, 1000, 60))
    assertTrue(not SignedUrlRefreshDue(100, 0, 60))
    ' The boundary is strict: exactly the margin away is NOT yet due, one
    ' second inside IS, and a passed bound (negative remainder) is due too.
    assertTrue(not SignedUrlRefreshDue(1000, 900, 100))
    assertTrue(SignedUrlRefreshDue(1000, 901, 100))
    assertTrue(SignedUrlRefreshDue(1000, 1001, 100))
    print "TestSignedUrlRefreshDueTruthTable passed"
end sub

sub TestSignedStreamRefreshMarginClamps()
    g = GetGlobalAA()
    seedResign(g)
    ' The server default 21600 refreshes 15 min out (quarter-TTL, ceiling).
    assertEqual(SignedStreamRefreshMargin(21600), 900)
    ' A short operator TTL keeps a quarter of its length at the 60 s floor.
    assertEqual(SignedStreamRefreshMargin(800), 200)
    assertEqual(SignedStreamRefreshMargin(200), 60)
    ' A long TTL never re-mints more than every 15 minutes.
    assertEqual(SignedStreamRefreshMargin(100000), 900)
    ' No bound in, no cadence out.
    assertEqual(SignedStreamRefreshMargin(0), 0)
    assertEqual(SignedStreamRefreshMargin(invalid), 0)
    print "TestSignedStreamRefreshMarginClamps passed"
end sub

' ---------------- the cadence matrix ----------------

sub TestCadenceFiresNearTheBound()
    ' THE CURE, core leg: a due mint on the direct lane dispatches the
    ' re-mint through the DEDICATED node with the getItem op (the id shape
    ' is judged at the task choke, the CHECK102 single-judgment law).
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    MaybeRefreshSignedStream(300!, 600!)
    assertTrue(g.resignTask.request <> invalid, "a due mint must dispatch the re-mint")
    assertEqual(g.resignTask.request.op, "getItem")
    assertEqual(g.resignTask.request.itemId, "media-uuid-s052")
    assertEqual(g.resignTask.control, "run")
    assertEqual(g.resignInFlight, true)
    print "TestCadenceFiresNearTheBound passed"
end sub

sub TestCadenceInertWithoutWireBound()
    ' The old law, byte-unchanged: a server answer carrying no readable exp
    ' (signedExpirySeen stays 0) never dispatches and never consults the
    ' clock.
    g = GetGlobalAA()
    seedResign(g)
    MaybeRefreshSignedStream(300!, 600!)
    assertEqual(g.resignTask.request, invalid)
    assertEqual(g.resignTask.control, "")
    assertEqual(g.resignInFlight, false)
    print "TestCadenceInertWithoutWireBound passed"
end sub

sub TestCadenceInertOutsideDirectLane()
    ' The transcode lane is out of scope (the rung playlists bake their
    ' children server-side - DN-5's disclosed residual); a burned
    ' m.transcodeAttempted keeps the leg off the HLS stream.
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    g.transcodeAttempted = true
    MaybeRefreshSignedStream(300!, 600!)
    assertEqual(g.resignTask.request, invalid)
    assertEqual(g.resignInFlight, false)
    print "TestCadenceInertOutsideDirectLane passed"
end sub

sub TestCadenceNotYetDueKeepsTheClockQuiet()
    ' Bound 2 h out against a 900 s margin: the leg declines to dispatch.
    ' The 30 s cadence floor IS consumed by the consult (that is what the
    ' floor exists to meter - clock reads, not swaps), and the latch stays
    ' down with nothing written to the task node.
    g = GetGlobalAA()
    seedResign(g)
    nowSec = CreateObject("roDateTime").AsSeconds()
    g.signedExpiryAnchor = nowSec - 21000
    g.signedExpirySeen = nowSec + 7200
    MaybeRefreshSignedStream(300!, 600!)
    assertEqual(g.resignTask.request, invalid)
    assertEqual(g.resignInFlight, false)
    assertEqual(g.resignLastCheckPos, 300)
    ' The floor then holds the next tick inside 30 s of playhead: no second
    ' clock read at all (lastAttempt was never stamped).
    assertEqual(g.resignLastAttempt, 0)
    MaybeRefreshSignedStream(310!, 600!)
    assertEqual(g.resignTask.request, invalid)
    print "TestCadenceNotYetDueKeepsTheClockQuiet passed"
end sub

sub TestCadenceSkipsBusyLatchTailAndBudget()
    ' The three cheap skips: the in-flight latch (one swap at a time), the
    ' last minute (Up Next custody owns the tail - a swap there is churn
    ' for a stream that ends before any bound), and the retirement budget.
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    g.resignInFlight = true
    MaybeRefreshSignedStream(300!, 600!)
    assertEqual(g.resignTask.request, invalid)
    g.resignInFlight = false
    MaybeRefreshSignedStream(595!, 600!)
    assertEqual(g.resignTask.request, invalid, "the last minute must not swap")
    g.resignLastCheckPos = 0
    g.resignFailures = 3
    MaybeRefreshSignedStream(300!, 600!)
    assertEqual(g.resignTask.request, invalid, "the retirement budget must hold the leg down")
    print "TestCadenceSkipsBusyLatchTailAndBudget passed"
end sub

sub TestCadenceThrottleFloorHolds()
    ' 30 s of playhead between clock consults: the first due tick
    ' dispatches; a second tick 10 s later (latch released, as after a
    ' fast decline) must not re-consult.
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    MaybeRefreshSignedStream(300!, 600!)
    assertEqual(g.resignTask.control, "run")
    g.resignInFlight = false
    g.resignTask.state = "finished"
    g.resignTask.request = invalid
    g.resignTask.control = ""
    MaybeRefreshSignedStream(310!, 600!)
    assertEqual(g.resignTask.request, invalid, "10 s after a consult the cadence floor holds")
    ' A rewind resets the floor through the absolute difference: the check
    ' must not be starved for the rest of the item by a backward seek. The
    ' 60 s ATTEMPT throttle is a separate meter (one network try per minute
    ' by law); stand it down here so this leg measures the floor, not the
    ' throttle.
    g.resignInFlight = false
    g.resignLastAttempt = 0
    MaybeRefreshSignedStream(100!, 600!)
    assertEqual(g.resignTask.request <> invalid, true, "a 200 s playhead jump reopens the cadence")
    print "TestCadenceThrottleFloorHolds passed"
end sub

' ---------------- the response arm ----------------

sub TestResignSwapRidesTheSwitchSeam()
    ' THE ACCEPTANCE, crown leg: a fresh EXTENDED mint swaps the source
    ' through the proven quality-switch machinery - the guard armed before
    ' the reassignment, the playhead carried (resume-seed law), the ledger
    ' re-stamped to the new bound, the streak zeroed.
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    nowSec = CreateObject("roDateTime").AsSeconds()
    newExp = nowSec + 20000
    ' BrightScript `+` never mixes String with numeric (the measured
    ' non-homogeneous-add fault): the exp crosses through ToStr() first.
    newExpStr = newExp.ToStr()
    resp = {
        op: "getItem"
        ok: true
        data: { id: "media-uuid-s052", stream_url: "http://srv.test/media/media-uuid-s052/stream?exp=" + newExpStr + "&sig=fresh" }
    }
    g.resignInFlight = true
    OnResignResponse(resignEvent(resp))
    assertEqual(g.resignInFlight, false)
    assertTrue(g.videoPlayer.content <> invalid, "an extended mint must swap the content node")
    assertEqual(g.videoPlayer.content.streamformat, "mp4")
    assertEqual(g.videoPlayer.control, "play")
    assertEqual(g.isPlaying, true)
    assertEqual(g.switchingQuality, true, "the guard is armed BEFORE the reassignment (S-roku-018)")
    assertEqual(g.resumeSeconds, 300!, "the playhead rides the swap (S-roku-27)")
    assertEqual(g.lastReportedPosition, 300!)
    assertEqual(g.signedExpirySeen, newExp)
    assertTrue(g.signedExpirySeen > g.signedExpiryAnchor)
    assertEqual(g.resignFailures, 0)
    print "TestResignSwapRidesTheSwitchSeam passed"
end sub

sub TestResignDeclinesForeignIdSameBoundAndDegraded()
    ' The three declines write NOTHING on the player: a foreign id (a
    ' deep-link or up-next chain swapped custody - the answer is DATA with
    ' no owner), a same-or-earlier exp (a cached answer is not an
    ' extension), and a degraded envelope (counted).
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    seen = g.signedExpirySeen
    seenLater = (seen + 9999).ToStr()
    seenSame = seen.ToStr()
    g.resignInFlight = true
    OnResignResponse(resignEvent({ op: "getItem", ok: true, data: { id: "other-item", stream_url: "http://srv.test/x?exp=" + seenLater + "&sig=z" } }))
    assertEqual(g.resignInFlight, false)
    assertEqual(g.videoPlayer.content, invalid, "a foreign id must not touch the live stream")
    g.resignInFlight = true
    OnResignResponse(resignEvent({ op: "getItem", ok: true, data: { id: "media-uuid-s052", stream_url: "http://srv.test/x?exp=" + seenSame + "&sig=z" } }))
    assertEqual(g.videoPlayer.content, invalid, "a same-or-earlier bound buys nothing")
    assertEqual(g.resignFailures, 1)
    g.resignInFlight = true
    OnResignResponse(resignEvent({ op: "getItem", ok: false, data: invalid }))
    assertEqual(g.resignFailures, 2)
    assertEqual(g.videoPlayer.content, invalid)
    print "TestResignDeclinesForeignIdSameBoundAndDegraded passed"
end sub

sub TestResignRetiresSilentlyAtTheBudget()
    ' The third consecutive decline retires the leg for the item: the
    ' bound sentinel zeroes (every future cadence check is a cheap early
    ' return) and the reactive error -> transcode-fallback arm keeps
    ' ownership - the pre-step law as the floor, never worse. Retirement
    ' is silent: no dialog, no toast, no control write.
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    g.resignFailures = 2
    g.resignInFlight = true
    OnResignResponse(resignEvent({ op: "getItem", ok: false, data: invalid }))
    assertEqual(g.signedExpirySeen, 0, "the budget retires the proactive leg")
    assertEqual(g.videoPlayer.content, invalid)
    assertEqual(g.videoPlayer.control, "")
    ' And the cadence is now inert: the next due tick never dispatches.
    MaybeRefreshSignedStream(300!, 600!)
    assertEqual(g.resignTask.request, invalid)
    print "TestResignRetiresSilentlyAtTheBudget passed"
end sub

sub TestResignIgnoresStaleAndForeignOps()
    ' An answer while the latch is down (the item switched or the scene
    ' tore down mid-flight) is discarded WITHOUT counting, and a foreign
    ' op on the dedicated node is inert - the op-gate belt.
    g = GetGlobalAA()
    seedResign(g)
    seedDueMint(g)
    nowSec = CreateObject("roDateTime").AsSeconds()
    laterExp = (nowSec + 20000).ToStr()
    OnResignResponse(resignEvent({ op: "getItem", ok: true, data: { id: "media-uuid-s052", stream_url: "http://srv.test/x?exp=" + laterExp + "&sig=z" } }))
    assertEqual(g.videoPlayer.content, invalid, "a stale answer with no owner must not swap")
    assertEqual(g.resignFailures, 0)
    g.resignInFlight = true
    OnResignResponse(resignEvent({ op: "getNextUp", ok: true, data: { id: "media-uuid-s052" } }))
    assertEqual(g.resignInFlight, true, "a foreign op on the dedicated node is not our response")
    assertEqual(g.videoPlayer.content, invalid)
    print "TestResignIgnoresStaleAndForeignOps passed"
end sub
