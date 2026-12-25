'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' tests/unit/MusicQueueLaws.test.brs

' ===============================================================
' S-roku-030 [phlix-roku-034] — the client-side music queue's laws,
' all of them pure functions in source/lib/MusicQueue.brs, convicted
' through the symbol index (the MarkerLaws / CollectionPickerLaws
' precedent: no component door, no Translate — pure law only).
'
' The seat's acceptance, leg by leg:
'   - content sequence advances on completion  -> TestNextWalksLinearly-
'     NoWrap + TestFinishedGateTable (the ONLY state that advances is the
'     natural end; the stopped/playing/paused chatter and the user's BACK
'     never do), plus TestPausedTailResumesThroughQueue for the seam.
'   - append honored  -> TestAppendNextJoinLane / TestAppendNextUnplayed-
'     Queue / TestAppendNextSpentCursorGrowsTail / TestAppendTail.
'   - shuffle honored -> TestShuffleWithDeterministicPicker (the cursor row
'     never moves, the multiset survives), TestShuffleMalformedPicker-
'     FallsBackToStart (totality) and TestShuffleEmptyAndSingleTail.
'   - single-track path unchanged -> TestTrackLaneTable (no live queue
'     answers "single") + TestTapRebuildTable.
'   - the boxed-shape belt every row read rides -> TestRowIdBeltShapes.
'
' The shuffle picker is INJECTED (ShuffleWith), never the device RNG:
' the Rnd call rides only the Shuffle default arm, so no leg here touches
' an interpreter-builtin the headless run cannot answer.
'
' Each sub ends with its 'TestXxx passed' trailer; the suite is
' TRAILER_REQUIRED-armed by default (the opt-OUT door since S-roku-037).
' ===============================================================

' THE FIXTURE FACTORY, not a test leg: a picker AA answering one fixed
' value, so the shuffle law is convicted against a deterministic oracle
' instead of a device RNG. Helpers print no trailer (the MarkerWireRow
' precedent in the same file class).
function FixedPicker(value as Object) as Object
    return {
        pick: function(spread as Integer) as Object
            return FixedPickerValue()
        end function
    }
end function

' The fixed answer the factory above closes over. BrightScript has no
' module-level state, so the value rides the thread-global AA: the legs set
' it through SetFixedPickerValue immediately before the shuffle they pin.
function FixedPickerValue() as Object
    g = GetGlobalAA()
    if g.phlixTestFixedPickerValue = invalid then return invalid
    return g.phlixTestFixedPickerValue
end function

sub SetFixedPickerValue(value as Object)
    g = GetGlobalAA()
    g.phlixTestFixedPickerValue = value
end sub

' Count how many rows of the id list equal id (the multiset-survival oracle
' for the shuffle legs — no array-equality operator exists in BrightScript).
function CountId(qlist as Object, id as String) as Integer
    n = 0
    for each row in qlist
        if row = id then n = n + 1
    end for
    return n
end function

sub TestResetCopiesRowsAndRefusesInvalidMembers()
    q = MusicQueue()
    q.Reset(["a", invalid, "b"])
    assertEqual(q.Count(), 2, "invalid members are refused at the door")
    assertEqual(q.IdsOrdered()[0], "a", "order preserved (leg 0)")
    assertEqual(q.IdsOrdered()[1], "b", "order preserved (leg 1)")
    assertTrue(q.Active(), "rows in it means the queue is live")
    assertEqual(q.Remaining(), 2, "an unplayed queue is all remaining")
    assertEqual(q.Current(), invalid, "the cursor is unplayed until the first launch")
    print "TestResetCopiesRowsAndRefusesInvalidMembers passed"
end sub

sub TestResetRefusesNonArrayPayloads()
    ' A hostile Reset argument must never abort the scene's tap handler:
    ' only an roArray seeds the sequence.
    q = MusicQueue()
    q.Reset(invalid)
    assertEqual(q.Count(), 0, "invalid seeds nothing")
    q.Reset("a")
    assertEqual(q.Count(), 0, "a bare string is not a list")
    q.Reset(7)
    assertEqual(q.Count(), 0, "a boxed number is not a list")
    assertFalse(q.Active(), "a queue of nothing is not live")
    print "TestResetRefusesNonArrayPayloads passed"
end sub

