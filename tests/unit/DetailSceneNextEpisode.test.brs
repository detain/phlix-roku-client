' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/DetailSceneNextEpisode.test.brs

' ===============================================================
' S-roku-029 [phlix-roku-033] — the series detail page's next-episode
' CTA is a set of pure laws plus one response arm in
' components/DetailScene.brs; this suite rides the EXTRA_SOURCES door
' (the DetailSceneStartOver precedent: product code is convicted where
' it lives, not in a relocated fake). The laws pin the wrapper custody
' the RT-090 cure established for GET /users/me/next-up (the answer is
' the {items: [...]} WRAPPER, rows carry series_id + media_item_id), the
' series-match judgement that arms the stop ONLY for the series on
' screen, the RT-093 content-id shape law on the row's launch target,
' and the seat's acceptance item: the empty-when-complete degrade — a
' finished series, a failed read and a non-series page all grow NO stop.
' Focus/panel plumbing (the held task node, the child-scene launch)
' stays with review + the shipped overlay precedent, mirroring the
' repo's split. TextOrEmpty and IsSafeContentId are named directly below
' so the runner's symbol closure loads source/lib/Utilities.brs — the
' module the arm's lift and shape-law calls reach through.
' ===============================================================

sub NewNextEpisodeState()
    m.itemId = "series1"
    m.item = { type: "series", name: "A Show" }
    m.nextEpisode = invalid
    m.nextUpTask = invalid
    m.nextLaunchOpen = false
    m.nextEpisodeButton = { visible: false, node: "nextEpisodeButton" }
    ' The rail read must not touch the shared door; these prove it does not.
    m.mutationPending = false
    m.apiTask = { request: invalid, control: invalid }
end sub

' ---------------------------------------------------------------- leg 1
sub TestItemIsSeriesTruthTable()
    ' Only a series page may ask the rail. The type member arrives boxed from
    ' DecodeJson, so the guard is a type-checked, case-insensitive compare —
    ' a non-string type answers false instead of crashing the compare, and a
    ' missing key answers false the same way.
    assertTrue(DetailItemIsSeries({ type: "series" }), "a series item is a series page")
    assertTrue(DetailItemIsSeries({ type: "Series" }), "the compare is case-insensitive")
    assertTrue(DetailItemIsSeries({ type: " series " }), "the stamp is trimmed before the compare")
    assertFalse(DetailItemIsSeries({ type: "movie" }), "a movie page never asks the rail")
    assertFalse(DetailItemIsSeries({ type: "episode" }), "an episode page never asks the rail")
    assertFalse(DetailItemIsSeries({ type: 7 }), "a boxed non-string type is not a series")
    assertFalse(DetailItemIsSeries({}), "a payload without a type key answers false")
    assertFalse(DetailItemIsSeries(invalid), "invalid item answers false")
    assertFalse(DetailItemIsSeries("series"), "a bare string is not an item")
    print "TestItemIsSeriesTruthTable passed"
end sub

' ---------------------------------------------------------------- leg 2
sub TestNextUpRowMatchesOnlyThisSeries()
    ' The wrapper law (RT-090): rows ride under items, and the walk is the
    ' whole array — the server answers one row per STARTED series, so the
    ' match may sit anywhere in it. series_id is the ownership stamp.
    payload = { items: [{ series_id: "other1", media_item_id: "ep0", name: "Elsewhere" }, { series_id: "series1", media_item_id: "ep7", name: "Next One" }] }
    row = DetailNextUpRowForSeries(payload, "series1")
    assertTrue(row <> invalid, "the whole wrapper is searched, not just its head")
    assertEqual(DetailNextUpRowSeriesId(row), "series1", "the row that names this series is the one returned")
    assertEqual(NextEpisodeLaunchId(row), "ep7", "and it carries this series' next episode")
    ' The lift the row stamp reaches through (closure pin for Utilities.brs).
    assertEqual(TextOrEmpty(5), "", "a boxed number is not text — the stamp's guard")

    assertTrue(DetailNextUpRowForSeries(payload, "nobody") = invalid, "no row for this series, no row")
    assertTrue(DetailNextUpRowForSeries({ items: [] }, "series1") = invalid, "the empty wrapper answers invalid")
    assertTrue(DetailNextUpRowForSeries({ items: invalid }, "series1") = invalid, "an invalid items key is not a list")
    assertTrue(DetailNextUpRowForSeries({ items: "nope" }, "series1") = invalid, "a string items key is not a list")
    assertTrue(DetailNextUpRowForSeries({}, "series1") = invalid, "a payload without items answers invalid")
    assertTrue(DetailNextUpRowForSeries(invalid, "series1") = invalid, "no payload, no row")
    assertTrue(DetailNextUpRowForSeries({ items: [{ series_id: invalid, media_item_id: "ep9" }] }, "series1") = invalid, "an invalid series stamp is not a match")
    assertTrue(DetailNextUpRowForSeries({ items: [{ series_id: 12, media_item_id: "ep9" }] }, "series1") = invalid, "a boxed-number stamp is not a match")
    assertTrue(DetailNextUpRowForSeries({ items: ["not-a-row", { series_id: "series1", media_item_id: "ep7" }] }, "series1") <> invalid, "a malformed row is skipped and the walk continues")
    assertTrue(DetailNextUpRowForSeries(payload, "") = invalid, "an unstamped page cannot match anything")
    print "TestNextUpRowMatchesOnlyThisSeries passed"
