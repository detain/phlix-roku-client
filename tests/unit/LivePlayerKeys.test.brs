' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/LivePlayerKeys.test.brs

' ============================================================================
' [S-roku-046 phlix-roku-053] Headless pins for the LIVE PLAYER affordances.
'
' The finding: components/LivePlayerScene.brs armed exactly one key — Back —
' so the live surface was "a non-interactive video wall with an exit". The
' acceptance bar names the two affordances the server live API can answer
' (channel up/down through the roster + the existing getChannelStreamUrl op,
' INFO through the existing windowed guide read) and requires the key map
' pinned headless. The map, the zap arithmetic and the INFO line composer all
' live in source/lib/LiveTvLaws.brs (the pure-law home the module's own
' header declares), so this suite convicts them directly — no component door
' needed, the source/ symbol index resolves the closure (LiveTvLaws -> the
' Utilities belt: IsBoxedNumber / TextOrEmpty / FormatUnixTime).
'
' Refusal law pinned here: every unarmed key answers "" (the scene's
' instruction to return handled=false and let the press bubble, exactly as
' before this step), every malformed step operand answers invalid (never a
' guessed channel), and a row with no speakable title answers "" (the scene
' composes its honest line instead of blanking the label).
'
' Translate() crashes the headless interpreter, so NOTHING here touches the
' catalog path — copy composes in the scenes; LAW lives here. Every leg
' reaches its 'passed' trailer; the suite is opted into the trailer door
' (no TRAILER_EXEMPT_SUITES entry).
' ============================================================================

' --- the key map: what is armed -------------------------------------------

sub TestLivePlayerKeyArmBackStillArmed()
    ' The one key the wall already answered must keep answering, byte for
    ' byte: back -> the arm name the scene's Teardown + requestClose rides.
    assertEqual(LivePlayerKeyArm("back"), "back", "Back stays armed (the exit is not a regression)")
    print "TestLivePlayerKeyArmBackStillArmed passed"
end sub

sub TestLivePlayerKeyArmChannelKeys()
    ' The dedicated channel keys are armed on their own names.
    assertEqual(LivePlayerKeyArm("channelup"), "channelup", "channelup arms the up-step")
    assertEqual(LivePlayerKeyArm("channeldown"), "channeldown", "channeldown arms the down-step")
    print "TestLivePlayerKeyArmChannelKeys passed"
end sub

sub TestLivePlayerKeyArmArrowsFoldToSteps()
    ' On a full-screen live surface there is no list for the arrows to move,
    ' and the finding names them as the zap keys: up/down ride the SAME arms
    ' as the dedicated keys.
    assertEqual(LivePlayerKeyArm("up"), "channelup", "up folds onto the up-step arm")
    assertEqual(LivePlayerKeyArm("down"), "channeldown", "down folds onto the down-step arm")
    print "TestLivePlayerKeyArmArrowsFoldToSteps passed"
end sub

sub TestLivePlayerKeyArmInfo()
    ' INFO is the program-detail affordance the server can answer.
    assertEqual(LivePlayerKeyArm("info"), "info", "info arms the program-detail read")
    print "TestLivePlayerKeyArmInfo passed"
end sub

' --- the key map: what is deliberately NOT armed --------------------------

sub TestLivePlayerKeyArmTransportRefused()
    ' The finding's own Roku-inherent-unsupported half: a live tuner stream
    ' has no position to move, so play/pause/rewind/fastforward/replay stay
    ' UNARMED and the Video node keeps whatever native handling firmware
    ' gives them. Minting a fake seek is the S-roku-55 invention the refusal
    ' law forbids — these legs convict that the arms were never grown.
    assertEqual(LivePlayerKeyArm("play"), "", "play is not armed on a live stream")
    assertEqual(LivePlayerKeyArm("pause"), "", "pause is not armed on a live stream")
    assertEqual(LivePlayerKeyArm("rewind"), "", "rewind is not armed on a live stream")
    assertEqual(LivePlayerKeyArm("fastforward"), "", "fastforward is not armed on a live stream")
    assertEqual(LivePlayerKeyArm("replay"), "", "replay is not armed on a live stream")
    print "TestLivePlayerKeyArmTransportRefused passed"
end sub

sub TestLivePlayerKeyArmSeekAndDialogKeysRefused()
    ' left/right would fake a scrub the tuner cannot honour; OK/options would
    ' open a dialog this scene owns no surface for. Both pass through unarmed.
    assertEqual(LivePlayerKeyArm("left"), "", "left is not armed (no scrub on live)")
    assertEqual(LivePlayerKeyArm("right"), "", "right is not armed (no scrub on live)")
    assertEqual(LivePlayerKeyArm("OK"), "", "OK is not armed (this scene owns no dialog)")
    assertEqual(LivePlayerKeyArm("options"), "", "options is not armed (this scene owns no panel)")
    print "TestLivePlayerKeyArmSeekAndDialogKeysRefused passed"