sub TestAppendTailAndAppendAll()
    q = MusicQueue()
    q.Reset(["a"])
    q.Append("b")
    assertEqual(q.Count(), 2, "append grows the tail")
    assertEqual(q.IdsOrdered()[1], "b", "the new row is last")
    q.Append(invalid)
    assertEqual(q.Count(), 2, "an invalid row never joins")
    q.AppendAll(["c", invalid, "d"])
    assertEqual(q.Count(), 4, "AppendAll refuses invalid members too")
    assertEqual(q.IdsOrdered()[3], "d", "tail order preserved")
    print "TestAppendTailAndAppendAll passed"
end sub

sub TestAppendNextJoinLane()
    ' The append lane's law: the tapped row plays NOW and the unplayed tail
    ' continues behind it — so it lands immediately after the cursor, and
    ' the cursor parks on it.
    q = MusicQueue()
    q.Reset(["a", "b", "c"])
    assertEqual(q.Next(), "a", "the run launches its head")
    assertEqual(q.AppendNext("new"), 1, "the join parks the cursor at index 1")
    assertEqual(q.Count(), 4, "the tail grew by one")
    assertEqual(q.IdsOrdered()[0], "a", "the playing row keeps its seat")
    assertEqual(q.IdsOrdered()[1], "new", "the joined row sits behind it")
    assertEqual(q.IdsOrdered()[2], "b", "the old tail shifted back")
    assertEqual(q.Current(), "new", "the cursor is the joined row")
    assertEqual(q.Remaining(), 2, "b then c still owe playback")
    assertEqual(q.Next(), "b", "the sequence continues through the old tail")
    print "TestAppendNextJoinLane passed"
end sub

sub TestAppendNextUnplayedQueueGrowsAtHead()
    ' Cursor before the head (seeded, not yet launched): the join is the
    ' head, so the tapped row is the one that plays first.
    q = MusicQueue()
    q.Reset(["a", "b"])
    assertEqual(q.AppendNext("new"), 0, "parked at the head")
    assertEqual(q.IdsOrdered()[0], "new", "the join leads the sequence")
    assertEqual(q.Current(), "new", "the cursor IS the join — it is what launches")
    assertEqual(q.Remaining(), 2, "the old head and tail still owe playback")
    assertEqual(q.Next(), "a", "and the run continues into them")
    print "TestAppendNextUnplayedQueueGrowsAtHead passed"
end sub

sub TestAppendNextSpentCursorGrowsAtTail()
    ' A spent sequence (cursor on the last row) grows at the tail — the
    ' join is the only row left, and it becomes the cursor.
    q = MusicQueue()
    q.Reset(["a"])
    assertEqual(q.Next(), "a", "the run launches the head")
    assertEqual(q.Next(), invalid, "the sequence is spent")
    assertEqual(q.AppendNext("z"), 1, "the join lands at the tail")
    assertEqual(q.IdsOrdered()[1], "z", "tail order")
    assertEqual(q.Current(), "z", "the joined row is the cursor")
    assertEqual(q.Remaining(), 0, "nothing else owes playback")
    print "TestAppendNextSpentCursorGrowsAtTail passed"
end sub

sub TestAppendNextRefusesInvalidRow()
    q = MusicQueue()
    q.Reset(["a"])
    assertEqual(q.AppendNext(invalid), -1, "an invalid row is refused")
    assertEqual(q.Count(), 1, "nothing moved")
    assertEqual(q.Current(), invalid, "the cursor stayed unplayed...")
    assertEqual(q.Remaining(), 1, "...and the tail is intact")
    print "TestAppendNextRefusesInvalidRow passed"
end sub

sub TestNextWalksLinearlyNoWrap()
    ' The completion advance: head first, one row per natural end, then
    ' honest exhaustion (never a wrap back to the head).
    q = MusicQueue()
    q.Reset(["a", "b"])
    assertEqual(q.Next(), "a", "unplayed door lands on the first row")
    assertEqual(q.Next(), "b", "the second completion lands on the second")
    assertEqual(q.Next(), invalid, "the tail answers invalid - the album finished")
    assertEqual(q.Remaining(), 0, "nothing left to play")
    assertTrue(q.Active(), "spent is not the same as empty (the caller clears)")
    print "TestNextWalksLinearlyNoWrap passed"
end sub

