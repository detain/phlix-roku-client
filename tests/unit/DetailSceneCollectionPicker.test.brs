' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/DetailSceneCollectionPicker.test.brs

' ===========================================
' [S-roku-37 r1] Collection picker law - unit tests
'
' Review phlix-roku-041 round 1 (MAJOR): the picker's membership question
' ("does this collection already hold this item?") has NO answer on the
' GET /collections list wire — the server maps Collection::toArray(), rows
' of {id, name, library_id, smart_playlist_id, parent_id, sort_order,
' is_smart, created_at, updated_at, created_by} with no items key. r0
' asked a col.items-bearing row and could never hear yes, so remove mode,
' the remove title and RemoveItemFromCollection were unreachable on device
' while prose claimed them live. The cure is the detail route: bounded
' sequential GET /collections/{id} probes whose raw item rows (top-level
' id, the CollectionScene CARDINAL LANDMINE shape) fill a membership map,
' and every law the scene consumes lives in a PURE function so it is
' mechanically pinned here. The handlers read m.* state and cannot run in
' the headless interpreter (no scene), so these are the law table the
' handlers are written against; CollectionHoldsItem is the one-line
' m.membership read of CollectionKnownMembership and is pinned via it.
'
' WIRE-TRUTH FIXTURES: list rows below carry exactly the toArray keys
' (no items) - the r0-regression pin is TestCollectionPickerWireTruth.
' ===========================================

function PickerWireRow(id as String, name as String) as Object
    return { id: id, name: name, library_id: "7", smart_playlist_id: invalid, parent_id: invalid, sort_order: 0, is_smart: false, created_at: "2026-01-01 00:00:00", updated_at: "2026-01-01 00:00:00", created_by: "user-1" }
end function

sub TestCollectionPickerWireTruth()
    ' The MAJOR regression, mechanically: a WIRE-TRUTH list row (no items
    ' key, per server toArray) must still be a usable picker row, and the
    ' only membership source is the map. A row that carries items anyway
    ' changes NOTHING on an empty map - the dead col.items law must stay
    ' dead.
    clean = PickerWireRow("abc123", "Watch later")
    assertEqual(CollectionRowUsable(clean), true, "toArray-shaped row is usable")
    assertEqual(CollectionRowId(clean), "abc123", "raw id is the row's own")
    assertEqual(CollectionKnownMembership(clean, {}), false, "no map entry = unknown = not-held")

    legacy = PickerWireRow("abc123", "Watch later")
    legacy.AddReplace("items", [{ id: "movie-9" }])
    assertEqual(CollectionPickerModeFor([legacy], {}), "add", "an items key on a LIST row is dead data - empty map means add")
    assertEqual(CollectionKnownMembership(legacy, {}), false, "items key never consults membership")
    print "TestCollectionPickerWireTruth passed"
end sub

sub TestCollectionRowIdShapeLaw()
    ' Non-associative rows, absent ids, boxed numbers and wire-refused
    ' strings all resolve to "" (no row); only a clean String id comes
    ' back RAW (untrimmed) - the caller trims at the key boundary.
    assertEqual(CollectionRowId("abc"), "", "a bare string is not a row")
    assertEqual(CollectionRowId({ name: "no id here" }), "", "missing id key")
    assertEqual(CollectionRowId({ id: 5 }), "", "boxed-number id is not a String")
    assertEqual(CollectionRowId({ id: invalid }), "", "explicit-null id")
    assertEqual(CollectionRowId({ id: "a b" }), "", "interior space fails the content-id shape law")
    assertEqual(CollectionRowId({ id: "  " }), "", "whitespace-only trims to empty")
    assertEqual(CollectionRowId({ id: "abc123_-X" }), "abc123_-X", "the safe alphabet passes")
    assertEqual(CollectionRowId({ id: " abc123 " }), " abc123 ", "raw value returned; the TRIM happens at CollectionRowKey")
    print "TestCollectionRowIdShapeLaw passed"
end sub

sub TestCollectionRowKeyTrims()
    ' Map-key law: every read/write of the membership map keys on the
    ' TRIMMED id, matching the IsSafeContentId contract the requests ride.
    assertEqual(CollectionRowKey({ id: " abc123 " }), "abc123", "key is trimmed")
    assertEqual(CollectionRowKey({ id: 5 }), "", "unusable row keys as empty")
    assertEqual(CollectionRowKey(PickerWireRow("  x9  ", "n")), "x9", "wire-shaped row trims")
    print "TestCollectionRowKeyTrims passed"
end sub

