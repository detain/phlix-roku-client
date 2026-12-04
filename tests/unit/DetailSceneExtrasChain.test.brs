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
    assertTrue(m.trailersButton.visible, "non-empty landing opens the stop")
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
    assertTrue(m.extrasButton.visible, "extras stop opens")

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
