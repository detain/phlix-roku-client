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

' [S-roku-059 phlix-roku-068] ---- Continue-Watching dismissal (pure legs) ----
' The two judges behind the (*)-key chain are pure and run here; the dialog
' itself (ShowErrorDialog writes a Dialog node onto m.top) and the DELETE's
' node half (ContentNode GetChild/RemoveChild) ride the DOCUMENTED brs gaps
' named in run-headless-unit.mjs EXCLUDED_TESTS, exactly like the
' response-driven rail fills above. What IS pinned is the law those device
' sinks rest on: which row the menu may be about, which copy a failure
' speaks, and that a dropped row leaves the array and the selection stamp in
' step.

sub TestHomeContinueDismissTargetJudgesRowShape()
    ' A well-shaped row yields {index, itemId, name}; every hostile shape
    ' yields invalid so the caller leaves the key INERT rather than arming a
    ' DELETE the transport choke would refuse anyway (RT-093's producer-gate
    ' law — the scene judges before the task does).
    items = [{ media_item_id: "abc123_-45", name: "Dune" }]
    t = ContinueDismissTarget(items, 0)
    assertTrue(t <> invalid, "a shape-legal row is dismissable")
    assertEqual(t.index, 0)
    assertEqual(t.itemId, "abc123_-45")
    assertEqual(t.name, "Dune")

    ' A boxed name crosses the same RT-092 lift the rail's own builders use:
    ' data, never a crash, and never the raw box.
    boxed = [{ media_item_id: "mm9", name: 42 }]
    tb = ContinueDismissTarget(boxed, 0)
    assertTrue(tb <> invalid)
    assertEqual(tb.name, "")

    ' Out-of-range on both sides, a missing row, an absent id, a path-shaped
    ' id and a null id all refuse.
    assertEqual(ContinueDismissTarget(items, 1), invalid)
    assertEqual(ContinueDismissTarget(items, -1), invalid)
    assertEqual(ContinueDismissTarget(invalid, 0), invalid)
    assertEqual(ContinueDismissTarget([], 0), invalid)
    assertEqual(ContinueDismissTarget([{ media_item_id: "abc/../../evil" }], 0), invalid)
    assertEqual(ContinueDismissTarget([{ media_item_id: 42 }], 0), invalid)
    assertEqual(ContinueDismissTarget([{ media_item_id: invalid }], 0), invalid)
    assertEqual(ContinueDismissTarget([{}], 0), invalid)
    hole = CreateObject("roArray", 2, true)
    hole.Push(invalid)
    assertEqual(ContinueDismissTarget(hole, 0), invalid)
    print "TestHomeContinueDismissTargetJudgesRowShape passed"
end sub

sub TestHomeContinueDismissSpeaksSessionArms()
    ' An ANSWERED 401/403 is a verdict on the session and rides the catalog's
    ' unauthorized line; a 5xx, a transport bucket, and the task's own shape
    ' refusal (which never sent HTTP, so `status` is ABSENT by the S-roku-56
    ' law) all keep the row on the shelf and speak home_remove_failed.
    assertTrue(ContinueDismissSpeaksSession({ ok: false, status: 401 }))
    assertTrue(ContinueDismissSpeaksSession({ ok: false, status: 403 }))
    assertEqual(ContinueDismissSpeaksSession({ ok: false, status: 500 }), false)
    assertEqual(ContinueDismissSpeaksSession({ ok: false, status: 0 }), false)
    ' no status key at all: the probe must not raise, and absence is false.
    assertEqual(ContinueDismissSpeaksSession({ ok: false }), false)
    assertEqual(ContinueDismissSpeaksSession({ ok: false, error: "http_401" }), false)
    assertEqual(ContinueDismissSpeaksSession(invalid), false)
    ' A boxed/typed foreign value is refused, not compared (the non-primitive
    ' compare class DetailScene's probe documented).
    assertEqual(ContinueDismissSpeaksSession("401"), false)
    print "TestHomeContinueDismissSpeaksSessionArms passed"
end sub

