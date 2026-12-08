'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' tests/unit/MarkerLaws.test.brs

' [S-roku-47 phlix-roku-077] marker laws - unit tests.
'
' Wire truth (read against phlix-server, S-roku-47 era):
'   POST   /media/{id}/markers            body {type,startMs,endMs,label} -> 201 row
'   GET    /media/{id}/markers/search?type=X  -> {markers:[{id,type,startMs,endMs,label}]}
'   DELETE /media/{id}/markers/{markerId} -> {message}
' The five type values are exactly the server MarkerType enum; ids arrive as
' boxed Integers from the JSON decode; the listing is item-scoped across
' users (ownership is enforced at delete time, 403). Every judgement the
' scenes make about those shapes lives in source/lib/MarkerLaws.brs and is
' convicted here through the symbol index (the CollectionPickerLaws r3/r4
' precedent: no component door, no Translate - pure law only).
'
' Each sub ends with its 'TestXxx passed' trailer; the runner's
' TRAILER_REQUIRED_SUITES opt-in (MarkerLaws: true) reddens the battery on a
' silently truncated leg instead of a vacuous PASS.

' THE FIXTURE FACTORY, not a test leg. It exists so every row literal in
' this file speaks the EXACT Marker::toArray() wire shape (id/type/startMs/
' endMs/label) instead of scattered hand-typed AAs; the law surface is the
' test body. Helpers are not in the runner's trailer expectation, so this
' sub prints no trailer (PrintTextRow's precedent, the same file class).
function MarkerWireRow(id as Object, markerType as String, startMs as Object, labelStr as Object) as Object
    return { id: id, type: markerType, startMs: startMs, endMs: 0, label: labelStr }
end function

sub TestMarkerTypeValuesOrder()
    ' The frozen display order: a re-order here is a UI behavior change, an
    ' addition here without a server enum entry is a 400 generator.
    v = MarkerTypeValues()
    assertEqual(v.Count(), 5, "five server enum values")
    assertEqual(v[0], "intro", "leg 0")
    assertEqual(v[1], "outro", "leg 1")
    assertEqual(v[2], "credits", "leg 2")
    assertEqual(v[3], "ad", "leg 3")
    assertEqual(v[4], "chapter", "leg 4")
    print "TestMarkerTypeValuesOrder passed"
end sub

sub TestIsValidMarkerType()
    assertTrue(IsValidMarkerType("intro"), "intro is the server enum")
    assertTrue(IsValidMarkerType("outro"), "outro")
    assertTrue(IsValidMarkerType("credits"), "credits")
    assertTrue(IsValidMarkerType("ad"), "ad")
    assertTrue(IsValidMarkerType("chapter"), "chapter")
    ' Case-exact: the server compares enum VALUES, not folded words.
    assertFalse(IsValidMarkerType("Intro"), "capitalized is not the enum")
    assertFalse(IsValidMarkerType("nope"), "unknown token")
    assertFalse(IsValidMarkerType(""), "empty is absence")
    ' String-only law: no coercion lottery at the route boundary.
    assertFalse(IsValidMarkerType(123), "boxed number is not a type token")
    assertFalse(IsValidMarkerType(invalid), "invalid")
    assertFalse(IsValidMarkerType({}), "AA")
    assertFalse(IsValidMarkerType(["intro"]), "array")
    print "TestIsValidMarkerType passed"
end sub

sub TestMarkerTypeLabelKey()
    ' Catalog keys, never prose: the scene owns the Translate step.
    assertEqual(MarkerTypeLabelKey("intro"), "player_marker_type_intro", "intro key")
    assertEqual(MarkerTypeLabelKey("chapter"), "player_marker_type_chapter", "chapter key")
    assertEqual(MarkerTypeLabelKey("nope"), "", "invalid type answers empty")
    assertEqual(MarkerTypeLabelKey(123), "", "boxed number answers empty")
    print "TestMarkerTypeLabelKey passed"
end sub

