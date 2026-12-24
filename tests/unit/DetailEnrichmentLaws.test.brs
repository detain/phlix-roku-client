' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/DetailEnrichmentLaws.test.brs

' ===========================================
' Detail Enrichment Laws Unit Tests (S-roku-43c)
'
' [phlix-roku-044 / part 2/2 of S-roku-43] The pure laws behind the
' trailers/extras/cast display surface: the three-leg request builder, the
' queue drain, the wire-truth response filters (mirroring part 1's
' ApiClient fixtures), the detail-payload cast/crew reader, and the label
' formatter that rides FormatTime's prose-free clock. Fixtures are the
' server's shapes, not invented ones: GET /media/{id}/trailers answers
' {trailers:[row],count}, /extras answers {extras:[row],count}, and the
' cast/crew pairs ride GET /media/{id} via shapeDetail. An indexed
' source/lib module (the MarkerLaws door-less precedent).
'
' [S-roku-011 phlix-roku-011] plus the honest-hide law: SectionHasRowAction,
' the second gate a strip stop must clear (rows are necessary, not
' sufficient — a focusable list whose rows carry no action is a dead end).
' ===========================================

' ---------------------------------------------------------------- leg 1
sub TestBuildEnrichmentRequestsOrder()
    reqs = BuildEnrichmentRequests("abc123")
    assertTrue(reqs <> invalid, "safe id builds a queue")
    assertEqual(reqs.Count(), 3, "three legs")
    assertEqual(reqs[0].op, "getItemSimilar", "similar leads: it is the only leg with an actionable selection")
    assertEqual(reqs[1].op, "getItemTrailers", "trailers second")
    assertEqual(reqs[2].op, "getItemExtras", "extras last")
    assertEqual(reqs[0].itemId, "abc123", "leg 1 carries the item id")
    assertEqual(reqs[1].itemId, "abc123", "leg 2 carries the item id")
    assertEqual(reqs[2].itemId, "abc123", "leg 3 carries the item id")
    print "TestBuildEnrichmentRequestsOrder passed"
end sub

' ---------------------------------------------------------------- leg 2
sub TestBuildEnrichmentRequestsRefusesHostileIds()
    ' The RT-093 shape: a queue is never built over an id that would
    ' interpolate into a path segment.
    assertTrue(BuildEnrichmentRequests("") = invalid, "empty id refuses")
    assertTrue(BuildEnrichmentRequests("a/b") = invalid, "delimiter id refuses")
    assertTrue(BuildEnrichmentRequests("a b") = invalid, "space id refuses")
    print "TestBuildEnrichmentRequestsRefusesHostileIds passed"
end sub

' ---------------------------------------------------------------- leg 3
sub TestNextEnrichmentLegDrains()
    queue = BuildEnrichmentRequests("abc123")
    leg = NextEnrichmentLeg(queue)
    assertEqual(leg.op, "getItemSimilar", "first pop is the similar leg")
    assertEqual(queue.Count(), 2, "pop shrinks the queue")
    leg = NextEnrichmentLeg(queue)
    assertEqual(leg.op, "getItemTrailers", "second pop is trailers")
    leg = NextEnrichmentLeg(queue)
    assertEqual(leg.op, "getItemExtras", "third pop is extras")
    assertEqual(queue.Count(), 0, "queue drained")
    assertTrue(NextEnrichmentLeg(queue) = invalid, "empty queue answers invalid")
    assertTrue(NextEnrichmentLeg(invalid) = invalid, "invalid queue answers invalid")
    print "TestNextEnrichmentLegDrains passed"
end sub

