' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/DetailSceneExtrasChain.test.brs

' ===========================================
' DetailScene Enrichment Chain Unit Tests (S-roku-43c)
'
' [phlix-roku-044 / part 2/2 of S-roku-43] The scene-side serialization
' laws: the three-leg chain opens through the shared mutation door (never
' back-to-back control="run" writes — the CR-1 defect class this restores
' safely), an opening refusal unwinds every bit of state it stamped, legs
' drain in fixed order and close cleanly, and a response arm refuses to
' publish unless the chain still owns the door AND the item stamp matches.
' Driven through the DetailScene.brs door with hand-built m state (the
' DetailSceneYear door precedent); focus/panel plumbing itself stays with
' the static CHECK113 legs, mirroring the repo's split.
' ===========================================

function NewChainSceneState() as Object
    m.itemId = "abc123"
    m.item = {}                       ' non-invalid: the LoadItem landed
    m.mutationPending = false
    m.apiTask = { request: invalid, control: invalid }
    m.enrichQueue = []
    m.enrichFetchPending = false
    m.enrichItemId = ""
    m.trailerRows = []
    m.extrasRows = []
    m.castRows = []
    m.trailersButton = { visible: false }
    m.extrasButton = { visible: false }
    m.castButton = { visible: false }
    m.detailPanelOpen = ""
    m.actionFocus = "none"
    m.similarItems = []
    m.similarGrid = {}                  ' the DetailSceneYear door precedent
                                        ' (a plain AA accepts the .content
                                        ' write; CreateObject roSGNode
                                        ' PosterGrid is not mocked here)
    m.similarPanel = { visible: false }
end function

' ---------------------------------------------------------------- leg 1
sub TestEnrichChainOpensThroughDoor()
    NewChainSceneState()
    LoadAdditionalData()
    assertTrue(m.enrichFetchPending, "chain owns the door while legs run")
    assertEqual(m.enrichItemId, "abc123", "leg answers are stamped to this item")
    assertEqual(m.enrichQueue.Count(), 2, "first leg popped at dispatch")
    assertEqual(m.apiTask.request.op, "getItemSimilar", "similar dispatches first")
    assertEqual(m.apiTask.control, "run", "the leg ran through the door")
    assertTrue(m.mutationPending, "the shared door is held (CR-1 serialization law)")
    print "TestEnrichChainOpensThroughDoor passed"
end sub

' ---------------------------------------------------------------- leg 2
sub TestEnrichChainStaleStopsHiddenAtOpen()
    NewChainSceneState()
    ' A re-issued LoadItem over the same node: the previous item's stops
    ' must never survive into the new chain (the reuse law).
    m.trailerRows = ["Official Trailer"]
    m.extrasRows = ["Set Tour"]
    m.trailersButton.visible = true
    m.extrasButton.visible = true
    LoadAdditionalData()
    assertEqual(m.trailerRows.Count(), 0, "stale trailer rows cleared at open")
    assertEqual(m.extrasRows.Count(), 0, "stale extras rows cleared at open")
    assertFalse(m.trailersButton.visible, "trailer stop re-hidden")
    assertFalse(m.extrasButton.visible, "extras stop re-hidden")
    print "TestEnrichChainStaleStopsHiddenAtOpen passed"
end sub

' ---------------------------------------------------------------- leg 3
sub TestEnrichChainRefusedByBusyDoorUnwinds()
    NewChainSceneState()
    m.mutationPending = true
    m.apiTask.request = { op: "untouched" }
    LoadAdditionalData()
    assertFalse(m.enrichFetchPending, "a refused open leaves no chain")
    assertEqual(m.enrichQueue.Count(), 0, "refused open keeps no queue")
    assertEqual(m.enrichItemId, "", "refused open keeps no stamp")
    assertEqual(m.apiTask.request.op, "untouched", "the busy mutation's request was never overwritten")
    print "TestEnrichChainRefusedByBusyDoorUnwinds passed"
end sub

