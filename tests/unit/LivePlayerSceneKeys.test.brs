' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/LivePlayerSceneKeys.test.brs

' ============================================================================
' [S-roku-046 phlix-roku-053] Headless pins for the LIVE PLAYER's own
' OnKeyEvent dispatcher (components/LivePlayerScene.brs).
'
' LivePlayerKeys.test.brs convicts the MAP (LivePlayerKeyArm), the zap
' arithmetic and the INFO composer. This suite convicts the thin dispatcher
' that consumes them — the file the finding cited (:110-120, "OnKeyEvent
' handles Back only"), so a re-drift back to a one-key wall reddens here even
' if somebody re-points the map at something else:
'   * every armed press raises the signal the PARENT listens for (the player
'     owns the picture, the roster + wire live in LiveTvScene);
'   * the arrows reach the same signals as the dedicated channel keys;
'   * the legacy/ECP alias boundary is consulted (NormalizeTransportKeyAlias
'     runs before the map — the S-roku-55 law);
'   * Back keeps its exact pre-step behaviour (Teardown + requestClose);
'   * an UNARMED key raises nothing and answers handled=false, so the press
'     bubbles as it always has;
'   * a release (press = false) never fires an arm;
'   * ShowProgramInfo lands the parent's answer on the scene's own status
'     label and coerces invalid to the clear-the-label "".
'
' Observation seams (brs-safe, the AudiobookPlayerLaws precedent): every leg
' seeds m as the global AA with plain-object fakes and calls OnKeyEvent /
' ShowProgramInfo directly. NO leg calls Init (no CreateObject/roSGNode) and
' NO leg reaches the Translate path (the documented headless locale wall) —
' the arms below are exactly the ones that never touch copy.
'
' Door: first LivePlayerScene EXTRA_SOURCES entry, plus components/RemoteKeys.brs
' for the alias map (brs's symbol index covers source/ only — the
' AudiobookPlayerLaws precedent). One component per suite: LivePlayerScene
' shares the plain names Init/SetStatus/Teardown/OnKeyEvent with LiveTvScene,
' so the two files can never co-load in one interpreter run.
'
' Scope honesty: the PARENT-side arms this dispatcher feeds (OnPlayerStepRequest
' / OnPlayerInfoRequest in components/LiveTvScene.brs, and the info branch of
' its OnApiResponse) touch CreateObject + the ApiTask wire and stay device
' venue; what they compute is convicted by the laws in
' LivePlayerKeys.test.brs and the roster hop is the shipped PlayChannel chain
' the LiveTvLaws suite already owns.
' ============================================================================

sub seedLivePlayer(g as Object)
    ' A tuned channel: the Video node is live, the labels exist. The three
    ' interface signals start invalid so "nothing raised" is distinguishable
    ' from a value the leg wrote.
    g.videoPlayer = { control: "", state: "playing", UnObserveField: sub(field as String)
                      end sub }
    g.top = { requestClose: invalid, requestChannelStep: invalid, requestProgramInfo: invalid }
    g.titleLabel = { text: "News" }
    g.statusLabel = { text: "" }
end sub

' --- the exit keeps its exact behaviour ------------------------------------

sub TestLivePlayerBackStillTearsDownAndCloses()
    ' THE no-regression leg: Back was the one key the wall answered, and it
    ' still stops the Video node, releases the state observer and raises
    ' requestClose (never the top's Close method — the &hF4 class CHECK-2 convicts).
    g = GetGlobalAA()
    seedLivePlayer(g)
    handled = OnKeyEvent("back", true)
    assertTrue(handled, "Back must stay consumed")
    assertEqual(g.videoPlayer.control, "stop", "Back stops the Video node")
    assertTrue(g.top.requestClose, "Back raises requestClose for the parent")
    assertEqual(g.top.requestChannelStep, invalid, "Back raises no zap signal")
    print "TestLivePlayerBackStillTearsDownAndCloses passed"
end sub

' --- the channel keys raise the parent's step signal ----------------------