' ---------------------------------------------------------------- leg 4
sub TestTrailersFromResponseWireTruth()
    ' Part 1's fixture law: the envelope data is {trailers:[...],count}.
    t1 = {id: "t1", media_item_id: "abc123", title: "Official Trailer", source: "tmdb", url: "https://youtu.be/x", duration: 61, quality: 1080, is_local: false}
    t2 = {id: "t2", media_item_id: "abc123", title: "Teaser", source: "local", url: "file:///x", duration: 0, quality: 0, is_local: true}
    rows = TrailersFromResponse({trailers: [t1, t2], count: 2})
    assertEqual(rows.Count(), 2, "both titled rows survive")
    ' Bare-array tolerance mirrors the similar arm (defensive passthrough).
    rows = TrailersFromResponse([{title: "One"}, {no_title: 1}])
    assertEqual(rows.Count(), 1, "bare array answers; the titleless row is dropped")
    ' Garbage shapes answer empty, never crash, never fabricate.
    assertEqual(TrailersFromResponse(invalid).Count(), 0, "invalid data is empty")
    assertEqual(TrailersFromResponse({}).Count(), 0, "missing key is empty")
    assertEqual(TrailersFromResponse({trailers: "not-rows"}).Count(), 0, "non-array member is empty")
    assertEqual(TrailersFromResponse("junk").Count(), 0, "string data is empty")
    assertEqual(TrailersFromResponse([{title: "   "}]).Count(), 0, "blank title is dropped")
    assertEqual(TrailersFromResponse(["plain-string-row"]).Count(), 0, "non-AA row is dropped")
    print "TestTrailersFromResponseWireTruth passed"
end sub

' ---------------------------------------------------------------- leg 5
sub TestExtrasFromResponseWireTruth()
    ' Extras ride the twin envelope {extras:[...],count}; Extra rows carry
    ' a type enum, which is deliberately NOT turned into prose (that would
    ' mint six new catalog strings — see the bank row).
    e1 = {id: "e1", media_item_id: "abc123", title: "Set Tour", type: "featurette", url: "https://youtu.be/y", duration: 245, quality: 720}
    e2 = {id: "e2", media_item_id: "abc123", title: "Deleted Scene", type: "deleted_scene", url: "file:///z", duration: 0, quality: 0}
    rows = ExtrasFromResponse({extras: [e1, e2], count: 2})
    assertEqual(rows.Count(), 2, "both titled rows survive")
    assertEqual(rows[0].type, "featurette", "the raw row (with its type) is kept, not rewritten")
    assertEqual(ExtrasFromResponse({trailers: [{title: "wrong envelope"}]}).Count(), 0, "the trailers envelope never feeds extras")
    assertEqual(ExtrasFromResponse({}).Count(), 0, "missing key is empty")
    assertEqual(ExtrasFromResponse("junk").Count(), 0, "string data is empty")
    print "TestExtrasFromResponseWireTruth passed"
end sub

' ---------------------------------------------------------------- leg 6
sub TestCastRowsFromItemOrder()
    ' shapeDetail truth: cast:[{name,role,profile_url}] and crew:
    ' [{name,job,profile_url}] ride the detail payload (no fetch).
    item = {}
    item.cast = [{name: "Alice", role: "Director", profile_url: "/p/1.jpg"}, {name: "Bob", role: "Lead"}]
    item.crew = [{name: "Cara", job: "Writer"}]
    rows = CastRowsFromItem(item)
    assertEqual(rows.Count(), 3, "cast then crew")
    assertEqual(rows[0], "Alice · Director", "cast row joins name and role")
    assertEqual(rows[1], "Bob · Lead", "second cast row")
    assertEqual(rows[2], "Cara · Writer", "crew row joins name and job")
    ' Roleless/blank-name/non-row garbage must never render a half-line.
    rows = CastRowsFromItem({cast: [{name: "Solo"}, {name: "", role: "Ghost"}, {name: 42, role: "X"}, "not-a-row"]})
    assertEqual(rows.Count(), 1, "only the named non-blank row survives")
    assertEqual(rows[0], "Solo", "missing role degrades to the bare name")
    assertEqual(CastRowsFromItem({}).Count(), 0, "pre-law row: no cast key is empty, not absent-as-zero")
    assertEqual(CastRowsFromItem(invalid).Count(), 0, "invalid item is empty")
    assertEqual(CastRowsFromItem({cast: "junk"}).Count(), 0, "non-array cast is empty")
    print "TestCastRowsFromItemOrder passed"