sub TestCollectionDetailRowsHoldsItem()
    ' THE membership question, answered on the DETAIL wire shape (raw DB
    ' rows, top-level String id - the CARDINAL LANDMINE shape Collection
    ' Scene normalizes). Both ends must resolve, and junk must never
    ' match: a boxed-number id is not the String id under TextOrEmpty,
    ' rows without an id are skipped, and only a real roArray is data.
    items = [{ id: "abc", name: "Hell", type: "movie" }, { id: "def", name: "Forever", type: "movie" }]
    assertEqual(CollectionDetailRowsHoldsItem(items, "abc"), true, "head row matches")
    assertEqual(CollectionDetailRowsHoldsItem(items, "def"), true, "tail row matches")
    assertEqual(CollectionDetailRowsHoldsItem(items, "xyz"), false, "absent item is honestly false")
    assertEqual(CollectionDetailRowsHoldsItem([], "abc"), false, "empty collection holds nothing")
    assertEqual(CollectionDetailRowsHoldsItem(invalid, "abc"), false, "absent items payload")
    assertEqual(CollectionDetailRowsHoldsItem({ id: "abc" }, "abc"), false, "a bare AA is not the raw-row array")
    assertEqual(CollectionDetailRowsHoldsItem(["just-a-string", { name: "no id" }], "abc"), false, "non-AA entries and id-less rows skip")
    assertEqual(CollectionDetailRowsHoldsItem([{ id: 5 }], "5"), false, "boxed-number id never equals the String query")
    assertEqual(CollectionDetailRowsHoldsItem([{ id: invalid }], "abc"), false, "explicit-null id row skips")
    print "TestCollectionDetailRowsHoldsItem passed"
end sub

sub TestCollectionKnownMembership()
    ' The map is the single source of truth: true means held, false means
    ' known-not-held, ABSENT means unknown - and unknown is never a yes
    ' (add mode keeps it as a candidate, remove mode never lists it).
    held = PickerWireRow("c1", "Held")
    free = PickerWireRow("c2", "Free")
    ghost = PickerWireRow("c3", "Unknown")
    map = { c1: true, c2: false }
    assertEqual(CollectionKnownMembership(held, map), true, "true entry is known-held")
    assertEqual(CollectionKnownMembership(free, map), false, "false entry is known-not-held")
    assertEqual(CollectionKnownMembership(ghost, map), false, "absent entry degrades honestly to not-held")
    assertEqual(CollectionKnownMembership(held, invalid), false, "no map at all = nothing known")
    assertEqual(CollectionKnownMembership({ id: "a b" }, { "a b": true }), false, "an unusable row cannot be membership-true under any map")
    print "TestCollectionKnownMembership passed"
end sub

sub TestCollectionPickerModeFor()
    ' Mode is computed from the row set + map on EVERY open: any known
    ' holder flips the picker to remove; unknowns and not-holders do not.
    a = PickerWireRow("a1", "A")
    b = PickerWireRow("b2", "B")
    rows = [a, b]
    assertEqual(CollectionPickerModeFor(rows, {}), "add", "empty map = add mode")
    assertEqual(CollectionPickerModeFor(rows, { b2: true }), "remove", "one known holder flips to remove")
    assertEqual(CollectionPickerModeFor(rows, { a1: false, b2: false }), "add", "all known-not-held = add mode")
    assertEqual(CollectionPickerModeFor(rows, { a1: false }), "add", "partial map, no yes = add mode")
    assertEqual(CollectionPickerModeFor(invalid, { x: true }), "add", "garbage rows default to add")
    print "TestCollectionPickerModeFor passed"
end sub

sub TestCollectionPickerRowsFor()
    ' Remove mode lists ONLY the known holders; add mode lists every
    ' usable row (unknowns stay add candidates - the honest degradation
    ' when a detail probe failed). Row identity is by id, never position.
    a = PickerWireRow("a1", "A")
    b = PickerWireRow("b2", "B")
    c = PickerWireRow("c3", "C")
    rows = [a, b, c]

    removeList = CollectionPickerRowsFor(rows, { a1: true, c3: true }, "remove")
    assertEqual(removeList.Count(), 2, "remove mode keeps exactly the known holders")
    assertEqual(CollectionRowKey(removeList[0]), "a1", "first survivor")
    assertEqual(CollectionRowKey(removeList[1]), "c3", "second survivor - b2 (unknown) never rides remove")

    addList = CollectionPickerRowsFor(rows, { a1: true, c3: true }, "add")
    assertEqual(addList.Count(), 3, "add mode keeps every usable row")

    assertEqual(CollectionPickerRowsFor(invalid, {}, "add").Count(), 0, "garbage in = empty list out")
    print "TestCollectionPickerRowsFor passed"