sub TestMarkerIdText()
    ' The server delivers ids as boxed Integers (Marker::toArray casts int).
    assertEqual(MarkerIdText(42), "42", "boxed integer id")
    assertEqual(MarkerIdText(" 42 "), "42", "string id rides Trim")
    assertEqual(MarkerIdText("a-b_C9"), "a-b_C9", "safe alphabet rides through")
    ' A fractional box CANNOT exist server-side; refusing beats inventing.
    assertEqual(MarkerIdText(42.5), "", "fractional box fails the id alphabet")
    assertEqual(MarkerIdText(0), "", "zero is not an id")
    assertEqual(MarkerIdText(-1), "", "negative is not an id")
    assertEqual(MarkerIdText("a/b"), "", "delimiter is hostility (RT-093 class)")
    assertEqual(MarkerIdText(""), "", "empty id is absence")
    assertEqual(MarkerIdText(invalid), "", "invalid")
    assertEqual(MarkerIdText({}), "", "AA")
    assertEqual(MarkerIdText(3.0), "3", "float 3.0 stringifies whole")
    print "TestMarkerIdText passed"
end sub

sub TestMarkerRowStartMs()
    assertEqual(MarkerRowStartMs(MarkerWireRow(1, "intro", 5000, "")), 5000, "boxed int ms")
    assertEqual(MarkerRowStartMs(MarkerWireRow(1, "intro", 5000.9, "")), 5000, "float floors")
    assertEqual(MarkerRowStartMs(MarkerWireRow(1, "intro", 0, "")), 0, "zero start is legal")
    assertEqual(MarkerRowStartMs("x"), -1, "non-AA")
    assertEqual(MarkerRowStartMs({}), -1, "missing startMs")
    assertEqual(MarkerRowStartMs({ startMs: -5 }), -1, "negative ms refused")
    assertEqual(MarkerRowStartMs({ startMs: "5000" }), -1, "string ms is not a time")
    assertEqual(MarkerRowStartMs({ startMs: invalid }), -1, "invalid ms")
    print "TestMarkerRowStartMs passed"
end sub

sub TestMarkerRowUsable()
    assertTrue(MarkerRowUsable(MarkerWireRow(7, "intro", 1000, "hi")), "full wire row")
    assertFalse(MarkerRowUsable({ type: "intro", startMs: 1000 }), "missing id cannot delete")
    assertFalse(MarkerRowUsable({ id: 0, type: "intro", startMs: 1000 }), "id 0 not delete-safe")
    assertFalse(MarkerRowUsable(MarkerWireRow(7, "nope", 1000, "")), "type outside enum")
    assertFalse(MarkerRowUsable({ id: 7, startMs: 1000 }), "missing type")
    assertFalse(MarkerRowUsable(MarkerWireRow(7, "intro", "1000", "")), "string startMs")
    assertFalse(MarkerRowUsable(MarkerWireRow(7, "intro", -1, "")), "negative startMs")
    assertFalse(MarkerRowUsable("x"), "non-AA")
    assertFalse(MarkerRowUsable(invalid), "invalid")
    print "TestMarkerRowUsable passed"
end sub

sub TestMarkerRowLabel()
    assertEqual(MarkerRowLabel({ label: " hi " }), "hi", "trimmed")
    assertEqual(MarkerRowLabel({}), "", "absent label is empty, not a crash")
    assertEqual(MarkerRowLabel({ label: 42 }), "", "non-string label refused")
    ' A 61-char hostile-length label caps at 57 chars + ellipsis (60 total):
    ' free text from OTHER users shares this item-scoped listing.
    long = "123456789012345678901234567890123456789012345678901234567890A"
    capped = MarkerRowLabel({ label: long })
    assertEqual(Len(capped), 60, "61 caps to 60")
    assertEqual(Right(capped, 3), "...", "ellipsis tail")
    assertEqual(MarkerRowLabel(invalid), "", "non-AA")
    print "TestMarkerRowLabel passed"
end sub