' ---------------------------------------------------------------- leg 4
sub TestAdvanceDrainsLegsInOrderAndCloses()
    NewChainSceneState()
    m.enrichQueue = BuildEnrichmentRequests("abc123")
    m.enrichItemId = "abc123"
    m.enrichFetchPending = true
    assertTrue(AdvanceEnrichmentLeg(), "first leg dispatches")
    assertEqual(m.apiTask.request.op, "getItemSimilar", "similar leads the queue")
    ' Each dispatch latches the shared mutation door; the response arm's
    ' EndMutation-before-advance law is what frees the next leg on device,
    ' so the test clears the door between legs the same way.
    m.mutationPending = false
    assertTrue(AdvanceEnrichmentLeg(), "trailers leg dispatches")
    assertEqual(m.apiTask.request.op, "getItemTrailers", "trailers follows similar")
    m.mutationPending = false
    assertTrue(AdvanceEnrichmentLeg(), "extras leg dispatches")
    assertEqual(m.apiTask.request.op, "getItemExtras", "extras follows trailers")
    ' The queue is empty now: the close is a clean chain end (returns true),
    ' not a refusal, and the door comes back for user mutations.
    m.mutationPending = false
    assertTrue(AdvanceEnrichmentLeg(), "drained chain closes with a true")
    assertFalse(m.enrichFetchPending, "closed chain releases the pending latch")
    assertEqual(m.enrichItemId, "", "closed chain drops the stamp")
    print "TestAdvanceDrainsLegsInOrderAndCloses passed"
end sub

' ---------------------------------------------------------------- leg 5
sub TestHandleArmRefusesStrays()
    NewChainSceneState()
    m.enrichQueue = BuildEnrichmentRequests("abc123")
    ' No pending latch: a stray answer (post-teardown) must not publish.
    consumed = HandleEnrichmentArm("getItemTrailers", true, { trailers: [{title: "Late"}], count: 1 })
    assertFalse(consumed, "stray answer is refused")
    assertEqual(m.trailerRows.Count(), 0, "refused answer publishes nothing")
    assertFalse(m.trailersButton.visible, "refused answer creates no stop")

    ' Stamp mismatch: the chain belongs to another item.
    m.enrichFetchPending = true
    m.enrichItemId = "other-item"
    consumed = HandleEnrichmentArm("getItemExtras", true, { extras: [{title: "Wrong item"}], count: 1 })
    assertFalse(consumed, "stamped-stray answer is refused")
    assertEqual(m.extrasRows.Count(), 0, "refused extras publishes nothing")

    ' Unknown op: never a chain leg.
    m.enrichItemId = "abc123"
    assertFalse(HandleEnrichmentArm("getItemMarkers", true, {}), "markers is not an enrichment arm")
    print "TestHandleArmRefusesStrays passed"
end sub

' ---------------------------------------------------------------- leg 6
sub TestHandleArmTrailersBuildsStop()
    NewChainSceneState()
    m.enrichQueue = BuildEnrichmentRequests("abc123")
    m.enrichItemId = "abc123"
    m.enrichFetchPending = true
    consumed = HandleEnrichmentArm("getItemTrailers", true, { trailers: [{id: "t1", title: "Official Trailer", duration: 61, quality: 1080}, {id: "t2", title: "Teaser", duration: 0, quality: 0}], count: 2 })
    assertTrue(consumed, "trailers leg consumed")
    assertEqual(m.trailerRows.Count(), 2, "two labeled rows")
    assertEqual(m.trailerRows[0], "Official Trailer · 1:01 · 1080p", "row label rides the pure formatter")
    assertEqual(m.trailerRows[1], "Teaser", "unknown duration/quality drop segments")
    ' [S-roku-011 phlix-roku-011] The rows still land (the parser law is
    ' unchanged) but the stop stays HIDDEN: a section earns a strip stop only
    ' with rows AND a real row action, and trailer rows carry none. Pre-law
    ' this leg asserted the visible opposite — the bait the finding convicted.
    assertFalse(m.trailersButton.visible, "rows land but the no-action stop stays hidden")
    print "TestHandleArmTrailersBuildsStop passed"
end sub

' ---------------------------------------------------------------- leg 7
sub TestHandleArmExtrasTwinAndFailure()
    NewChainSceneState()
    m.enrichQueue = BuildEnrichmentRequests("abc123")
    m.enrichItemId = "abc123"
    m.enrichFetchPending = true
    consumed = HandleEnrichmentArm("getItemExtras", true, { extras: [{id: "e1", title: "Set Tour", type: "featurette", duration: 245, quality: 720}], count: 1 })
    assertTrue(consumed, "extras leg consumed")
    assertEqual(m.extrasRows[0], "Set Tour · 4:05 · 720p", "extras label formats identically (type stays unprefixed prose)")
    ' [S-roku-011 phlix-roku-011] Extras twin of the trailers hide law: the
    ' rows land, the stop stays hidden (no playable carrier on the wire).
    assertFalse(m.extrasButton.visible, "extras rows land but the no-action stop stays hidden")

    ' A failed leg lands nothing and keeps the stop hidden — the chain
    ' still advances (the caller owns the advance), but never lies.
    m.extrasRows = []
    m.extrasButton.visible = false
    consumed = HandleEnrichmentArm("getItemExtras", false, invalid)
    assertTrue(consumed, "a failed extras leg is still this chain's answer")
    assertEqual(m.extrasRows.Count(), 0, "failure publishes nothing")
    assertFalse(m.extrasButton.visible, "failure leaves no phantom stop")
    print "TestHandleArmExtrasTwinAndFailure passed"