end sub

sub TestPickerSelectedRowId()
    ' Index-resolved selection: bounds-guarded, then the TRIMMED usable
    ' id - an empty string is the handler's prompt for the honest
    ' no-id dialog, so a poisoned row must resolve empty, never crash.
    rows = [PickerWireRow(" r1 ", "R"), PickerWireRow("x-9", "X")]
    assertEqual(PickerSelectedRowId(rows, -1), "", "below the head is nothing")
    assertEqual(PickerSelectedRowId(rows, 2), "", "at-or-past the tail is nothing")
    assertEqual(PickerSelectedRowId(rows, 0), "r1", "leading/trailing whitespace is NOT part of the id")
    assertEqual(PickerSelectedRowId(rows, 1), "x-9", "clean id round-trips")
    assertEqual(PickerSelectedRowId([PickerWireRow("a b", "Bad")], 0), "", "unsafe id resolves empty for the no-id dialog")
    assertEqual(PickerSelectedRowId(invalid, 0), "", "garbage list resolves empty")
    print "TestPickerSelectedRowId passed"
end sub

sub TestCollectionPickerExitStop()
    ' Focus-stop law on close: the strip button only when it is on screen
    ' (it is invisible without user_data), else the bare scene. The state
    ' machine may never name a stop that cannot hold focus.
    assertEqual(CollectionPickerExitStop(true), "collection", "visible button is the exit stop")
    assertEqual(CollectionPickerExitStop(false), "none", "no button: the scene itself holds focus")
    print "TestCollectionPickerExitStop passed"
end sub

' [r1 fix] Dependency-seeding law: the headless runner builds each suite's
' program as the closure of symbols named IN THE TEST FILE (extras ride
' verbatim, but their own references are not walked). The picker's id and
' shape laws are built on the two Utilities.brs predicates below, so naming
' them here pins those laws AND seeds the module every other test needs.
sub TestPickerDepsSanity()
    ' IsSafeContentId: [0-9A-Za-z_-] after Trim; non-String, inner-space,
    ' and whitespace-only ids all fail the shape law.
    assertTrue(IsSafeContentId("abc123_-X"))
    assertTrue(IsSafeContentId("3f2504e0-4f89-11d3-9a0c-0305e4b66334"))
    assertFalse(IsSafeContentId("a b"))
    assertFalse(IsSafeContentId("  "))
    assertFalse(IsSafeContentId(5))
    assertFalse(IsSafeContentId(invalid))
    ' TextOrEmpty lifts only String/roString; everything else is "".
    assertEqual(TextOrEmpty("abc"), "abc")
    assertEqual(TextOrEmpty(invalid), "")
    assertEqual(TextOrEmpty(5), "")
    print "TestPickerDepsSanity passed"
end sub

sub TestCollectionMutationMapVerdict()
    ' After a SUCCESSFUL mutation the map is updated with the operation's
    ' verdict - add writes true, remove writes false, and any other op
    ' writes NOTHING (the empty token = leave the map alone). Failure
    ' never calls this with ok; there is no optimistic flip to revert.
    ' [r1] String-token law (see product docblock): roBoolean returns from
    ' `as Object` fns compare unequal against literals on brs, so the whole
    ' three-state verdict rides plain Strings - identical on device.
    assertEqual(CollectionMutationMapVerdict("addToCollection"), "true", "add lands as held")
    assertEqual(CollectionMutationMapVerdict("removeFromCollection"), "false", "remove lands as not-held")
    assertEqual(CollectionMutationMapVerdict("favorite"), "", "foreign op has no collection verdict")
    assertEqual(CollectionMutationMapVerdict(invalid), "", "absent op has no collection verdict")
    print "TestCollectionMutationMapVerdict passed"
end sub

' ===============================================================
' [S-roku-37 r2 fix2] Item-identity law for the membership cache.
' The map answers "does THIS item live in THAT collection", but a
' deep-linked DetailScene node is REUSED across items (PhlixApp
' PushScreen + LoadItem never re-runs Init), so the map must carry
' the id of the item it was built for — otherwise item B silently
' inherits item A's truth and a REMOVE can fire on a collection B
' was never in. Pins both limbs: the reuse-switch reload law and
' the drifted-mutation write refusal.
' ===============================================================