end sub

sub TestLivePlayerKeyArmUnknownAndCaseLaw()
    ' An unlisted key answers "" — the scene returns handled=false and the
    ' press bubbles, the pre-step behaviour for everything unarmed. The map
    ' is lowercase-keyed for the case-sensitivity law RemoteKeys.brs pins:
    ' BrightScript `=` is case-SENSITIVE (the case-insensitive operator is
    ' `like`), so a mixed-case spelling is not a key any documented firmware/
    ' ECP path emits and stays unarmed.
    assertEqual(LivePlayerKeyArm("rev"), "", "an alias reaches the map already folded, never raw")
    assertEqual(LivePlayerKeyArm("select"), "", "select is not a live arm")
    assertEqual(LivePlayerKeyArm(""), "", "the empty key answers unarmed")
    assertEqual(LivePlayerKeyArm("Back"), "", "BACK-case drift is unarmed (case-sensitive law)")
    assertEqual(LivePlayerKeyArm("Info"), "", "Info is unarmed (case-sensitive law)")
    print "TestLivePlayerKeyArmUnknownAndCaseLaw passed"
end sub

' --- the zap arithmetic ----------------------------------------------------
' Each leg reads the answer's .index member (the LiveTvGuideWindow shape: a
' bare numeric crossing an `as Object` return arrives boxed as roInt, which
' the oracle cannot compare to an intrinsic literal, so the LAW answers an AA
' and the pin convicts the value).

sub TestLivePlayerStepUpMidRoster()
    ' The plain case: row 1 of 4, one up -> row 2.
    assertEqual(LivePlayerChannelStep(1, 1, 4).index, 2, "a mid-roster up-step moves one row")
    print "TestLivePlayerStepUpMidRoster passed"
end sub

sub TestLivePlayerStepDownMidRoster()
    assertEqual(LivePlayerChannelStep(2, -1, 4).index, 1, "a mid-roster down-step moves one row")
    print "TestLivePlayerStepDownMidRoster passed"
end sub

sub TestLivePlayerStepWrapsForwardAtEnd()
    ' THE live-TV posture: channel up from the LAST row lands on the first.
    ' A viewer must never be parked against the end of the list.
    assertEqual(LivePlayerChannelStep(3, 1, 4).index, 0, "up from the last row wraps to the first")
    print "TestLivePlayerStepWrapsForwardAtEnd passed"
end sub

sub TestLivePlayerStepWrapsBackwardAtStart()
    ' ...and down from the first row wraps to the last.
    assertEqual(LivePlayerChannelStep(0, -1, 4).index, 3, "down from the first row wraps to the last")
    print "TestLivePlayerStepWrapsBackwardAtStart passed"
end sub

sub TestLivePlayerStepSingleChannelRoster()
    ' A one-channel roster steps back onto itself in both directions — the
    ' wrap arms meet at n=1, and the scene re-tunes the only row it has.
    assertEqual(LivePlayerChannelStep(0, 1, 1).index, 0, "up on a one-channel roster stays on it")
    assertEqual(LivePlayerChannelStep(0, -1, 1).index, 0, "down on a one-channel roster stays on it")
    print "TestLivePlayerStepSingleChannelRoster passed"
end sub

sub TestLivePlayerStepRefusesUnknownCursor()
    ' The cursor the scene stamps -1 for ("nothing on screen / the roster
    ' re-loaded under the open player") must refuse, not guess a channel.
    assertEqual(LivePlayerChannelStep(-1, 1, 4), invalid, "an unknown cursor steps to nothing")
    assertEqual(LivePlayerChannelStep(9, 1, 4), invalid, "a cursor past the roster end is refused")
    assertEqual(LivePlayerChannelStep(4, 1, 4), invalid, "the count itself is not a row index")
    print "TestLivePlayerStepRefusesUnknownCursor passed"
end sub

sub TestLivePlayerStepRefusesEmptyRoster()
    ' No channels loaded -> no step, in either direction.
    assertEqual(LivePlayerChannelStep(0, 1, 0), invalid, "an empty roster cannot be stepped")
    assertEqual(LivePlayerChannelStep(0, -1, 0), invalid, "an empty roster cannot be stepped down")
    print "TestLivePlayerStepRefusesEmptyRoster passed"
end sub

sub TestLivePlayerStepRefusesOutOfContractDelta()
    ' Only a single-row step is in contract: the map mints no multi-zap, so a
    ' 0 or |delta| > 1 is a caller bug answered invalid rather than a policy
    ' nobody asked for.
    assertEqual(LivePlayerChannelStep(1, 0, 4), invalid, "a zero step is refused")
    assertEqual(LivePlayerChannelStep(1, 2, 4), invalid, "a double up-step is out of contract")
    assertEqual(LivePlayerChannelStep(1, -2, 4), invalid, "a double down-step is out of contract")
    print "TestLivePlayerStepRefusesOutOfContractDelta passed"
end sub

sub TestLivePlayerStepRefusesBoxedWrongOperands()
    ' The belt law the module ships: a quoted number is the device roString
    ' shape and never crosses Int() here — every malformed operand refuses
    ' rather than stepping to a wrong channel.
    assertEqual(LivePlayerChannelStep("1", 1, 4), invalid, "a quoted index refuses")
    assertEqual(LivePlayerChannelStep(1, "1", 4), invalid, "a quoted delta refuses")
    assertEqual(LivePlayerChannelStep(1, 1, "4"), invalid, "a quoted count refuses")
    assertEqual(LivePlayerChannelStep(invalid, 1, 4), invalid, "an invalid index refuses")
    assertEqual(LivePlayerChannelStep(1, invalid, 4), invalid, "an invalid delta refuses")
    print "TestLivePlayerStepRefusesBoxedWrongOperands passed"
end sub

' --- the INFO detail line ---------------------------------------------------

sub TestLivePlayerDetailComposesTitleWindow()
    ' The all-native row: "<title>  <start>-<end>". The window rides the
    ' row's OWN fields through the caption belt's FormatUnixTime, so the line
    ' is server data end to end — CHECK-19's hardcoded-string law over the
    ' rendering scene stays satisfied because the scene composes nothing.
    row = { title: "Prime Time", start_time: 1700000000, end_time: 1700003600 }
    want = "Prime Time  " + FormatUnixTime(1700000000) + "-" + FormatUnixTime(1700003600)
    assertEqual(LiveTvProgramDetailText(row), want, "title + start-end window compose in order")
    print "TestLivePlayerDetailComposesTitleWindow passed"
end sub

sub TestLivePlayerDetailAppendsDescription()
    ' A row that carries a description gets it on the tail, trimmed.
    row = { title: "News", start_time: 1700000000, end_time: 1700001800, description: "  Evening headlines  " }
    want = "News  " + FormatUnixTime(1700000000) + "-" + FormatUnixTime(1700001800) + "  Evening headlines"
    assertEqual(LiveTvProgramDetailText(row), want, "the description rides the tail, trimmed")
    print "TestLivePlayerDetailAppendsDescription passed"
end sub

sub TestLivePlayerDetailTitleOnly()
    ' A row with no usable window degrades to the title alone — a shorter
    ' line, never a lie about the time. A HALF window is no window: the
    ' bracket renders only when its START survived the shape gate, so a
    ' quoted start_time drops the whole time column rather than printing an
    ' end with nothing to read it against.
    assertEqual(LiveTvProgramDetailText({ title: "Late Show" }), "Late Show", "no window, title alone")
    assertEqual(LiveTvProgramDetailText({ title: "Late Show", start_time: "1700000000", end_time: 1700003600 }), "Late Show", "a quoted start is shape-gated out and the half-window goes with it")
    assertEqual(LiveTvProgramDetailText({ title: "Late Show", start_time: 1700000000, end_time: "1700003600" }), "Late Show  " + FormatUnixTime(1700000000), "a missing end still speaks the start")
    print "TestLivePlayerDetailTitleOnly passed"
end sub

sub TestLivePlayerDetailRefusesUnsoundTitle()
    ' The boxed-number title (the S-roku-005 class: a name-as-number row)
    ' answers "" — the scene then speaks its honest line instead of writing
    ' a number to the label or Type-mismatching the concat. An absent/blank/
    ' invalid title answer the same "".
    assertEqual(LiveTvProgramDetailText({ title: 42, start_time: 1700000000 }), "", "a boxed-number title answers the empty line")
    assertEqual(LiveTvProgramDetailText({ start_time: 1700000000 }), "", "no title, no line")
    assertEqual(LiveTvProgramDetailText({ title: "   " }), "", "a whitespace title answers the empty line")
    assertEqual(LiveTvProgramDetailText({ title: invalid }), "", "an explicit invalid title answers the empty line")
    print "TestLivePlayerDetailRefusesUnsoundTitle passed"
end sub

sub TestLivePlayerDetailRefusesNonRow()
    ' invalid and containers are not program rows; both answer "" and the
    ' scene reports honestly rather than crashing on a member read.
    assertEqual(LiveTvProgramDetailText(invalid), "", "no row, no line")
    assertEqual(LiveTvProgramDetailText("Prime Time"), "", "a bare string is not a row")
    print "TestLivePlayerDetailRefusesNonRow passed"
end sub