end sub

' ---------------------------------------------------------------- leg 7
sub TestTrailerRowLabelSegments()
    ' Numeric-only segments: FormatTime's clock and the quality pixel
    ' count; zero/absent segments drop (server law: 0 means unknown).
    assertEqual(TrailerRowLabel({title: "Official Trailer", duration: 61, quality: 1080}), "Official Trailer · 1:01 · 1080p", "full row")
    assertEqual(TrailerRowLabel({title: "Teaser"}), "Teaser", "title-only row")
    assertEqual(TrailerRowLabel({title: "Teaser", duration: 0, quality: 0}), "Teaser", "unknown duration/quality drop their segments")
    assertEqual(TrailerRowLabel({title: "Feature", duration: 750}), "Feature · 12:30", "duration-only row through FormatTime")
    assertEqual(TrailerRowLabel({title: "Feature", duration: 100000}), "Feature · 27:46:40", "hour-bound clock")
    assertEqual(TrailerRowLabel({title: "Clip", duration: "61", quality: "1080"}), "Clip", "boxed strings are not numbers: both segments drop")
    assertEqual(TrailerRowLabel({title: "Clip", quality: 480}), "Clip · 480p", "quality-only row")
    print "TestTrailerRowLabelSegments passed"
end sub

' ---------------------------------------------------------------- leg 8
sub TestDetailSectionRowLabelsMapsAndPasses()
    rows = DetailSectionRowLabels([{title: "A", duration: 61}, {title: "B"}])
    assertEqual(rows.Count(), 2, "one label per row")
    assertEqual(rows[0], "A · 1:01", "AA row formats through TrailerRowLabel")
    assertEqual(rows[1], "B", "plain title row")
    assertEqual(DetailSectionRowLabels(["already · a label"]).Count(), 1, "string rows pass through (scene re-apply law)")
    assertEqual(DetailSectionRowLabels([]).Count(), 0, "empty queue answers empty")
    assertEqual(DetailSectionRowLabels(invalid).Count(), 0, "invalid answers empty")
    print "TestDetailSectionRowLabelsMapsAndPasses passed"
end sub

' ---------------------------------------------------------------- leg 9
sub TestSectionHasRowsTruthTable()
    assertFalse(SectionHasRows(invalid), "invalid has no rows")
    assertFalse(SectionHasRows([]), "empty has no rows")
    assertFalse(SectionHasRows("x"), "string is not a row set")
    assertFalse(SectionHasRows({a: 1}), "AA is not a row set")
    assertTrue(SectionHasRows(["a"]), "one row is a stop")
    print "TestSectionHasRowsTruthTable passed"
end sub

' ---------------------------------------------------------------- leg 10
' [S-roku-011 phlix-roku-011] The second gate a strip stop must clear: the
' section's rows must carry a real action. The gate is an allow-list that
' fails closed — only a section named interactive earns a stop, so the next
' listing added to the detail screen cannot re-grow the dead-end bait (focus
' + OK, no error, no navigation) by omission. Trailer/extra rows are TMDB
' links and server-local file paths under media_extras UUID ids: no playable
' carrier exists on the Roku, so they are refused. Cast is credits prose the
' finding does not convict, so it stays allowed (and the panel-open law in
' DetailScene.brs gives it a visible stop — the positive control).
sub TestSectionHasRowActionTruthTable()
    assertTrue(SectionHasRowAction("cast"), "cast rows are an allowed surface")
    assertFalse(SectionHasRowAction("trailers"), "trailer rows carry no Roku action")
    assertFalse(SectionHasRowAction("extras"), "extra rows carry no Roku action")
    assertFalse(SectionHasRowAction("similar"), "not a detail-section panel")
    assertFalse(SectionHasRowAction("markers"), "not a detail-section panel")
    assertFalse(SectionHasRowAction(""), "empty name fails closed")
    print "TestSectionHasRowActionTruthTable passed"
end sub