sub TestNextOnEmptyQueueAnswersInvalid()
    q = MusicQueue()
    assertEqual(q.Next(), invalid, "no rows, no next")
    assertEqual(q.Current(), invalid, "and no cursor")
    print "TestNextOnEmptyQueueAnswersInvalid passed"
end sub

sub TestClearResetsCursor()
    q = MusicQueue()
    q.Reset(["a", "b"])
    q.Next()
    q.Clear()
    assertEqual(q.Count(), 0, "cleared")
    assertFalse(q.Active(), "a cleared queue is not live — the next tap seeds fresh")
    assertEqual(q.Remaining(), 0, "no tail")
    assertEqual(q.Next(), invalid, "and nothing to advance into")
    print "TestClearResetsCursor passed"
end sub

sub TestFinishedGateTable()
    ' ONLY the natural end advances. "stopped" is the loud refusal: the
    ' finished arm reports a stop right before it fires, so a stopped-driven
    ' advance would skip every row in double time.
    assertTrue(MusicQueueAdvancesOnState("finished"), "the natural end advances")
    assertFalse(MusicQueueAdvancesOnState("stopped"), "the stop that follows it never advances")
    assertFalse(MusicQueueAdvancesOnState("playing"), "the start of an item never advances")
    assertFalse(MusicQueueAdvancesOnState("paused"), "a pause never advances")
    assertFalse(MusicQueueAdvancesOnState("buffering"), "buffering never advances")
    assertFalse(MusicQueueAdvancesOnState(""), "the empty answer never advances")
    assertFalse(MusicQueueAdvancesOnState(invalid), "invalid never advances")
    assertFalse(MusicQueueAdvancesOnState(1), "a boxed number is not a state")
    print "TestFinishedGateTable passed"
end sub

sub TestTapRebuildTable()
    ' The album-tap law: rebuild unless the queue is live AND carries the
    ' tapped row (that tap resumes the tail from the row).
    assertTrue(MusicQueueTapRebuilds(false, false), "no live queue: seed one")
    assertTrue(MusicQueueTapRebuilds(false, true), "a dead queue cannot be resumed")
    assertTrue(MusicQueueTapRebuilds(true, false), "a row outside the sequence starts a new one")
    assertFalse(MusicQueueTapRebuilds(true, true), "a row inside the live sequence RESUMES it")
    print "TestTapRebuildTable passed"
end sub

sub TestTrackLaneTable()
    ' The acceptance's unchanged path: with no live queue a track tap is
    ' exactly the shipped single-track play.
    assertEqual(MusicQueueTrackLane(false), "single", "no queue: single-track, byte-unchanged")
    assertEqual(MusicQueueTrackLane(true), "append", "live queue: the tap joins it")
    print "TestTrackLaneTable passed"
end sub

sub TestRowIdBeltShapes()
    ' The single row-id read: both row shapes speak one language and every
    ' hostile shape answers "" (never an abort, never a lie).
    assertEqual(MusicQueueRowId("abc"), "abc", "an id-string row")
    assertEqual(MusicQueueRowId({ id: "abc" }), "abc", "a wire row carrying id")
    ' (The belt's own return is as-Object and its String test inlined —
    ' routing the lift through TextOrEmpty re-opens the documented brs
    ' roString-through-typed-String wall (TrackStringifyId family,
    ' Utilities.brs:2605) INSIDE the belt and would make every walk that
    ' touches one id vacuous. MusicQueueRowId's docblock carries the law.)
    assertEqual(MusicQueueRowId({ id: 5 }), "", "a boxed-number id is refused")
    assertEqual(MusicQueueRowId({ id: 5 }), "", "a boxed-number id is refused")
    assertEqual(MusicQueueRowId({}), "", "no id key")
    assertEqual(MusicQueueRowId({ id: invalid }), "", "an invalid id")
    assertEqual(MusicQueueRowId({ id: 5.5 }), "", "a Float id is refused")
    assertEqual(MusicQueueRowId(invalid), "", "invalid row")
    assertEqual(MusicQueueRowId(["a"]), "", "an array row has no member to read")
    assertEqual(MusicQueueRowId(7), "", "a boxed number is not a row")
    assertEqual(MusicQueueRowId("a b"), "a b", "a real string passes byte-identical")
    print "TestRowIdBeltShapes passed"
end sub

