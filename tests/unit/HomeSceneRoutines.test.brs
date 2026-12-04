' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/HomeSceneRoutines.test.brs

' ===============================================================
' W14L1 RT-091 [m] - the up-next launch chain arms only when its
' own request really runs. components/HomeScene.brs rides the
' EXTRA_SOURCES door. The bug class: pendingUpNext was written
' BEFORE the apiTask.state busy check, so a press during another
' caller's in-flight getItem armed the dispatcher with no request
' owed - the next getItem reply (belonging to the resume chain)
' was mis-consumed as an up-next answer, and the real press died.
' ===============================================================

sub seedUpNext(g)
    g.upNextItems = CreateObject("roArray", 1, true)
    g.upNextItems.Push({ id: "abc123" })
    g.pendingUpNext = invalid
    g.apiTask = {
        state: ""
        control: ""
        request: invalid
    }
end sub

sub TestHomeUpNextBusyTaskDoesNotArm()
    ' THE RED-FIRST LEG AT BASE: pre-fix the arm landed before the busy
    ' check, so this exact call left pendingUpNext pointing at a request
    ' that was never issued.
    g = GetGlobalAA()
    seedUpNext(g)
    g.apiTask.state = "run"
    fakeEvent = {
        getData: function() as Integer
            return 0
        end function
    }
    OnUpNextItemSelected(fakeEvent)
    assertEqual(g.pendingUpNext, invalid)
    assertEqual(g.apiTask.control, "")
    assertEqual(g.apiTask.request, invalid)
    print "TestHomeUpNextBusyTaskDoesNotArm passed"
end sub

sub TestHomeUpNextIdleTaskArmsAndIssues()
    ' The press path stays whole: armed chain + its own getItem in flight.
    g = GetGlobalAA()
    seedUpNext(g)
    fakeEvent = {
        getData: function() as Integer
            return 0
        end function
    }
    OnUpNextItemSelected(fakeEvent)
    assertTrue(g.pendingUpNext <> invalid)
    assertEqual(g.pendingUpNext.mediaItemId, "abc123")
    assertEqual(g.pendingUpNext.item, invalid)
    assertEqual(g.apiTask.request.op, "getItem")
    assertEqual(g.apiTask.request.itemId, "abc123")
    assertEqual(g.apiTask.control, "run")
    print "TestHomeUpNextIdleTaskArmsAndIssues passed"
end sub

sub TestHomeUpNextRetryAfterBusyArms()
    ' The cure's promise: a free task on the next press arms normally.
    g = GetGlobalAA()
    seedUpNext(g)
    g.apiTask.state = "run"
    fakeEvent = {
        getData: function() as Integer
            return 0
        end function
    }
    OnUpNextItemSelected(fakeEvent)
    g.apiTask.state = "fine"
    OnUpNextItemSelected(fakeEvent)
    assertTrue(g.pendingUpNext <> invalid)
    assertEqual(g.apiTask.control, "run")
    print "TestHomeUpNextRetryAfterBusyArms passed"
end sub

sub TestHomeUpNextGuardsPrecedTheArm()
    ' Out-of-bounds index, invalid item, and a media-less row never arm
    ' the chain even with an idle task (the guards above the arm hold).
    g = GetGlobalAA()
    seedUpNext(g)
    low = { getData: function() as Integer
        return 7
    end function }
    OnUpNextItemSelected(low)
    assertEqual(g.pendingUpNext, invalid)

    g.upNextItems[0] = { media_item_id: "mm9" }
    ok = { getData: function() as Integer
        return 0
    end function }
    OnUpNextItemSelected(ok)
    assertEqual(g.pendingUpNext.mediaItemId, "mm9")

    g.upNextItems[0] = { junk: 1 }
    ' Clean slate: this leg convicts the JUNK ROW guard (no arm), not the
    ' previous leg's still-standing arm.
    g.pendingUpNext = invalid
    OnUpNextItemSelected(ok)
    assertEqual(g.pendingUpNext, invalid)
    print "TestHomeUpNextGuardsPrecedTheArm passed"
end sub

