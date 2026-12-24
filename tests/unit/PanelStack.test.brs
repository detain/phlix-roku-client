' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PanelStack.test.brs

' ===========================================
' PlayerScene panel-stack law - unit tests (MJ-12 era)
'
' The scene itself is component-scope and cannot execute in the headless
' harness (same split the SleepTimer suite proves); these tests drive the
' carved-out decision functions in source/player/PanelStack.brs, and
' components/PlayerScene.brs OnKeyEvent/CloseTrackListPanel route through
' them, so a scene-side re-order or re-raw focus change cannot keep CI green
' unless the pinned decision changes with it.
'
' RED-AT-PARENT MEASUREMENT: on the pre-cure tree these functions do not
' exist - the whole suite fails unresolved-call (measured, see fix log),
' which is exactly the order law nothing pinned before MJ-12.
' ===========================================

sub TestPanelStackChildClosesFirst()
    ' THE MJ-12 law: with the track list open on top of the settings panel,
    ' the stack's topmost owner is the CHILD - Back closes the track list and
    ' the settings panel survives. The pre-cure arm order answered "settings".
    assertEqual(PlayerTopOpenPanel(true, true), "trackList")
    print "TestPanelStackChildClosesFirst passed"
end sub

sub TestPanelStackSingletonsUnchanged()
    ' One open panel answers for itself; nothing open answers "".
    assertEqual(PlayerTopOpenPanel(true, false), "settings")
    assertEqual(PlayerTopOpenPanel(false, true), "trackList")
    assertEqual(PlayerTopOpenPanel(false, false), "")
    print "TestPanelStackSingletonsUnchanged passed"
end sub

sub TestPanelStackCloseFocusFollowsStack()
    ' Closing the child while the parent is open hands focus to the settings
    ' list; with the parent hidden (chapter-picker state) focus goes to the
    ' scene root - the old unconditional settingsList re-focus parked on an
    ' invisible node there.
    assertEqual(PlayerPanelCloseFocus("trackList", true), "settingsList")
    assertEqual(PlayerPanelCloseFocus("trackList", false), "sceneRoot")
    print "TestPanelStackCloseFocusFollowsStack passed"
end sub

sub TestPanelStackCloseFocusParentlessPanels()
    ' Closing the settings panel (or any panel without an open parent below
    ' it) never claims a hand-off: sceneRoot, matching the shipped
    ' CloseSettingsPanel idiom.
    assertEqual(PlayerPanelCloseFocus("settings", true), "sceneRoot")
    assertEqual(PlayerPanelCloseFocus("settings", false), "sceneRoot")
    assertEqual(PlayerPanelCloseFocus("quality", true), "sceneRoot")
    print "TestPanelStackCloseFocusParentlessPanels passed"
end sub

' ===========================================
' S-roku-047 [review roku-054]: transport fall-through vectors. One key-
' ladder vector per panel in the OnKeyEvent registry: play/pause falls
' through while the panel's action row is NOT focused, and every other key
' (and play/pause WITH the row focused) keeps the arm's terminal ownership.
' ===========================================

sub TestPanelStackTransportFallthroughMarker()
    assertTrue(PlayerPanelTransportFallthrough("marker", "play", false), "marker: play falls through off the type list")
    assertTrue(PlayerPanelTransportFallthrough("marker", "pause", false), "marker: pause falls through off the type list")
    assertFalse(PlayerPanelTransportFallthrough("marker", "play", true), "marker: play owned while the type list is focused")
    assertFalse(PlayerPanelTransportFallthrough("marker", "back", false), "marker: back never falls through")
    print "TestPanelStackTransportFallthroughMarker passed"
end sub

sub TestPanelStackTransportFallthroughSleep()
    assertTrue(PlayerPanelTransportFallthrough("sleep", "play", false), "sleep: play falls through off the preset list")
    assertTrue(PlayerPanelTransportFallthrough("sleep", "pause", false), "sleep: pause falls through off the preset list")
    assertFalse(PlayerPanelTransportFallthrough("sleep", "pause", true), "sleep: pause owned while the preset list is focused")
    assertFalse(PlayerPanelTransportFallthrough("sleep", "options", false), "sleep: options never falls through")
    print "TestPanelStackTransportFallthroughSleep passed"
end sub