sub seedDismissRail(g)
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
    g.mostWatchedLabel = { visible: true }
    g.recentlyAddedGrid = mk()
    g.recentlyAddedLabel = { visible: true }
    g.libraryGrid = mk()
    g.upNextItems = []
    g.mostWatchedItems = []
    g.recentlyAddedItems = []
    ' The node half is a documented brs gap (ContentNode child APIs); the
    ' array half is what the handlers index, so it stands in for the pair.
    g.continueContent = invalid
    g.continueItems = CreateObject("roArray", 3, true)
    g.continueItems.Push({ media_item_id: "one" })
    g.continueItems.Push({ media_item_id: "two" })
    g.continueItems.Push({ media_item_id: "three" })
    g.continueFocusIndex = 1
    g.currentRail = "continue"
end sub

sub TestHomeDropContinueRowKeepsStampAligned()
    ' A middle drop leaves the survivors in order AND moves the selection
    ' stamp onto whatever slid into that cell, so the next (*) press is about
    ' the row the remote is actually standing on.
    g = GetGlobalAA()
    seedDismissRail(g)
    DropContinueRow(1)
    assertEqual(g.continueItems.Count(), 2)
    assertEqual(g.continueItems[0].media_item_id, "one")
    assertEqual(g.continueItems[1].media_item_id, "three")
    assertEqual(g.continueFocusIndex, 1)
    ' The rail still has rows: it must NOT retract.
    assertTrue(g.continueGrid.visible)
    assertTrue(g.continueLabel.visible)

    ' The LAST row clamps instead of stamping past the end — an index equal
    ' to the count would make the next Options press inert.
    seedDismissRail(g)
    DropContinueRow(2)
    assertEqual(g.continueItems.Count(), 2)
    assertEqual(g.continueFocusIndex, 1)

    ' An out-of-range drop touches nothing.
    seedDismissRail(g)
    DropContinueRow(9)
    assertEqual(g.continueItems.Count(), 3)
    assertEqual(g.continueFocusIndex, 1)
    DropContinueRow(-1)
    assertEqual(g.continueItems.Count(), 3)
    print "TestHomeDropContinueRowKeepsStampAligned passed"
end sub

sub TestHomeDropContinueRowToEmptyRetractsRailIntoSlot()
    ' The honest-empty state is the rail's XML default (hidden), and the
    ' shared top slot goes to the next populated rail — the same exclusion
    ' OnContinueWatchingResponse enforces in the other direction.
    g = GetGlobalAA()
    seedDismissRail(g)
    g.upNextItems = [{ id: "u1" }]
    DropContinueRow(0)
    assertEqual(g.continueItems.Count(), 2)
    assertTrue(g.continueGrid.visible)
    DropContinueRow(1)
    assertEqual(g.continueItems.Count(), 1)
    DropContinueRow(0)
    assertEqual(g.continueItems.Count(), 0)
    assertEqual(g.continueGrid.visible, false)
    assertEqual(g.continueLabel.visible, false)
    ' Up Next is the next populated rail: it claims the slot and the focus.
    assertTrue(g.upNextGrid.visible)
    assertTrue(g.upNextLabel.visible)
    assertEqual(g.continueFocusIndex, -1)
    assertEqual(g.currentRail, "upnext")

    ' A home with no other populated rail falls through to Libraries rather
    ' than stranding focus on the hidden grid.
    seedDismissRail(g)
    DropContinueRow(2)
    DropContinueRow(1)
    DropContinueRow(0)
    assertEqual(g.continueItems.Count(), 0)
    assertEqual(g.currentRail, "library")
    assertTrue(g.libraryGrid.focused = true)
    print "TestHomeDropContinueRowToEmptyRetractsRailIntoSlot passed"
end sub