sub TestHomeUpNextMalformedIdNeverArms()
    ' [RT-093 W16L5] The shape gate is EXECUTED on this door, not merely
    ' static-pinned: a delimiter-bearing and a numeric server return must
    ' both leave the pendingUpNext custody slot un-armed and the apiTask
    ' untouched. Pre-fix, the `= ""` probe admitted both shapes straight
    ' into the arm (the numeric one then raised the task-thread Type
    ' Mismatch the RT-091 law had just fenced around). Premise pins first:
    ' the fixtures are genuinely hostile, by execution (estate law 2026-11).
    ' (This call also seeds source/lib/Utilities.brs into the suite's
    ' dependency closure — the PhlixApp.test.brs precedent for door suites
    ' whose component begins calling the guard.)
    assertFalse(IsSafeContentId("abc/../../evil"), "fixture premise")
    assertFalse(IsSafeContentId(42), "fixture premise")
    g = GetGlobalAA()
    g.upNextItems = CreateObject("roArray", 2, true)
    g.upNextItems.Push({ id: "abc/../../evil" })
    g.upNextItems.Push({ id: 42 })
    g.pendingUpNext = invalid
    g.apiTask = {
        state: ""
        control: ""
        request: invalid
    }
    ev0 = {
        getData: function() as Integer
            return 0
        end function
    }
    OnUpNextItemSelected(ev0)
    assertEqual(g.pendingUpNext, invalid)
    assertEqual(g.apiTask.request, invalid)
    assertEqual(g.apiTask.control, "")
    ev1 = {
        getData: function() as Integer
            return 1
        end function
    }
    OnUpNextItemSelected(ev1)
    assertEqual(g.pendingUpNext, invalid)
    assertEqual(g.apiTask.request, invalid)
    assertEqual(g.apiTask.control, "")
    print "TestHomeUpNextMalformedIdNeverArms passed"
end sub

' [S-roku-44] ---- Home slot-rail machinery (pure-logic pins) ----

sub TestHomeSlotRailCycleSkipsEmptyRails()
    ' The carousel walks the slot order and lands on the next rail that
    ' actually has items; empty (invisible) rails are skipped, unknown focus
    ' zones never cycle, and a single-rail home has nowhere to go.
    g = GetGlobalAA()
    g.continueItems = []
    g.upNextItems = []
    g.mostWatchedItems = [{ id: "a" }]
    g.recentlyAddedItems = [{ id: "b" }, { id: "c" }]
    assertEqual(NextSlotRail("continue", true), "mostwatched")
    assertEqual(NextSlotRail("continue", false), "recentlyadded")
    assertEqual(NextSlotRail("recentlyadded", true), "mostwatched")
    assertEqual(NextSlotRail("mostwatched", false), "recentlyadded")
    assertEqual(NextSlotRail("library", true), "")

    g.mostWatchedItems = []
    g.recentlyAddedItems = []
    g.continueItems = [{ id: "x" }]
    assertEqual(NextSlotRail("continue", true), "")
    assertEqual(NextSlotRail("continue", false), "")
    print "TestHomeSlotRailCycleSkipsEmptyRails passed"
end sub

sub TestHomeShowSlotRailRetractsSiblings()
    ' Shared-slot law extended: claiming the row retracts EVERY sibling
    ' pair (the two XML rails plus the other code-built rail), reveals the
    ' pressed one, focuses it, and re-homes m.currentRail.
    g = GetGlobalAA()
    mk = function()
        node = { visible: true }
        node.SetFocus = sub(f as Object)
            m.focused = true
        end sub
        return node
    end function
    g.continueGrid = mk()
    g.continueLabel = { visible: true }
    g.upNextGrid = mk()
    g.upNextLabel = { visible: true }
    g.mostWatchedGrid = mk()
    g.mostWatchedLabel = { visible: false }
    g.recentlyAddedGrid = mk()
    g.recentlyAddedGrid.visible = false
    g.recentlyAddedLabel = { visible: false }

    ShowSlotRail("mostwatched")
    assertTrue(g.mostWatchedGrid.visible)
    assertTrue(g.mostWatchedLabel.visible)
    assertTrue(g.mostWatchedGrid.focused = true)
    assertEqual(g.currentRail, "mostwatched")
    assertEqual(g.continueGrid.visible, false)
    assertEqual(g.continueLabel.visible, false)
    assertEqual(g.upNextGrid.visible, false)
    assertEqual(g.recentlyAddedGrid.visible, false)
    print "TestHomeShowSlotRailRetractsSiblings passed"
