' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/DetailSceneStartOver.test.brs

' ===============================================================
' S-roku-028 [phlix-roku-032] — the detail page's play-from-
' beginning menu is a set of pure laws in components/DetailScene.brs;
' this suite rides the EXTRA_SOURCES door (the DetailScenePlaylist-
' Manage precedent: product code is convicted where it lives, not in
' a relocated fake). The laws pin the start-over answer-ownership
' rule (the completeSession reached_end:false reply may chain a play
' ONLY for the item it was dispatched for — the S-roku-37 r3
' ownership class) and the menu-open gate table (playable + a real
' bookmark + an idle door; the seat's "server resume overwritten only
' by the explicit user choice" acceptance, expressed as the refusal
' arms). Focus/panel plumbing itself stays with the shipped overlay
' precedent review, mirroring the repo's split. Every leg prints its
' 'passed' trailer; the suite is TRAILER_REQUIRED-armed by default
' (S-roku-37 r4 law, opt-OUT since S-roku-037).
' ===============================================================

sub TestStartOverAnswerOwnershipLaw()
    ' The dispatched item stamp is the ONLY thing that may chain a play
    ' off the completion reply: match plays, mismatch and the empty
    ' (never-dispatched / already-consumed) stamp refuse.
    assertTrue(DetailStartOverAnswerOwnsItem("abc123", "abc123"), "own answer chains the play")
    assertFalse(DetailStartOverAnswerOwnsItem("abc123", "def456"), "a switched screen item refuses")
    assertFalse(DetailStartOverAnswerOwnsItem("", "abc123"), "no stamp, no chain")
    assertFalse(DetailStartOverAnswerOwnsItem("", ""), "the empty-pair cannot impersonate ownership")
    print "TestStartOverAnswerOwnershipLaw passed"
end sub

sub TestOptionsMenuGateTable()
    ' The menu opens for a playable item that actually carries a resume
    ' bookmark, on an idle door. No bookmark = nothing to clear = no menu
    ' (never a dead-end dialog); non-playable = no stream to start; a
    ' busy door (mutation OR playback-info in flight) is refused — the
    ' W-min93 serialization law over the new leg.
    assertTrue(DetailOptionsMenuAllowed(true, 125.5, false), "bookmark + playable + idle opens")
    assertFalse(DetailOptionsMenuAllowed(false, 125.5, false), "non-playable never opens")
    assertFalse(DetailOptionsMenuAllowed(true, 0.0, false), "no bookmark, no menu")
    assertFalse(DetailOptionsMenuAllowed(true, invalid, false), "invalid resume is not a bookmark")
    assertFalse(DetailOptionsMenuAllowed(true, 125.5, true), "busy door refuses")
    print "TestOptionsMenuGateTable passed"
end sub

sub TestOptionsMenuGateAcceptsIntResume()
    ' The continue-watching lift can land whole seconds in the intrinsic
    ' Integer shape (JSON numbers arrive boxed; hand-built state carries
    ' intrinsics). The gate judges value, not numeric flavor.
    assertTrue(DetailOptionsMenuAllowed(true, 300, false), "integer seconds open the menu")
    assertFalse(DetailOptionsMenuAllowed(true, -5, false), "a negative offset is not a bookmark")
    print "TestOptionsMenuGateAcceptsIntResume passed"
end sub