sub TestHomeContinueDismissCustodyArmsOnlyTheVerb()
    ' The dialog's answer is the ONLY producer of a DELETE: button 0 arms the
    ' serialized task, Cancel (1), a foreign index and a cleared custody slot
    ' all arm nothing, and a task already running refuses instead of stacking
    ' a second control="run" (CHECK11's busy guard on this scene's one task).
    g = GetGlobalAA()
    g.dismissChoice = invalid
    g.pendingDismiss = invalid
    g.apiTask = { state: "", control: "", request: invalid }

    ' no custody standing: nothing happens even on the verb index
    OnContinueDismissChoice(0)
    assertEqual(g.pendingDismiss, invalid)
    assertEqual(g.apiTask.control, "")

    g.dismissChoice = { index: 1, itemId: "two", name: "Two" }
    OnContinueDismissChoice(1)
    assertEqual(g.pendingDismiss, invalid)
    assertEqual(g.apiTask.control, "")
    assertEqual(g.dismissChoice, invalid, "the slot clears on every exit")

    g.dismissChoice = { index: 1, itemId: "two", name: "Two" }
    OnContinueDismissChoice(7)
    assertEqual(g.pendingDismiss, invalid)

    ' the verb, with the door free: armed DELETE on the single task
    g.dismissChoice = { index: 1, itemId: "two", name: "Two" }
    OnContinueDismissChoice(0)
    assertTrue(g.pendingDismiss <> invalid)
    assertEqual(g.pendingDismiss.itemId, "two")
    assertEqual(g.apiTask.request.op, "markUnwatched")
    assertEqual(g.apiTask.request.itemId, "two")
    assertEqual(g.apiTask.control, "run")

    ' the verb, with a resume chain in flight: refused, never stacked
    g.dismissChoice = { index: 0, itemId: "one", name: "One" }
    g.pendingDismiss = invalid
    g.apiTask = { state: "run", control: "", request: invalid }
    OnContinueDismissChoice(0)
    assertEqual(g.pendingDismiss, invalid)
    assertEqual(g.apiTask.request, invalid)
    assertEqual(g.apiTask.control, "")
    print "TestHomeContinueDismissCustodyArmsOnlyTheVerb passed"
end sub

sub TestHomeContinueDismissOutcomeJudgesEveryAnswer()
    ' What an answer MEANS, decided without a toast, a Translate or a node -
    ' the three device-only sinks (GetToastManager lives in a per-component
    ' include the door does not carry; Translate rides the LoadLocaleStrings
    ' function-object gap; DropContinueRow's ContentNode half is the third)
    ' stay on the device leg, and the release of m.pendingDismiss that every
    ' arm performs is the one line they all share, so it is pinned here as
    ' the handler's shape: outcome first, then sinks, and "" answers nothing.
    armed = { index: 1, itemId: "two", name: "Two" }
    assertEqual(ContinueDismissOutcome({ ok: true, data: { message: "ok" } }, armed), "drop")
    assertEqual(ContinueDismissOutcome({ ok: false, status: 401 }, armed), "session")
    assertEqual(ContinueDismissOutcome({ ok: false, status: 403 }, armed), "session")
    assertEqual(ContinueDismissOutcome({ ok: false, status: 500, error: "http_500" }, armed), "failed")
    ' the task's own shape refusal never sent HTTP: no status key at all
    assertEqual(ContinueDismissOutcome({ ok: false, error: "invalid_content_id" }, armed), "failed")
    ' a frame that is not an envelope cannot abort the render thread
    assertEqual(ContinueDismissOutcome(invalid, armed), "failed")
    assertEqual(ContinueDismissOutcome("http_500", armed), "failed")
    assertEqual(ContinueDismissOutcome(42, armed), "failed")
    ' nothing owed: a replayed or late answer for a dismissal nobody armed
    ' must not move the rail a second time
    assertEqual(ContinueDismissOutcome({ ok: true }, invalid), "")
    assertEqual(ContinueDismissOutcome({ ok: false, status: 401 }, invalid), "")
    assertEqual(ContinueDismissOutcome(invalid, invalid), "")
    print "TestHomeContinueDismissOutcomeJudgesEveryAnswer passed"
end sub

' ===============================================================
' S-roku-075 phlix-roku-087 [Low] - the focus-zone bookkeeping
' (m.currentRail / m.headerCol) goes stale when RSG spatial
' search moves focus without any key handler running. The cure
' is the focusedChild observer in Init plus the two leaves
' below: DeepestFocusedNode (the chain walk) and ZoneStampForId
' (the pure id->zone judgment, the repo's anti-stale-cache
' stance read off the tree). components/HomeScene.brs rides the
' EXTRA_SOURCES door, so all three execute here.
' ===============================================================