end sub

sub TestHomeRailTileFieldsLiftNameOnce()
    ' RT-092 law mirror for the new rails: one TextOrEmpty lift feeds all
    ' three name fields (boxed/non-string renders "", never a raw crash),
    ' and the Type stamp keys each rail's own selection lookup.
    tile = RailTileFields({ name: "Dune" }, "mostwatched")
    assertEqual(tile.Title, "Dune")
    assertEqual(tile.accessibleLabel, "Dune")
    assertEqual(tile.ShortDescriptionLine1, "Dune")
    assertEqual(tile.Type, "mostwatched")

    tile2 = RailTileFields({ name: 42 }, "recentlyadded")
    assertEqual(tile2.Title, "")
    assertEqual(tile2.Type, "recentlyadded")
    print "TestHomeRailTileFieldsLiftNameOnce passed"
end sub

sub TestHomeDetailLaunchIdShapeGuard()
    ' ContentIdGuard family for the rail selection chains: only a shape-
    ' legal top-level id launches Detail; path-shaped/boxed/absent ids are
    ' refused to the empty string (the callers print and bail).
    assertEqual(DetailLaunchId({ id: "abc123_-45" }), "abc123_-45")
    assertEqual(DetailLaunchId({ id: "abc/../../evil" }), "")
    assertEqual(DetailLaunchId({ id: 42 }), "")
    assertEqual(DetailLaunchId({ id: invalid }), "")
    assertEqual(DetailLaunchId({}), "")
    assertEqual(DetailLaunchId(invalid), "")
    print "TestHomeDetailLaunchIdShapeGuard passed"
end sub

sub TestHomeRailLoadersNeverRefireWhileRunning()
    ' [S-roku-21] busy-guard law extended to the two new rails: with the
    ' rail task already running, a second boot kick or Retry press must not
    ' arm a second outstanding control="run"; an idle task arms exactly the
    ' typed op the ApiTask dispatcher forwards.
    g = GetGlobalAA()
    g.mostWatchedTask = { state: "run", control: "", request: invalid }
    LoadMostWatchedAsync()
    assertEqual(g.mostWatchedTask.request, invalid)
    assertEqual(g.mostWatchedTask.control, "")
    g.mostWatchedTask = { state: "", control: "", request: invalid }
    LoadMostWatchedAsync()
    assertEqual(g.mostWatchedTask.request.op, "getMostWatched")
    assertEqual(g.mostWatchedTask.control, "run")

    g.recentlyAddedTask = { state: "run", control: "", request: invalid }
    LoadRecentlyAddedAsync()
    assertEqual(g.recentlyAddedTask.request, invalid)
    g.recentlyAddedTask = { state: "", control: "", request: invalid }
    LoadRecentlyAddedAsync()
    assertEqual(g.recentlyAddedTask.request.op, "getRecentlyAdded")
    assertEqual(g.recentlyAddedTask.control, "run")
    print "TestHomeRailLoadersNeverRefireWhileRunning passed"
end sub