sub TestContainsAndSeekToIdWalkWireRows()
    ' The album seeds id strings; the track-list append lane pushes whole
    ' wire rows — Contains/SeekToId resolve both through the same belt.
    q = MusicQueue()
    q.Reset([{ id: "a" }, { id: "b" }])
    assertTrue(q.Contains("b"), "the id is found in AA rows")
    assertFalse(q.Contains("zz"), "and an unknown id is not")
    assertFalse(q.Contains(""), "the empty id never matches")
    sought = q.SeekToId("b")
    assertTrue(sought <> invalid, "the seek answers the row")
    assertEqual(sought.id, "b", "the answered row is the sought one")
    assertEqual(q.Current().id, "b", "and the cursor parks on it")
    assertEqual(q.SeekToId("nope"), invalid, "an unknown id refuses")
    assertEqual(q.Current().id, "b", "the refused seek left the cursor alone")
    print "TestContainsAndSeekToIdWalkWireRows passed"
end sub

sub TestSeekToIndexRangeGuard()
    q = MusicQueue()
    q.Reset(["a", "b"])
    assertEqual(q.SeekToIndex(5), invalid, "past the tail refuses")
    assertEqual(q.SeekToIndex(-1), invalid, "before the head refuses")
    assertEqual(q.Current(), invalid, "and the cursor never moved")
    assertEqual(q.SeekToIndex(1), "b", "an in-range seek parks")
    assertEqual(q.Remaining(), 0, "the tail behind it is empty")
    print "TestSeekToIndexRangeGuard passed"
end sub

sub TestShuffleWithDeterministicPickerKeepsCursorRow()
    ' The shuffle law over the NOT-YET-PLAYED tail: the cursor row never
    ' moves (what is playing now cannot be re-ordered away), the multiset
    ' survives, and the tail genuinely reorders. Picker pinned to 0 makes
    ' the walk deterministic: 1,2,3,4,5 -> 1,3,4,5,2.
    q = MusicQueue()
    q.Reset(["1", "2", "3", "4", "5"])
    assertEqual(q.Next(), "1", "the head is playing")
    SetFixedPickerValue(0)
    q.ShuffleWith(FixedPicker(0))
    ids = q.IdsOrdered()
    assertEqual(ids.Count(), 5, "no row was dropped or duplicated")
    assertEqual(ids[0], "1", "the cursor row stayed put")
    assertEqual(ids[1], "3", "the tail reordered (leg 1)")
    assertEqual(ids[2], "4", "the tail reordered (leg 2)")
    assertEqual(ids[3], "5", "the tail reordered (leg 3)")
    assertEqual(ids[4], "2", "the tail reordered (leg 4)")
    assertEqual(CountId(ids, "2"), 1, "multiset survives (2)")
    assertEqual(CountId(ids, "5"), 1, "multiset survives (5)")
    assertEqual(q.Current(), "1", "and the cursor still reads the playing row")
    print "TestShuffleWithDeterministicPickerKeepsCursorRow passed"
end sub

sub TestShuffleUnplayedCoversWholeList()
    ' With no cursor yet, the whole sequence is the not-yet-played tail.
    ' Deterministic picker 0 over 1,2,3: i=2 swaps with 0 -> 3,2,1;
    ' i=1 swaps with 0 -> 2,3,1.
    q = MusicQueue()
    q.Reset(["1", "2", "3"])
    SetFixedPickerValue(0)
    q.ShuffleWith(FixedPicker(0))
    ids = q.IdsOrdered()
    assertEqual(ids[0], "2", "whole-list shuffle (leg 0)")
    assertEqual(ids[1], "3", "whole-list shuffle (leg 1)")
    assertEqual(ids[2], "1", "whole-list shuffle (leg 2)")
    assertEqual(q.Remaining(), 3, "everything still owes playback")
    print "TestShuffleUnplayedCoversWholeList passed"
end sub