sub TestFormatMarkerTime()
    assertEqual(FormatMarkerTime(0), "0:00", "zero")
    assertEqual(FormatMarkerTime(59999), "0:59", "sub-second floor of 59s")
    assertEqual(FormatMarkerTime(60000), "1:00", "one minute")
    assertEqual(FormatMarkerTime(3599999), "59:59", "pre-hour")
    assertEqual(FormatMarkerTime(3600000), "1:00:00", "hour rollover")
    assertEqual(FormatMarkerTime(3725000), "1:02:05", "zero-padded mid fields")
    assertEqual(FormatMarkerTime(-1), "", "negative")
    assertEqual(FormatMarkerTime("60"), "", "string is not a time")
    assertEqual(FormatMarkerTime(invalid), "", "invalid")
    print "TestFormatMarkerTime passed"
end sub

sub TestMarkerRowTimeText()
    ' Empty is the unusable-row signal the panel respects.
    assertEqual(MarkerRowTimeText(MarkerWireRow(1, "intro", 61000, "")), "1:01", "usable row")
    assertEqual(MarkerRowTimeText({ type: "intro", startMs: 61000 }), "", "no id = unusable")
    print "TestMarkerRowTimeText passed"
end sub

sub TestMarkerRowsBefore()
    left = MarkerWireRow(1, "intro", 1000, "")
    right = MarkerWireRow(2, "intro", 2000, "")
    assertTrue(MarkerRowsBefore(left, right), "earlier ms comes first")
    assertFalse(MarkerRowsBefore(right, left), "later ms does not")
    ' Equal ms: id-text ascending, STRING compare is the law - "10" < "2".
    a = MarkerWireRow("10", "intro", 5000, "")
    b = MarkerWireRow("2", "intro", 5000, "")
    assertTrue(MarkerRowsBefore(a, b), "id-text tiebreak is lexicographic")
    assertFalse(MarkerRowsBefore(a, a), "a row never precedes itself")
    print "TestMarkerRowsBefore passed"
end sub

sub TestSortMarkerRows()
    early = MarkerWireRow(1, "intro", 1000, "")
    late = MarkerWireRow(2, "chapter", 9000, "")
    broken = { type: "nope", startMs: 5000 }
    sorted = SortMarkerRows([late, broken, early])
    assertEqual(sorted.Count(), 2, "unusable row filtered out")
    assertEqual(MarkerIdText(sorted[0].id), "1", "earliest first")
    assertEqual(MarkerIdText(sorted[1].id), "2", "latest second")
    assertEqual(SortMarkerRows("x").Count(), 0, "non-AA input answers empty")
    assertEqual(SortMarkerRows([]).Count(), 0, "empty input answers empty")
    print "TestSortMarkerRows passed"
end sub

sub TestBuildMarkerCreateRequest()
    req = BuildMarkerCreateRequest("123", "intro", 90.7)
    assertTrue(req <> invalid, "safe shape builds")
    assertEqual(req.op, "createMarker", "op")
    assertEqual(req.itemId, "123", "itemId")
    assertEqual(req.markerType, "intro", "markerType")
    ' Float playhead floors to whole seconds BEFORE ms scaling: the floored
    ' value IS the stored upsert key server-side.
    assertEqual(req.startMs, 90000, "90.7s floors to 90000ms")
    assertEqual(req.endMs, 0, "point marker end")
    assertEqual(req.label, "", "panel creates carry no label")
    neg = BuildMarkerCreateRequest("123", "ad", -5)
    assertEqual(neg.startMs, 0, "negative position clamps to zero")
    assertEqual(neg.markerType, "ad", "type survives the clamp")
    trim = BuildMarkerCreateRequest(" 123 ", "ad", 5)
    assertEqual(trim.itemId, "123", "itemId rides Trim")
    assertTrue(BuildMarkerCreateRequest("a b", "intro", 5) = invalid, "hostile itemId refuses")
    assertTrue(BuildMarkerCreateRequest("123", "nope", 5) = invalid, "type outside enum refuses")
    assertTrue(BuildMarkerCreateRequest("123", "intro", "x") = invalid, "string position refuses")
    assertTrue(BuildMarkerCreateRequest("", "intro", 5) = invalid, "empty itemId refuses")
    assertTrue(BuildMarkerCreateRequest("123", "intro", invalid) = invalid, "invalid position refuses")
    print "TestBuildMarkerCreateRequest passed"
