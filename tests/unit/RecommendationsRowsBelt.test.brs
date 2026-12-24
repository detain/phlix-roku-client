' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/RecommendationsRowsBelt.test.brs

' ===============================================================
' S-roku-005 [finding roku-005] HIGH — RT-092 boxed belt on the
' recommendations render. components/RecommendationsScene.brs called
' .count() on whatever the wire placed at data.recommendations and
' wrote rec.title/.year/.score/.id raw into typed ContentNode fields,
' on the RENDER thread: a server that answers {"recommendations":42}
' or a row {"title":42} killed the whole "For You" screen mid-boot.
' The cure is NormalizeRecommendationRows — the belt arm extracted
' from the OnRecommendationsResponse loop so the headless door can
' run hostile shapes through it (the loop's roSGNode writes stay
' device venue: brs has no roSGNode AddChild, the documented
' HomeScene gap; the pure normalize is the whole decision surface —
' the loop only ever sees rows the belt already conformed).
'
' Lift law (the NormalizeCollectionItem precedent): id/title ride
' TextOrEmpty (real strings byte-identical, every other decoded shape
' answers the "" sentinel); year/score ride IsBoxedNumber and pass as
' the NATIVE member or invalid ("no value" — the field keeps its
' default, the same law the era's year arm carries); posterUrl rides
' TextOrEmpty so SetLazyPosterUrl's typed _lazyPosterUrl write never
' meets a boxed number.
'
' Door law: first RecommendationsScene EXTRA_SOURCES entry (one
' component per suite - brs refuses duplicate global fns across
' components; the file's Init/OnApiResponse share those plain names
' with the other scenes).
'
' Shape law (measured, not assumed): hand-built vectors; native
' String stands in for the device's boxed roString, native Integer/
' Float for the numeric family (the PlayerSceneChapterBelt precedent).
' ===============================================================

sub TestRowsBeltPredicateShapes()
    ' The predicates NormalizeRecommendationRows gates on, pinned against
    ' the EXACT literal shapes the vectors feed it. Naming TextOrEmpty()
    ' and IsBoxedNumber() here is also the walker's load-set edge — the
    ' closure is built from this file's references, so the product calls
    ' inside NormalizeRecommendationRows would otherwise crash 'is not a
    ' function' (the PlayerSceneChapterBelt precedent).
    assertFalse(IsBoxedNumber("2024"), "a quoted year is the string family - NOT admitted")
    assertTrue(IsBoxedNumber(2021), "a native integer year is admitted")
    assertTrue(IsBoxedNumber(8.1), "a native decimal score is admitted")
    assertFalse(IsBoxedNumber(true), "a Boolean is not the numeric family")
    assertEqual(TextOrEmpty(42), "", "a boxed-number title lifts to the empty sentinel")
    assertEqual(TextOrEmpty("Dune"), "Dune", "a real title passes the lift untouched")
    print "TestRowsBeltPredicateShapes passed"
end sub

sub TestRecommendationsNonArrayAnswersEmpty()
    ' THE CONVICTION LEG: {"recommendations":42} — a number where the
    ' array belongs. Pre-cure, recommendations.count() on 42 aborted
    ' the render thread. Post-cure the type() gate answers the empty
    ' row list and the scene shows its honest emptyLabel state.
    rows = NormalizeRecommendationRows({ recommendations: 42 })
    assertEqual(rows.Count(), 0, "a boxed-number recommendations list normalizes to empty, never a .count() abort")
    print "TestRecommendationsNonArrayAnswersEmpty passed"
end sub

sub TestRecommendationsNonAssocPayloadsAnswerEmpty()
    ' The payload arms: a non-assoc data (a bare string), invalid, and
    ' an assoc with no recommendations key at all — all answer the
    ' empty row list (the caller's empty state), none abort.
    assertEqual(NormalizeRecommendationRows("hostile").Count(), 0, "a non-assoc payload answers empty")
    assertEqual(NormalizeRecommendationRows(invalid).Count(), 0, "invalid payload answers empty")
    assertEqual(NormalizeRecommendationRows({}).Count(), 0, "a missing list answers empty")
    print "TestRecommendationsNonAssocPayloadsAnswerEmpty passed"
end sub

sub TestRecommendationsHostileRowShapesConform()
    ' Every hostile member shape at once: title as number, year as
    ' quoted string, score as Boolean, id as assoc, posterUrl as
    ' number. Each rides its belt to the sentinel — "" for the text
    ' arms, invalid for the numeric arms — and the row survives (no
    ' abort), because the typed writes downstream only ever see
    ' conformed values.
    data = { recommendations: [{ title: 42, year: "2024", score: true, id: { a: 1 }, posterUrl: 9 }] }
    rows = NormalizeRecommendationRows(data)
    assertEqual(rows.Count(), 1, "the hostile-but-assoc row is kept, conformed")
    assertEqual(rows[0].title, "", "a boxed-number title lifts to the empty sentinel")
    assertTrue(rows[0].year = invalid, "a quoted year is not the numeric family - no value")
    assertTrue(rows[0].score = invalid, "a Boolean score is not the numeric family - no value")
    assertEqual(rows[0].id, "", "an assoc id lifts to the empty sentinel")
    assertEqual(rows[0].posterUrl, "", "a boxed-number poster url lifts to the empty sentinel")
    print "TestRecommendationsHostileRowShapesConform passed"
end sub

sub TestRecommendationsNativeRowsUnchanged()
    ' NO-REGRESSION LEG: the all-native row — the shape every healthy
    ' server answer carries — passes through byte-identically, numeric
    ' members kept NATIVE (the law: a lift helper would re-wrap them
    ' into an object brs refuses to compare).
    data = { recommendations: [{ title: "Dune", year: 2021, score: 8.1, id: "x1", posterUrl: "https://p/x" }] }
    rows = NormalizeRecommendationRows(data)
    assertEqual(rows.Count(), 1, "the good row is kept")
    assertEqual(rows[0].title, "Dune", "a real title passes through untouched")
    assertEqual(rows[0].year, 2021, "a boxed year rides as the native member")
    assertEqual(rows[0].score, 8.1, "a boxed score rides as the native member")
    assertEqual(rows[0].id, "x1", "a real id passes through untouched")
    assertEqual(rows[0].posterUrl, "https://p/x", "a real poster url passes through untouched")
    print "TestRecommendationsNativeRowsUnchanged passed"
end sub

sub TestRecommendationsNonAssocMembersDropped()
    ' Array members that are not assocarrays (a bare string, invalid)
    ' are dropped, not crashed on — the row loop never sees a shape it
    ' would have to dot into.
    data = { recommendations: ["nope", invalid, { title: "ok" }] }
    rows = NormalizeRecommendationRows(data)
    assertEqual(rows.Count(), 1, "only the assoc member survives")
    assertEqual(rows[0].title, "ok", "the good row rides alongside the dropped junk")
    print "TestRecommendationsNonAssocMembersDropped passed"
end sub