sub TestLivePlayerChannelUpRaisesStep()
    ' The dedicated key carries the +1 delta the parent's arithmetic consumes.
    g = GetGlobalAA()
    seedLivePlayer(g)
    handled = OnKeyEvent("channelup", true)
    assertTrue(handled, "channelup is consumed")
    assertEqual(g.top.requestChannelStep, 1, "channelup raises delta +1")
    assertEqual(g.top.requestClose, invalid, "a zap never closes the scene")
    print "TestLivePlayerChannelUpRaisesStep passed"
end sub

sub TestLivePlayerChannelDownRaisesStep()
    g = GetGlobalAA()
    seedLivePlayer(g)
    handled = OnKeyEvent("channeldown", true)
    assertTrue(handled, "channeldown is consumed")
    assertEqual(g.top.requestChannelStep, -1, "channeldown raises delta -1")
    print "TestLivePlayerChannelDownRaisesStep passed"
end sub

sub TestLivePlayerArrowsRaiseSteps()
    ' On this full-screen surface there is no list for the arrows to move, so
    ' the map folds them onto the same arms — and the dispatcher must honour
    ' that fold rather than arm only the dedicated spellings.
    g = GetGlobalAA()
    seedLivePlayer(g)
    assertTrue(OnKeyEvent("up", true), "up is consumed")
    assertEqual(g.top.requestChannelStep, 1, "up raises the +1 step")
    g.top = { requestClose: invalid, requestChannelStep: invalid, requestProgramInfo: invalid }
    assertTrue(OnKeyEvent("down", true), "down is consumed")
    assertEqual(g.top.requestChannelStep, -1, "down raises the -1 step")
    print "TestLivePlayerArrowsRaiseSteps passed"
end sub

sub TestLivePlayerInfoRaisesRequest()
    ' INFO raises the read; the player never composes the line itself (the
    ' guide wire belongs to the parent).
    g = GetGlobalAA()
    seedLivePlayer(g)
    handled = OnKeyEvent("info", true)
    assertTrue(handled, "info is consumed")
    assertTrue(g.top.requestProgramInfo, "info raises the parent's program-detail request")
    assertEqual(g.top.requestChannelStep, invalid, "info never steps a channel")
    print "TestLivePlayerInfoRaisesRequest passed"
end sub

' --- the transport keys stay unarmed (the finding's own unsupported half) --

sub TestLivePlayerTransportKeyBubbles()
    ' play/pause/rewind/fastforward on a live tuner stream have no position to
    ' move, so the dispatcher must NOT consume them: handled=false and no
    ' signal raised, exactly the pre-step behaviour, leaving firmware's native
    ' Video handling intact.
    g = GetGlobalAA()
    seedLivePlayer(g)
    assertEqual(OnKeyEvent("play", true), false, "play is not consumed on live")
    assertEqual(OnKeyEvent("pause", true), false, "pause is not consumed on live")
    assertEqual(OnKeyEvent("rewind", true), false, "rewind is not consumed on live")
    assertEqual(OnKeyEvent("fastforward", true), false, "fastforward is not consumed on live")
    assertEqual(OnKeyEvent("OK", true), false, "OK is not consumed (no dialog on this scene)")
    assertEqual(g.top.requestChannelStep, invalid, "no transport key raises a step")
    assertEqual(g.top.requestProgramInfo, invalid, "no transport key raises info")
    assertEqual(g.top.requestClose, invalid, "no transport key closes the scene")
    print "TestLivePlayerTransportKeyBubbles passed"
end sub

sub TestLivePlayerAliasBoundaryIsConsulted()
    ' The S-roku-55 law at this boundary: an alias spelling is folded through
    ' NormalizeTransportKeyAlias BEFORE the map, so a legacy/ECP sender drives
    ' the same arms. "rev" folds to "rewind", which this surface refuses to
    ' arm — the conviction is that the fold RAN (no arm, no crash, no signal)
    ' rather than the alias falling through the map as an unknown key.
    g = GetGlobalAA()
    seedLivePlayer(g)
    assertEqual(OnKeyEvent("rev", true), false, "the rev alias reaches the unarmed rewind arm")
    assertEqual(OnKeyEvent("playpause", true), false, "the playpause alias folds onto the unarmed play arm")
    assertEqual(g.top.requestChannelStep, invalid, "an alias raises no step")
    print "TestLivePlayerAliasBoundaryIsConsulted passed"