end sub

sub TestBuildMarkerDeleteRequest()
    req = BuildMarkerDeleteRequest("123", 42)
    assertTrue(req <> invalid, "boxed int id coerces")
    assertEqual(req.op, "deleteMarker", "op")
    assertEqual(req.itemId, "123", "itemId")
    assertEqual(req.markerId, "42", "id travels as ADMITTED TEXT only")
    strReq = BuildMarkerDeleteRequest("123", "7")
    assertEqual(strReq.markerId, "7", "string id rides through")
    assertTrue(BuildMarkerDeleteRequest("a/b", "7") = invalid, "hostile itemId refuses")
    assertTrue(BuildMarkerDeleteRequest("123", "a/b") = invalid, "hostile markerId refuses")
    assertTrue(BuildMarkerDeleteRequest("123", 0) = invalid, "zero markerId refuses")
    assertTrue(BuildMarkerDeleteRequest("123", invalid) = invalid, "invalid markerId refuses")
    print "TestBuildMarkerDeleteRequest passed"
end sub

sub TestBuildMarkerListRequests()
    reqs = BuildMarkerListRequests("123")
    assertEqual(reqs.Count(), 5, "one leg per server enum value")
    assertEqual(reqs[0].op, "getItemMarkers", "leg 0 op")
    assertEqual(reqs[0].itemId, "123", "leg 0 itemId")
    assertEqual(reqs[0].markerType, "intro", "leg 0 type")
    assertEqual(reqs[4].markerType, "chapter", "leg 4 type")
    assertTrue(BuildMarkerListRequests("a b") = invalid, "hostile itemId refuses")
    print "TestBuildMarkerListRequests passed"
end sub

sub TestMergeMarkerRows()
    good = MarkerWireRow(1, "intro", 1000, "")
    bad = { type: "nope", startMs: 2000 }
    ' Shape reject: unusable rows never enter.
    r1 = MergeMarkerRows(invalid, { markers: [good, bad] })
    assertEqual(r1.Count(), 1, "bad-shape row dropped")
    ' Accumulator immutability: the input array never mutates in place.
    accum = [good]
    r2 = MergeMarkerRows(accum, { markers: [MarkerWireRow(2, "outro", 9000, "")] })
    assertEqual(accum.Count(), 1, "accumulator untouched")
    assertEqual(r2.Count(), 2, "fresher leg grows the set")
    assertEqual(MarkerIdText(r2[0].id), "1", "merged output stays sorted")
    ' Replace-by-id: a re-answered id does not duplicate, the fresh wins.
    fresh = MarkerWireRow(1, "intro", 8000, "")
    r3 = MergeMarkerRows(r1, { markers: [fresh] })
    assertEqual(r3.Count(), 1, "same id replaces, never duplicates")
    assertEqual(MarkerRowStartMs(r3[0]), 8000, "fresher answer carries (consumed through the law, as the scenes consume it)")
    ' Payload shape reject: no markers key / non-array leaves the base intact.
    r4 = MergeMarkerRows(r1, { other: 1 })
    assertEqual(r4.Count(), 1, "shapeless payload is honest no-op")
    r5 = MergeMarkerRows(r1, invalid)
    assertEqual(r5.Count(), 1, "invalid payload is honest no-op")
    ' Idempotence: re-merging the same payload changes nothing.
    r6 = MergeMarkerRows(r1, { markers: [good] })
    assertEqual(r6.Count(), 1, "re-merge is idempotent")
    print "TestMergeMarkerRows passed"
end sub