sub TestHomeZoneStampReadsEveryTrackedIdFromTheTree()
    ' Every id the XML ships or BuildSlotRail mints answers its zone, and a
    ' header button restamps BOTH halves the key walk writes together.
    stamp = ZoneStampForId({ id: "continueGrid" })
    assertEqual(stamp.rail, "continue")
    assertEqual(stamp.headerCol, invalid)
    stamp = ZoneStampForId({ id: "upNextGrid" })
    assertEqual(stamp.rail, "upnext")
    stamp = ZoneStampForId({ id: "mostWatchedGrid" })
    assertEqual(stamp.rail, "mostwatched")
    stamp = ZoneStampForId({ id: "recentlyAddedGrid" })
    assertEqual(stamp.rail, "recentlyadded")
    stamp = ZoneStampForId({ id: "libraryGrid" })
    assertEqual(stamp.rail, "library")
    stamp = ZoneStampForId({ id: "searchButton" })
    assertEqual(stamp.rail, "search")
    assertEqual(stamp.headerCol, "search")
    stamp = ZoneStampForId({ id: "settingsButton" })
    assertEqual(stamp.rail, "search")
    assertEqual(stamp.headerCol, "settings")
    stamp = ZoneStampForId({ id: "tvButton" })
    assertEqual(stamp.headerCol, "tv")
    stamp = ZoneStampForId({ id: "adminButton" })
    assertEqual(stamp.headerCol, "admin")
    print "TestHomeZoneStampReadsEveryTrackedIdFromTheTree passed"
end sub

sub TestHomeZoneStampRefusesIdsOutsideItsVocabulary()
    ' The caches describe the header and the rails only: a cursor on the
    ' retry button, a dialog or a pushed child scene must answer invalid so
    ' the sink never writes a lie. invalid in, invalid out.
    assertEqual(ZoneStampForId({ id: "retryButton" }), invalid)
    assertEqual(ZoneStampForId({ id: "" }), invalid)
    assertEqual(ZoneStampForId({}), invalid)
    assertEqual(ZoneStampForId(invalid), invalid)
    print "TestHomeZoneStampRefusesIdsOutsideItsVocabulary passed"
end sub

sub TestHomeDeepestFocusedNodeWalksToTheLeaf()
    ' The Scene's focusedChild names its DIRECT child in the chain - the
    ' header Rectangle when a header button holds focus - so the leaf is two
    ' hops down. A grid holds focus itself and answers no deeper child, so it
    ' is the leaf at one hop. invalid (the boot state) stays invalid. The
    ' verdict is read off .id (brs refuses object-vs-object comparison, and
    ' every real focusable in this vocabulary carries an id).
    leaf = { id: "settingsButton" }
    rect = { focusedChild: leaf }
    assertEqual(DeepestFocusedNode(rect).id, "settingsButton")
    grid = { id: "continueGrid" }
    assertEqual(DeepestFocusedNode(grid).id, "continueGrid")
    assertEqual(DeepestFocusedNode(invalid), invalid)
    ' A pathological self-reference must BAIL, not spin: the cap returns the
    ' node it stands on.
    loop = { id: "loop", focusedChild: invalid }
    loop.focusedChild = loop
    assertEqual(DeepestFocusedNode(loop).id, "loop")
    print "TestHomeDeepestFocusedNodeWalksToTheLeaf passed"
end sub

sub TestHomeTopFocusedChildRestampsBothCaches()
    ' The sink itself: focus lands on a header button through the platform's
    ' own spatial search (no OnKeyEvent ran), and both caches follow. The
    ' stale pair is the premise: currentRail says continue, headerCol says
    ' search, and reality is the Settings button under the Rectangle.
    g = GetGlobalAA()
    g.top = { focusedChild: { focusedChild: { id: "settingsButton" } } }
    g.currentRail = "continue"
    g.headerCol = "search"
    OnTopFocusedChild(invalid)
    assertEqual(g.currentRail, "search")
    assertEqual(g.headerCol, "settings")

    ' A rail cursor restamps currentRail and leaves headerCol untouched -
    ' the header column is not a rail fact.
    g.top = { focusedChild: { id: "libraryGrid" } }
    g.headerCol = "favorites"
    OnTopFocusedChild(invalid)
    assertEqual(g.currentRail, "library")
    assertEqual(g.headerCol, "favorites")

    ' An unknown cursor writes nothing at all.
    g.top = { focusedChild: { id: "retryButton" } }
    g.currentRail = "upnext"
    OnTopFocusedChild(invalid)
    assertEqual(g.currentRail, "upnext")

    ' The boot state (focusedChild invalid) also writes nothing: the caches
    ' keep their Init values instead of inheriting a phantom zone.
    g.top = { focusedChild: invalid }
    g.currentRail = "library"
    OnTopFocusedChild(invalid)
    assertEqual(g.currentRail, "library")
    print "TestHomeTopFocusedChildRestampsBothCaches passed"
end sub