end sub

sub TestLivePlayerReleaseNeverFires()
    ' Every arm sits behind `press`: a key release must raise nothing and
    ' consume nothing, or a single physical press would double-fire a zap.
    g = GetGlobalAA()
    seedLivePlayer(g)
    assertEqual(OnKeyEvent("channelup", false), false, "a channelup release is not consumed")
    assertEqual(g.top.requestChannelStep, invalid, "a release raises no step")
    assertEqual(OnKeyEvent("back", false), false, "a back release is not consumed")
    assertEqual(g.top.requestClose, invalid, "a release never closes the scene")
    print "TestLivePlayerReleaseNeverFires passed"
end sub

' --- the answer sink -------------------------------------------------------

sub TestLivePlayerShowProgramInfoWritesLabel()
    ' The parent's composed line lands on THIS scene's status label (the
    ' viewer is looking at the picture, not at the list behind it).
    g = GetGlobalAA()
    seedLivePlayer(g)
    ShowProgramInfo("Prime Time  11/14 17:13-11/14 18:20")
    assertEqual(g.statusLabel.text, "Prime Time  11/14 17:13-11/14 18:20", "the detail line reaches the label")
    print "TestLivePlayerShowProgramInfoWritesLabel passed"
end sub

sub TestLivePlayerShowProgramInfoCoercesInvalid()
    ' The clear-the-label arm: "" must blank the status line, never leave a
    ' stale verdict on screen. The sibling `if line = invalid then line = ""`
    ' coercion inside the sink is the byte-identical idiom this file already
    ' ships for LoadStream's typed title crossing — brs refuses to deliver an
    ' invalid through a typed String parameter at all ("Provided arguments
    ' don't match ShowProgramInfo's signature", measured), so that one arm is
    ' device-only and the CALLER composes a String (the parent hands it either
    ' the law's line or a Translate verdict). Disclosed, not faked.
    g = GetGlobalAA()
    seedLivePlayer(g)
    g.statusLabel.text = "stale line"
    ShowProgramInfo("")
    assertEqual(g.statusLabel.text, "", "the empty line clears the label")
    print "TestLivePlayerShowProgramInfoCoercesInvalid passed"
end sub

sub TestLivePlayerShowProgramInfoSurvivesMissingLabel()
    ' The belt the file already ships for every other label: a scene whose
    ' statusLabel was never found answers the write with nothing, never a
    ' &hEC dot-on-non-object.
    g = GetGlobalAA()
    seedLivePlayer(g)
    g.statusLabel = invalid
    ShowProgramInfo("Prime Time")
    print "TestLivePlayerShowProgramInfoSurvivesMissingLabel passed"
end sub

' --- the dispatcher is a thin consumer of the MAP, not a private ladder ---

sub TestLivePlayerDispatcherMatchesMap()
    ' THE anti-drift leg: this handler must consume EXACTLY the keys the pure
    ' map arms, and no others. If the ladder is re-inlined (the shape the
    ' finding convicted) or the map grows an arm the scene never raises, the
    ' two lists diverge and this leg reddens — the map in
    ' LivePlayerKeys.test.brs pins WHAT each key means; this leg pins that the
    ' scene actually consults it.
    keys = ["back", "channelup", "channeldown", "up", "down", "info",
            "play", "pause", "rewind", "fastforward", "replay",
            "left", "right", "OK", "options", "list", "rev", "fwd",
            "instantreplay", "playpause", "select", ""]
    for each k in keys
        g = GetGlobalAA()
        seedLivePlayer(g)
        consumed = OnKeyEvent(k, true)
        armed = LivePlayerKeyArm(NormalizeTransportKeyAlias(k)) <> ""
        assertEqual(consumed, armed, "dispatcher and map must agree on key '" + k + "'")
    end for
    print "TestLivePlayerDispatcherMatchesMap passed"
end sub