sub TestShuffleMalformedPickerFallsBackToStart()
    ' Totality: an invalid / out-of-range pick degrades to the start slot —
    ' the shuffle still runs, never aborts, never loses a row.
    q = MusicQueue()
    q.Reset(["1", "2", "3"])
    SetFixedPickerValue(invalid)
    q.ShuffleWith(FixedPicker(invalid))
    idsA = q.IdsOrdered()
    assertEqual(idsA[0], "2", "invalid pick falls back to start (leg 0)")
    assertEqual(idsA[1], "3", "invalid pick falls back to start (leg 1)")
    assertEqual(idsA[2], "1", "invalid pick falls back to start (leg 2)")

    q.Reset(["1", "2", "3"])
    SetFixedPickerValue(99)
    q.ShuffleWith(FixedPicker(99))
    idsB = q.IdsOrdered()
    assertEqual(idsB[0], "2", "an over-spread pick falls back too")
    assertEqual(idsB.Count(), 3, "and the sequence is intact")

    q.Reset(["1", "2", "3"])
    SetFixedPickerValue(-3)
    q.ShuffleWith(FixedPicker(-3))
    idsC = q.IdsOrdered()
    assertEqual(idsC[0], "2", "a negative pick falls back too")

    q.Reset(["1", "2", "3"])
    SetFixedPickerValue("0")
    q.ShuffleWith(FixedPicker("0"))
    idsD = q.IdsOrdered()
    assertEqual(idsD[0], "2", "a QUOTED number is not a pick — it falls back")
    print "TestShuffleMalformedPickerFallsBackToStart passed"
end sub

sub TestShuffleWithNoPickerIsANoOp()
    ' A missing oracle cannot reorder anything (the guard, not a crash).
    q = MusicQueue()
    q.Reset(["1", "2", "3"])
    q.ShuffleWith(invalid)
    ids = q.IdsOrdered()
    assertEqual(ids[0], "1", "order untouched (leg 0)")
    assertEqual(ids[2], "3", "order untouched (leg 2)")
    print "TestShuffleWithNoPickerIsANoOp passed"
end sub

sub TestShuffleEmptyAndSingleTail()
    q = MusicQueue()
    SetFixedPickerValue(0)
    q.ShuffleWith(FixedPicker(0))
    assertEqual(q.Count(), 0, "an empty queue survives the shuffle")
    q.Reset(["only"])
    q.ShuffleWith(FixedPicker(0))
    assertEqual(q.IdsOrdered()[0], "only", "a one-row sequence cannot be reordered")
    assertEqual(q.Count(), 1, "and never grows")
    print "TestShuffleEmptyAndSingleTail passed"
end sub

sub TestPausedTailResumesThroughQueue()
    ' The seam the seat's NOTE calls device-inherent, expressed as the pure
    ' state it leaves behind: BACK on the player pauses (the queue is NOT
    ' cleared), a tap on a row the sequence carries resumes the tail from
    ' that row, and a MusicScene append lands behind it.
    q = MusicQueue()
    q.Reset(["t1", "t2", "t3"])
    assertEqual(q.Next(), "t1", "the album run starts")
    ' (BACK: the child player closed; the queue survived untouched.)
    assertTrue(q.Active(), "pause leaves the sequence live")
    assertFalse(MusicQueueTapRebuilds(q.Active(), q.Contains("t2")), "t2 is part of the run — resume it")
    assertEqual(q.SeekToId("t2"), "t2", "the tap parks the cursor on t2")
    assertEqual(q.Remaining(), 1, "t3 still owes playback")
    assertEqual(q.AppendNext("extra"), 2, "a track-list tap joins behind the resumed row")
    assertEqual(q.IdsOrdered()[2], "extra", "joined at the AppendNext point")
    assertEqual(q.IdsOrdered()[3], "t3", "the album tail follows it")
    assertEqual(q.Current(), "extra", "the join is the cursor — it plays now")
    assertEqual(q.Next(), "t3", "and the run continues back into the album tail")
    assertEqual(q.Next(), invalid, "then the run is spent")
    print "TestPausedTailResumesThroughQueue passed"
end sub

sub TestSingletonSharesOneSequencePerThread()
    ' GetMusicQueue mirrors Storage(): the instance rides GetGlobalAA(), so
    ' every caller on the thread sees the SAME sequence — that is how the
    ' album scene's run survives into the music scene's append lane.
    a = GetMusicQueue()
    b = GetMusicQueue()
    a.Clear()
    a.Reset(["s1", "s2"])
    assertEqual(b.Count(), 2, "the second handle reads the first one's rows")
    b.Append("s3")
    assertEqual(a.Count(), 3, "and the first sees the second's append")
    assertEqual(a.IdsOrdered()[2], "s3", "shared tail order")
    a.Clear()
    assertEqual(b.Count(), 0, "the clear is shared too")
    print "TestSingletonSharesOneSequencePerThread passed"
end sub