end sub

' ---------------------------------------------------------------- leg 8
sub TestHandleArmSimilarKeepsDisplayLaw()
    NewChainSceneState()
    m.enrichQueue = BuildEnrichmentRequests("abc123")
    m.enrichItemId = "abc123"
    m.enrichFetchPending = true
    consumed = HandleEnrichmentArm("getItemSimilar", true, { items: [{id: "s1", title: "Similar One", year: 1998}] })
    assertTrue(consumed, "similar leg consumed")
    assertTrue(m.similarItems <> invalid and m.similarItems.Count() = 1, "the envelope unwrap still lands items")
    ' Bare-array variant (the pre-existing tolerance in the arm).
    consumed = HandleEnrichmentArm("getItemSimilar", true, [{id: "s2", title: "Similar Two"}])
    assertTrue(consumed, "bare array still consumed")
    assertTrue(m.similarItems <> invalid and m.similarItems.Count() = 1, "bare-array passthrough intact")
    print "TestHandleArmSimilarKeepsDisplayLaw passed"
end sub

' ---------------------------------------------------------------- leg 9
sub TestApplyDetailSectionStopsCast()
    NewChainSceneState()
    m.item = { cast: [{name: "Alice", role: "Director"}], crew: [] }
    ApplyDetailSectionStops()
    assertEqual(m.castRows.Count(), 1, "cast row built from the detail payload")
    assertEqual(m.castRows[0], "Alice · Director", "label shape")
    assertTrue(m.castButton.visible, "a populated cast opens its stop with no fetch")

    m.item = { cast: [], crew: [{name: "Cara", job: "Writer"}] }
    ApplyDetailSectionStops()
    assertEqual(m.castRows.Count(), 1, "crew alone still surfaces")
    assertEqual(m.castRows[0], "Cara · Writer", "crew joins name and job")

    m.item = {}
    ApplyDetailSectionStops()
    assertEqual(m.castRows.Count(), 0, "pre-law row: no cast/crew keys is honest-empty")
    assertFalse(m.castButton.visible, "empty detail payload keeps the stop hidden")
    print "TestApplyDetailSectionStopsCast passed"
end sub

' ---------------------------------------------------------------- leg 10
sub TestStripRowDetailsVisibilityFilter()
    NewChainSceneState()
    row = StripRowDetails()
    assertEqual(row.Count(), 0, "all-hidden details row is empty")
    m.trailersButton.visible = true
    m.castButton.visible = true
    row = StripRowDetails()
    assertEqual(row.Count(), 2, "visible stops join")
    assertEqual(row[0], "trailers", "trailers leads the row")
    assertEqual(row[1], "cast", "extras hidden is skipped")
    ' The scene StopButton map must resolve every row name to a node.
    assertTrue(StripButton("trailers") <> invalid, "trailers resolves")
    assertTrue(StripButton("extras") <> invalid, "extras resolves")
    assertTrue(StripButton("cast") <> invalid, "cast resolves")
    print "TestStripRowDetailsVisibilityFilter passed"
end sub

' ---------------------------------------------------------------- leg 11
sub TestPanelHandlersRefuseEmptyAndReentrant()
    NewChainSceneState()
    ' Empty landing: the button is hidden, and the handler still guards.
    OnTrailersPressed()
    assertEqual(m.detailPanelOpen, "", "no panel opens over zero rows")
    assertEqual(m.actionFocus, "none", "mode unchanged")

    m.extrasRows = ["Set Tour"]
    m.detailPanelOpen = "extras"
    m.actionFocus = "detailPanel"
    OnExtrasPressed()
    assertEqual(m.detailPanelOpen, "extras", "re-entrant press while open is refused")
    print "TestPanelHandlersRefuseEmptyAndReentrant passed"
end sub