' [S-roku-44] The custody choke itself is pure-visible-state (no locale
' cache, no node fill), so it runs headless; the response-driven fills ride
' the device legs (roSGNode AddChild / LoadLocaleStrings._loaded function-
' object state are the two DOCUMENTED brs gaps named in
' run-headless-unit.mjs EXCLUDED_TESTS — same family as
' TestConcurrentStreamLimitTextSelectionLaw). Pinning the predicates here is
' what guards the CHECK32 exclusion law on the new rails.
sub TestHomeSlotCustodyPredicatesStayExclusive()
    g = GetGlobalAA()
    g.continueGrid = { visible: true }
    g.upNextGrid = { visible: false }
    g.mostWatchedGrid = { visible: false }
    g.recentlyAddedGrid = { visible: false }
    assertTrue(ContinueRailVisible())
    assertTrue(SlotRailIsVisible("continue"))
    assertEqual(SlotRailIsVisible("upnext"), false)
    assertEqual(SlotRailIsVisible("mostwatched"), false)
    assertEqual(SlotRailIsVisible("recentlyadded"), false)
    ' an un-built rail node (invalid grid) is never "visible"
    g.recentlyAddedGrid = invalid
    assertEqual(SlotRailIsVisible("recentlyadded"), false)

    g.currentRail = "mostwatched"
    assertTrue(IsSlotRailFocus())
    g.currentRail = "recentlyadded"
    assertTrue(IsSlotRailFocus())
    g.currentRail = "continue"
    assertTrue(IsSlotRailFocus())
    g.currentRail = "upnext"
    assertTrue(IsSlotRailFocus())
    g.currentRail = "library"
    assertEqual(IsSlotRailFocus(), false)
    g.currentRail = "search"
    assertEqual(IsSlotRailFocus(), false)
    print "TestHomeSlotCustodyPredicatesStayExclusive passed"
end sub

' [S-roku-44 fix1 review r1 MAJOR] The shared-slot exclusion now holds in
' the old->new direction too: the pre-existing continue/upNext reveal paths
' retract EVERY other slot member through HideSlotRailSiblings (the fix that
' stops a late continue from stacking over a visible global rail). This pins
' the retract-all semantics, the invalid-node safety, and that the named
' rail's own pair survives. (Handler wiring: continue keeps its pinned
' upNext-pair literals, so the double retract is idempotent by construction.)
sub TestHomeHideSlotRailSiblingsCoversFullOrder()
    g = GetGlobalAA()
    g.continueGrid = { visible: true }
    g.continueLabel = { visible: true }
    g.upNextGrid = { visible: true }
    g.upNextLabel = { visible: true }
    g.mostWatchedGrid = { visible: true }
    g.mostWatchedLabel = { visible: true }
    g.recentlyAddedGrid = { visible: true }
    g.recentlyAddedLabel = { visible: true }

    ' continue claims: all three sibling pairs retract, own pair stands.
    HideSlotRailSiblings("continue")
    assertTrue(g.continueGrid.visible)
    assertTrue(g.continueLabel.visible)
    assertEqual(g.upNextGrid.visible, false)
    assertEqual(g.upNextLabel.visible, false)
    assertEqual(g.mostWatchedGrid.visible, false)
    assertEqual(g.mostWatchedLabel.visible, false)
    assertEqual(g.recentlyAddedGrid.visible, false)
    assertEqual(g.recentlyAddedLabel.visible, false)

    ' upnext claims next: continue's pair retracts too (second priority
    ' outranks only continue, and the new globals step aside).
    g.upNextGrid.visible = true
    g.upNextLabel.visible = true
    g.continueGrid.visible = true
    g.continueLabel.visible = true
    HideSlotRailSiblings("upnext")
    assertEqual(g.continueGrid.visible, false)
    assertEqual(g.continueLabel.visible, false)
    ' the named rail's own pair is untouched by the retract
    assertTrue(g.upNextGrid.visible)
    assertTrue(g.upNextLabel.visible)
    assertEqual(g.mostWatchedGrid.visible, false)
    assertEqual(g.recentlyAddedGrid.visible, false)

    ' Never-built rails (invalid nodes) retract safely, and the named
    ' rail's own pair still survives an all-siblings retract.
    g.mostWatchedGrid = invalid
    g.mostWatchedLabel = invalid
    g.recentlyAddedGrid.visible = true
    g.recentlyAddedLabel.visible = true
    g.upNextGrid.visible = true
    g.continueGrid.visible = true
    HideSlotRailSiblings("recentlyadded")
    assertEqual(g.continueGrid.visible, false)
    assertEqual(g.upNextGrid.visible, false)
    assertTrue(g.recentlyAddedGrid.visible)
    assertTrue(g.recentlyAddedLabel.visible)
    print "TestHomeHideSlotRailSiblingsCoversFullOrder passed"
end sub