sub TestPanelStackTransportFallthroughPip()
    assertTrue(PlayerPanelTransportFallthrough("pip", "play", false), "pip: play falls through off the exit button")
    assertTrue(PlayerPanelTransportFallthrough("pip", "pause", false), "pip: pause falls through off the exit button")
    assertFalse(PlayerPanelTransportFallthrough("pip", "play", true), "pip: play owned while the exit button is focused")
    assertFalse(PlayerPanelTransportFallthrough("pip", "back", false), "pip: back never falls through")
    print "TestPanelStackTransportFallthroughPip passed"
end sub

sub TestPanelStackTransportFallthroughSync()
    assertTrue(PlayerPanelTransportFallthrough("sync", "play", false), "sync: play falls through off the group list")
    assertTrue(PlayerPanelTransportFallthrough("sync", "pause", false), "sync: pause falls through off the group list")
    assertFalse(PlayerPanelTransportFallthrough("sync", "play", true), "sync: play owned while the group list is focused")
    assertFalse(PlayerPanelTransportFallthrough("sync", "list", false), "sync: the crown-handoff list key never falls through")
    print "TestPanelStackTransportFallthroughSync passed"
end sub

sub TestPanelStackTransportFallthroughQuality()
    assertTrue(PlayerPanelTransportFallthrough("quality", "play", false), "quality: play falls through off the rung list")
    assertTrue(PlayerPanelTransportFallthrough("quality", "pause", false), "quality: pause falls through off the rung list")
    assertFalse(PlayerPanelTransportFallthrough("quality", "pause", true), "quality: pause owned while the rung list is focused")
    assertFalse(PlayerPanelTransportFallthrough("quality", "up", false), "quality: up (the close key) never falls through")
    print "TestPanelStackTransportFallthroughQuality passed"
end sub

sub TestPanelStackTransportFallthroughSettings()
    assertTrue(PlayerPanelTransportFallthrough("settings", "play", false), "settings: play falls through off the row list")
    assertTrue(PlayerPanelTransportFallthrough("settings", "pause", false), "settings: pause falls through off the row list")
    assertFalse(PlayerPanelTransportFallthrough("settings", "play", true), "settings: play owned while the row list is focused")
    assertFalse(PlayerPanelTransportFallthrough("settings", "down", false), "settings: down (the close key) never falls through")
    print "TestPanelStackTransportFallthroughSettings passed"
end sub

sub TestPanelStackTransportFallthroughTrackList()
    assertTrue(PlayerPanelTransportFallthrough("trackList", "play", false), "trackList: play falls through off the track list")
    assertTrue(PlayerPanelTransportFallthrough("trackList", "pause", false), "trackList: pause falls through off the track list")
    assertFalse(PlayerPanelTransportFallthrough("trackList", "pause", true), "trackList: pause owned while the track list is focused")
    assertFalse(PlayerPanelTransportFallthrough("trackList", "back", false), "trackList: back never falls through")
    print "TestPanelStackTransportFallthroughTrackList passed"
end sub

sub TestPanelStackTransportFallthroughRegistryGate()
    ' The custody registry: a panel name outside it swallows EVERYTHING
    ' (the pre-cure terminal shape), so a future ladder arm cannot opt out
    ' of the fall-through law silently — admission is a deliberate edit to
    ' the registry in source/player/PanelStack.brs.
    assertFalse(PlayerPanelTransportFallthrough("someFuturePanel", "play", false), "unregistered panel keeps the terminal swallow")
    assertFalse(PlayerPanelTransportFallthrough("", "pause", false), "the empty name is not registered")
    ' Only play/pause ever fall through — scrub and d-pad keys keep the
    ' panel's ownership even with the row unfocused.
    assertFalse(PlayerPanelTransportFallthrough("sync", "left", false), "left never falls through")
    assertFalse(PlayerPanelTransportFallthrough("sync", "right", false), "right never falls through")
    assertFalse(PlayerPanelTransportFallthrough("sync", "rewind", false), "rewind never falls through")
    assertFalse(PlayerPanelTransportFallthrough("sync", "fastforward", false), "fastforward never falls through")
    assertFalse(PlayerPanelTransportFallthrough("sync", "OK", false), "OK never falls through")
    print "TestPanelStackTransportFallthroughRegistryGate passed"
end sub