end sub

' ---------------------------------------------------------------- leg 3
sub TestLaunchIdObeysTheContentIdShapeLaw()
    ' RT-093: a server id may reach a typed LoadItem only after the shape
    ' law. media_item_id is the wrapper law's carrier and wins; id carries
    ' the same value and is its twin; anything else (absent, boxed
    ' non-string, delimiter-bearing) answers "" and the stop never arms.
    assertTrue(IsSafeContentId("abc123"), "the shape law the arm reaches through (closure pin)")
    assertFalse(IsSafeContentId("a/b"), "a delimiter-bearing id is refused by that law")
    assertEqual(NextEpisodeLaunchId({ media_item_id: "ep7", id: "ep7" }), "ep7", "media_item_id is the play target")
    assertEqual(NextEpisodeLaunchId({ id: "ep8" }), "ep8", "id carries the launch when media_item_id is absent")
    assertEqual(NextEpisodeLaunchId({ media_item_id: "a/b", id: "ep9" }), "ep9", "a malformed first candidate falls to the twin")
    assertEqual(NextEpisodeLaunchId({ media_item_id: "a/b" }), "", "no legal id, no launch")
    assertEqual(NextEpisodeLaunchId({ media_item_id: 12345 }), "", "a boxed number is not a content id")
    assertEqual(NextEpisodeLaunchId({}), "", "a row with neither key answers empty")
    assertEqual(NextEpisodeLaunchId(invalid), "", "invalid row answers empty")
    print "TestLaunchIdObeysTheContentIdShapeLaw passed"
end sub

' ---------------------------------------------------------------- leg 4
sub TestRailRowArmsTheStop()
    ' The happy arm: the answer lands, one row names the series on screen and
    ' carries a legal id, so the row is stored and the stop becomes visible.
    ' The door law rides the same leg: this read never claims SendMutation.
    NewNextEpisodeState()
    resp = { op: "getNextUp", ok: true, data: { items: [{ series_id: "series1", media_item_id: "ep7", name: "Next One", position_ticks: 0 }] } }
    ApplyNextUpRow(resp)
    assertTrue(m.nextEpisode <> invalid, "the row is stored for the press")
    assertEqual(NextEpisodeLaunchId(m.nextEpisode), "ep7", "the stored row is the match")
    assertTrue(m.nextEpisodeButton.visible, "the stop becomes visible")
    assertFalse(m.mutationPending, "the rail read never claims the shared mutation door")
    assertTrue(m.nextUpTask = invalid, "arming the stop fires no second read")
    print "TestRailRowArmsTheStop passed"
end sub

' ---------------------------------------------------------------- leg 5
sub TestFinishedSeriesDegradesToNoStop()
    ' The seat's acceptance item, pinned: a series with nothing left to watch
    ' answers the wrapper with an EMPTY items array (the server's
    ' NextUpSelector yields no pick once the finale is watched) — the CTA is
    ' absent, never a disabled-but-dead bait. A wrapper naming only OTHER
    ' series is the same honest zero for this page.
    NewNextEpisodeState()
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: { items: [] } })
    assertTrue(m.nextEpisode = invalid, "a finished series stores no row")
    assertFalse(m.nextEpisodeButton.visible, "the empty answer grows no stop")

    NewNextEpisodeState()
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: { items: [{ series_id: "other1", media_item_id: "ep0" }] } })
    assertTrue(m.nextEpisode = invalid, "another series' next episode is not this page's")
    assertFalse(m.nextEpisodeButton.visible, "no stop for a row that names a different series")
    print "TestFinishedSeriesDegradesToNoStop passed"
end sub