sub TestCollectionCacheOwnedByItem()
    assertEqual(CollectionCacheOwnedByItem("x", "x"), true, "own item owns the map")
    assertEqual(CollectionCacheOwnedByItem("x", "y"), false, "a switched item is not the owner")
    assertEqual(CollectionCacheOwnedByItem("", "x"), false, "never stamped = never owned")
    assertEqual(CollectionCacheOwnedByItem("x", ""), false, "no item on screen = no owner to match")
    print "TestCollectionCacheOwnedByItem passed"
end sub

sub TestCollectionMembershipFresh()
    assertEqual(CollectionMembershipFresh(true, "x", "x"), true, "loaded AND owned = fresh")
    assertEqual(CollectionMembershipFresh(true, "x", "y"), false, "reuse-switch: loaded for A cannot serve B")
    assertEqual(CollectionMembershipFresh(false, "x", "x"), false, "chain not finished = not fresh")
    assertEqual(CollectionMembershipFresh(true, "", "x"), false, "unstamped map is never fresh")
    print "TestCollectionMembershipFresh passed"
end sub

sub TestCollectionMembershipMapForItemReuseSwitch()
    ' THE scenario pin: map A (item 'a' held c1) must read EMPTY for item
    ' 'b' — every row degrades to honest unknown (add candidate) and the
    ' previous item's truth can never flip B's mode to remove.
    mapA = { c1: true }
    rowA = PickerWireRow("c1", "Mine")
    rows = [rowA]

    staleMap = CollectionMembershipMapForItem(true, "a", "b", mapA)
    assertEqual(CollectionKnownMembership(rowA, staleMap), false, "stale map speaks nothing to the new item")
    assertEqual(CollectionPickerModeFor(rows, staleMap), "add", "previous item's hold cannot force remove mode")

    ownMap = CollectionMembershipMapForItem(true, "a", "a", mapA)
    assertEqual(CollectionKnownMembership(rowA, ownMap), true, "owner reads the real map")
    assertEqual(CollectionPickerModeFor(rows, ownMap), "remove", "same item still gets its true remove mode")

    ' Drifted load flag and absent stamp both degrade the same way.
    assertEqual(CollectionPickerModeFor(rows, CollectionMembershipMapForItem(false, "a", "a", mapA)), "add", "unfinished chain reads empty")
    print "TestCollectionMembershipMapForItemReuseSwitch passed"
end sub

sub TestCollectionMutationWriteVerdict()
    ' [S-roku-37 r3 fix] FOUR arms now: the write must match the SCREEN item
    ' (drift) AND the MAP OWNER (ownership) - the r4 MAJOR scenario was a
    ' mutation answer for B landing in A's map while both ids equalled B on
    ' screen. Owner stamp empty/absent = never-owned map = no write.
    mutAdd = { op: "addToCollection", collectionId: "c1", itemId: "a" }
    assertEqual(CollectionMutationWriteVerdict(mutAdd, true, "a", "a"), "true", "owner's add lands")
    assertEqual(CollectionMutationWriteVerdict(mutAdd, true, "b", "a"), "", "drifted item: the answer is not this item's")
    assertEqual(CollectionMutationWriteVerdict(mutAdd, true, "a", "b"), "", "map owned by another item never takes the write")
    assertEqual(CollectionMutationWriteVerdict({ op: "addToCollection", collectionId: "c1", itemId: "z" }, true, "a", "a"), "", "owner screen match cannot mask a drifted answer stamp")
    assertEqual(CollectionMutationWriteVerdict(mutAdd, true, "a", ""), "", "unstamped owner = no write")
    assertEqual(CollectionMutationWriteVerdict(mutAdd, true, "a", invalid), "", "absent owner stamp = no write")
    assertEqual(CollectionMutationWriteVerdict(mutAdd, false, "a", "a"), "", "failure never writes")
    assertEqual(CollectionMutationWriteVerdict(invalid, true, "a", "a"), "", "absent stamp never writes")
    mutNoId = { op: "addToCollection", collectionId: "c1" }
    assertEqual(CollectionMutationWriteVerdict(mutNoId, true, "a", "a"), "", "unstamped stamp never writes")
    mutFav = { op: "favorite", collectionId: "c1", itemId: "a" }
    assertEqual(CollectionMutationWriteVerdict(mutFav, true, "a", "a"), "", "foreign op has no collection verdict")
    assertEqual(CollectionMutationWriteVerdict(mutAdd, true, invalid, "a"), "", "no item on screen = no write")
    print "TestCollectionMutationWriteVerdict passed"
end sub