' ---------------------------------------------------------------- leg 12
' [S-roku-057 phlix-roku-066] The cast panel rebuilds its ContentNode tree
' from the CURRENT m.castRows on every open, so a re-open cannot show a
' stale node. The pre-law shape (rows built once at load and cached on the
' panel) would answer leg 1 with the ORIGINAL count/titles after the rows
' changed — both directions are convicted here: grow (1 -> 2) and shrink
' (2 -> 1, the no-leftover arm a cached tree can never pass). The residual
' staleness vector is pinned in the ShowDetailSectionPanel docblock (the
' rows are the scene-load snapshot; a server change surfaces on the next
' scene entry), so this leg pins the surface half: open == current rows.
' Panel/list/title ride hand-built fakes (the house idiom) while the
' content tree is a REAL brs node — the w12L3-R3 door supports
' CreateChild/GetChild/GetChildCount/property get+set headless. The title
' fake stays invalid: Translate's LoadLocaleStrings._loaded function-object
' state is the documented brs gap (EXCLUDED_TESTS family), and the product
' guards `if title <> invalid` — the heading half is CHECK113's static leg,
' the rebuild law lives entirely in the content tree.
sub TestCastPanelRebuildsOnReopen()
    NewChainSceneState()
    m.castPanel = { visible: false }
    m.castPanelTitle = invalid
    m.castList = {
        content: invalid
        SetFocus: sub(on as Boolean)
        end sub
    }
    ' CloseDetailSectionPanel's focus-return falls through to m.top when the
    ' strip button is hidden (the state factory's castButton.visible=false);
    ' the top fake keeps that branch headless-runnable.
    m.top = {
        SetFocus: sub(on as Boolean)
        end sub
    }

    ' First open: one row.
    m.castRows = ["Alice · Director"]
    ShowDetailSectionPanel("cast")
    assertTrue(m.castPanel.visible, "panel opens")
    assertEqual(m.detailPanelOpen, "cast", "the open stamp names the panel")
    first = m.castList.content
    assertTrue(first <> invalid, "content tree built on open")
    assertEqual(first.GetChildCount(), 1, "one row, one node")
    assertEqual(first.GetChild(0).Title, "Alice · Director", "row label rides the node")
    assertEqual(first.GetChild(0).accessibleLabel, "Alice · Director", "accessibleLabel too (chrome law)")

    ' Close, rows change (the next ApplyDetailSectionStops pass over a
    ' fresher payload), re-open: the tree must show the NEW rows.
    CloseDetailSectionPanel()
    assertFalse(m.castPanel.visible, "close hides the panel")
    m.castRows = ["Alice · Director", "Bob · Actor"]
    ShowDetailSectionPanel("cast")
    second = m.castList.content
    assertEqual(second.GetChildCount(), 2, "re-open rebuilt: grew 1 -> 2")
    assertEqual(second.GetChild(1).Title, "Bob · Actor", "the new row is present")

    ' Shrink arm: a cached tree would keep the second node alive.
    CloseDetailSectionPanel()
    m.castRows = ["Cara · Writer"]
    ShowDetailSectionPanel("cast")
    third = m.castList.content
    assertEqual(third.GetChildCount(), 1, "re-open rebuilt: shrank 2 -> 1, no stale leftover")
    assertEqual(third.GetChild(0).Title, "Cara · Writer", "current label only")
    print "TestCastPanelRebuildsOnReopen passed"
end sub

' ---------------------------------------------------------------- leg 13
' [S-roku-011 phlix-roku-011] The honest-hide law, both halves. A section
' earns a strip stop only when it has rows AND its rows carry a real action
' (SectionHasRows + SectionHasRowAction). Trailer/extra rows are TMDB links
' and server-local file paths with media_extras UUID ids — no playable
' carrier exists on the Roku, so the panels are hidden rather than left as a
' focusable list whose OK does nothing (the dead-end bait the finding
' convicted). The two-gate law is asserted where the old single gate was:
' rows land (the parsers are untouched) yet the stop stays invisible, and the
' panel refuses at its own door so no caller can re-grow the bait behind the
' hidden button.
sub TestTrailersExtrasHonestHide()
    NewChainSceneState()

    ' Gate 1 at the stop: rows present, but no action => no visible stop.
    m.trailerRows = ["Official Trailer"]
    m.extrasRows = ["Set Tour"]
    ApplyDetailSectionStops()
    assertFalse(m.trailersButton.visible, "trailers stop stays hidden with rows loaded")
    assertFalse(m.extrasButton.visible, "extras stop stays hidden with rows loaded")

    ' Gate 2 at the panel door: even a direct call cannot open it.
    m.trailersPanel = { visible: false }
    m.trailersPanelTitle = invalid
    m.trailersList = {
        content: invalid
        SetFocus: sub(on as Boolean)
        end sub
    }
    ShowDetailSectionPanel("trailers")
    assertFalse(m.trailersPanel.visible, "trailers panel refuses to open")
    assertEqual(m.detailPanelOpen, "", "no open stamp on a refused panel")
    assertEqual(m.actionFocus, "none", "mode unchanged by a refused panel")
    assertTrue(m.trailersList.content = invalid, "no ContentNode tree built behind the gate")
    print "TestTrailersExtrasHonestHide passed"
end sub