' ---------------------------------------------------------------- leg 6
sub TestFailedReadIsSilentNoStop()
    ' A transport failure degrades silently — resume intelligence is an
    ' enhancement (the ApplyResumeFromContinueWatching posture), and a dead
    ' rail must never speak over the page or strand chrome. Both the not-ok
    ' envelope and the absent payload answer the same way.
    NewNextEpisodeState()
    ApplyNextUpRow({ op: "getNextUp", ok: false, data: invalid })
    assertTrue(m.nextEpisode = invalid, "a failed read stores no row")
    assertFalse(m.nextEpisodeButton.visible, "a failed read grows no stop")

    NewNextEpisodeState()
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: invalid })
    assertTrue(m.nextEpisode = invalid, "an absent payload stores no row")
    assertFalse(m.nextEpisodeButton.visible, "an absent payload grows no stop")

    NewNextEpisodeState()
    ApplyNextUpRow(invalid)
    assertTrue(m.nextEpisode = invalid, "no envelope at all is not an answer")
    assertFalse(m.nextEpisodeButton.visible, "and still grows no stop")
    print "TestFailedReadIsSilentNoStop passed"
end sub

' ---------------------------------------------------------------- leg 7
sub TestNonSeriesPageRefusesTheArm()
    ' A reply that lands while a movie page holds the screen (the reused
    ' scene node under a deep-link re-push) may not arm a series stop: the
    ' item shape is re-judged AT THE ARM, not only at the dispatch. The
    ' switched-series class rides the same leg with a different stamp.
    NewNextEpisodeState()
    m.item = { type: "movie", name: "A Film" }
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: { items: [{ series_id: "series1", media_item_id: "ep7" }] } })
    assertTrue(m.nextEpisode = invalid, "a movie page stores no next-episode row")
    assertFalse(m.nextEpisodeButton.visible, "a movie page grows no series stop")

    NewNextEpisodeState()
    m.itemId = "series2"
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: { items: [{ series_id: "series1", media_item_id: "ep7" }] } })
    assertTrue(m.nextEpisode = invalid, "a strayed answer never arms the new page")
    assertFalse(m.nextEpisodeButton.visible, "and grows no stop on it")

    NewNextEpisodeState()
    m.itemId = ""
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: { items: [{ series_id: "series1", media_item_id: "ep7" }] } })
    assertTrue(m.nextEpisode = invalid, "an unloaded page (no item id) arms nothing")
    print "TestNonSeriesPageRefusesTheArm passed"
end sub

' ---------------------------------------------------------------- leg 8
sub TestRowWithNoLegalIdNeverArms()
    ' The RT-093 belt at the arm: a matching row whose ids are malformed (or
    ' missing) cannot name a launch, so the stop stays hidden instead of
    ' becoming the dead-end bait S-roku-011 convicts.
    NewNextEpisodeState()
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: { items: [{ series_id: "series1", media_item_id: "bad/../id", id: "also bad" }] } })
    assertTrue(m.nextEpisode = invalid, "a row with no legal id stores nothing")
    assertFalse(m.nextEpisodeButton.visible, "a row with no legal id grows no stop")

    NewNextEpisodeState()
    ApplyNextUpRow({ op: "getNextUp", ok: true, data: { items: [{ series_id: "series1" }] } })
    assertTrue(m.nextEpisode = invalid, "a row with neither id key stores nothing")
    assertFalse(m.nextEpisodeButton.visible, "and grows no stop")
    print "TestRowWithNoLegalIdNeverArms passed"
end sub

' ---------------------------------------------------------------- leg 9
sub TestLadderGrowsTheStopOnlyWhileVisible()
    ' The empty=no-stop law applied to the focus ladder (the
    ' StripRowDetails/StripButton pair): the member exists ONLY while the
    ' button is visible, and the ladder resolves the name to the button so
    ' Down/Up/Left/Right walk it like every other row-three stop.
    NewNextEpisodeState()
    row = StripRowDetails()
    assertEqual(row.Count(), 0, "no stop while the button is hidden")

    m.nextEpisodeButton.visible = true
    row = StripRowDetails()
    assertEqual(row.Count(), 1, "a visible stop joins the row")
    assertEqual(row[0], "nextEpisode", "under its own ladder name")
    ' Identity by marker, not by object compare (brs convicts a non-primitive
    ' `=` between two AAs — the DetailStartOver door's measured class).
    assertEqual(DetailStopMarker(StripButton("nextEpisode")), "nextEpisodeButton", "the name resolves to the button")
    print "TestLadderGrowsTheStopOnlyWhileVisible passed"
end sub

' Read the marker off a strip-button handle: invalid answers "" so a missing
' resolution fails the assert above rather than crashing the compare.
function DetailStopMarker(node as Object) as String
    if node = invalid then return ""
    if not node.DoesExist("node") then return ""
    return node.node
end function
