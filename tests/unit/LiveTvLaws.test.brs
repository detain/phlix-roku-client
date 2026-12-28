' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/LiveTvLaws.test.brs

' ===========================================
' [S-roku-39 phlix-roku-043 / phlix-roku-073] Live-TV DVR write + playback
' laws - unit tests
'
' The recordings/guide screens shipped as READ-ONLY inert views: the server's
' recording/series-rule API is fully routed (all four pairs live in the
' vendored tests/fixtures/server-route-manifest.json) and a COMPLETED
' recording is a registered media_items row (RecordingMediaRegistrar), but
' the TV could neither watch one nor write one. This suite pins the PURE law
' module the scenes + task drive: the playback gate (status "completed" + an
' IsSafeContentId media_item_id), the delete-id read (recording_id UUID, NOT
' the internal int id - Recorder::deleteRecording keys the lookup on the
' UUID), the schedule/series-rule body builders, the deletable table, the
' task-thread write-shape guard and the op membership. Request-shape pins
' live HERE, never against ApiClient (its function-object state is
' brs-excluded - the DeviceSessionsLaws/MarkerLaws precedent).
'
' Translate() crashes the headless interpreter, so NOTHING here touches the
' catalog path - copy composes in the scenes; LAW lives here. Every leg
' reaches its 'passed' trailer; the suite is opted into
' TRAILER_REQUIRED_SUITES.
' ===========================================

sub TestLiveTvWriteOpMembership()
    ' Exactly the four mutation names the task dispatches are members; read
    ' ops ride ListTask or their plain arms and NEVER this law.
    assertTrue(LiveTvWriteOp("createLiveTvRecording"), "recording create")
    assertTrue(LiveTvWriteOp("deleteLiveTvRecording"), "recording delete")
    assertTrue(LiveTvWriteOp("createLiveTvSeriesRule"), "rule create")
    assertTrue(LiveTvWriteOp("deleteLiveTvSeriesRule"), "rule delete")
    assertFalse(LiveTvWriteOp("getGuide"), "guide read is not a write")
    assertFalse(LiveTvWriteOp("getRecordings"), "recordings read is not a write")
    assertFalse(LiveTvWriteOp(""), "the empty op is not a member")
    print "TestLiveTvWriteOpMembership passed"
end sub

sub TestLiveTvFieldTextLaw()
    ' The DeviceSessionIdText posture re-armed for DVR payloads: strings ride
    ' as-is, boxed numbers render through str(Int()).trim, containers/bools/
    ' invalid/absent collapse to "" - never a Type mismatch on a URL concat.
    assertEqual(LiveTvFieldText({ recording_id: "abc-123" }, "recording_id"), "abc-123", "strings ride as-is")
    assertEqual(LiveTvFieldText({ recording_id: 42 }, "recording_id"), "42", "numeric stringify")
    assertEqual(LiveTvFieldText({ recording_id: 7.5 }, "recording_id"), "7", "a float truncates like Int()")
    assertEqual(LiveTvFieldText({}, "recording_id"), "", "missing field refuses")
    assertEqual(LiveTvFieldText({ recording_id: invalid }, "recording_id"), "", "explicit invalid refuses")
    assertEqual(LiveTvFieldText({ recording_id: { a: 1 } }, "recording_id"), "", "containers refuse")
    assertEqual(LiveTvFieldText(invalid, "recording_id"), "", "no row, no text")
    print "TestLiveTvFieldTextLaw passed"
end sub

sub TestRecordingDeleteIdTextLaw()
    ' THE wire-shape leg: DELETE /livetv/recordings/{id} keys on the
    ' recording_id UUID column (Recorder::deleteRecording(string
    ' $recordingId) -> getRecording/getRecordingPath), NOT the internal
    ' integer id, so the law reads recording_id - an int `id` sitting next
    ' to a UUID recording_id must lose. Whitespace collapses to "" so the
    ' guard arm / scene gate refuses before any concat.
    assertEqual(RecordingDeleteIdText({ id: 1, recording_id: "rec-uuid-1" }), "rec-uuid-1", "recording_id wins over the int id")
    assertEqual(RecordingDeleteIdText({ recording_id: "u" }), "u", "bare uuid rides")
    assertEqual(RecordingDeleteIdText({ recording_id: 42 }), "42", "numeric stringify (a future int-keyed route stays safe)")
    assertEqual(RecordingDeleteIdText({ recording_id: "   " }), "", "whitespace collapses - the concat never sees it")
    assertEqual(RecordingDeleteIdText({ id: 7 }), "", "the internal id alone is NOT a delete key")
    assertEqual(RecordingDeleteIdText({}), "", "missing recording_id refuses")
    assertEqual(RecordingDeleteIdText(invalid), "", "no row, no id")
    print "TestRecordingDeleteIdTextLaw passed"
end sub

sub TestLiveTvPlaybackTargetLaw()
    ' Only COMPLETED rows with a media-item stamp are liftable: status must
    ' be the literal String "completed" (boxed-wrong fails closed - never an
    ' Integer<>String compare), and media_item_id must survive the estate's
    ' IsSafeContentId shape law. "recording" (in-flight, timeshift deferred)
    ' honestly answers invalid.
    target = LiveTvPlaybackTarget({ status: "completed", media_item_id: "abc-123" })
    assertTrue(target <> invalid, "completed + safe id is playable")
    assertEqual(target.itemId, "abc-123", "the media item rides")
    target = LiveTvPlaybackTarget({ status: "completed", media_item_id: 7 })
    assertTrue(target <> invalid, "an emulated integer id stringifies through")
    assertEqual(target.itemId, "7", "numeric stringify lands on the item id")
    assertTrue(LiveTvPlaybackTarget({ status: "completed", media_item_id: "   " }) = invalid, "whitespace id is no id")
    assertTrue(LiveTvPlaybackTarget({ status: "completed", media_item_id: "bad id!" }) = invalid, "unsafe charset never reaches a URL")
    assertTrue(LiveTvPlaybackTarget({ status: "recording", media_item_id: "x" }) = invalid, "in-flight captures stay unlifted (timeshift is upstream-deferred)")
    assertTrue(LiveTvPlaybackTarget({ status: "scheduled", media_item_id: "x" }) = invalid, "a future schedule has no media")
    assertTrue(LiveTvPlaybackTarget({ status: "failed" }) = invalid, "failed rows have no media")
    assertTrue(LiveTvPlaybackTarget({ media_item_id: "x" }) = invalid, "missing status fails closed")
    assertTrue(LiveTvPlaybackTarget({ status: 1, media_item_id: "x" }) = invalid, "a boxed-wrong status is never String-completed")
    assertTrue(LiveTvPlaybackTarget({ status: "completed" }) = invalid, "completed without a media_item_id is no target")
    assertTrue(LiveTvPlaybackTarget(invalid) = invalid, "no row, no target")
    print "TestLiveTvPlaybackTargetLaw passed"
end sub

sub TestLiveTvRecordingDeletableTable()
    ' scheduled/completed/failed/cancelled rows carry a cancellable server
    ' row; an in-flight "recording" is NOT scouted on this TV (the 39c
    ' continuation owns the cancel ceremony), and garbage shape fails closed.
    assertTrue(LiveTvRecordingDeletable({ status: "scheduled" }), "scheduled cancels clean")
    assertTrue(LiveTvRecordingDeletable({ status: "completed" }), "completed deletes the file+row")
    assertTrue(LiveRecordingDeletableGuard(), "guard: failed and cancelled delete")
    assertFalse(LiveTvRecordingDeletable({ status: "recording" }), "in-flight capture: honest refusal, no ceremony scouted")
    assertFalse(LiveTvRecordingDeletable({ status: "" }), "empty status fails closed")
    assertFalse(LiveTvRecordingDeletable({}), "missing status fails closed")
    assertFalse(LiveTvRecordingDeletable({ status: 2 }), "boxed-wrong status fails closed")
    assertFalse(LiveTvRecordingDeletable(invalid), "no row, no delete")
    print "TestLiveTvRecordingDeletableTable passed"
end sub

' (companion leg so the assert line above reads honestly under the law)
function LiveRecordingDeletableGuard() as Boolean
    return LiveTvRecordingDeletable({ status: "failed" }) and LiveTvRecordingDeletable({ status: "cancelled" })
end function

sub TestLiveTvRecordingBodyLaw()
    ' Guide row -> POST /livetv/recordings body. The server createRecording
    ' contract: channel_id required string, start_time/end_time required
    ' numerics, title/program_id optional (absent keys keep server
    ' defaults). A row the server could only 400 builds NO body.
    body = LiveTvRecordingBody({ channel_id: "c1", start_time: 100, end_time: 200, title: "T", program_id: 7 })
    assertTrue(body <> invalid, "a full program row is schedulable")
    assertEqual(body.channel_id, "c1", "channel rides")
    assertEqual(body.start_time, 100, "window start")
    assertEqual(body.end_time, 200, "window end")
    assertEqual(body.title, "T", "title carried when present")
    assertEqual(body.program_id, "7", "numeric program id stringifies")
    body = LiveTvRecordingBody({ channel_id: "c1", start_time: 100, end_time: 200 })
    assertTrue(body <> invalid, "a titleless row is still schedulable")
    assertFalse(body.DoesExist("title"), "absent title stays absent - server default owns it")
    assertFalse(body.DoesExist("program_id"), "absent program_id stays absent - server NULL owns it")
    body = LiveTvRecordingBody({ channel_id: "c1", start_time: 100, end_time: 200, title: "" })
    assertTrue(body <> invalid, "an empty title does not poison the row")
    assertFalse(body.DoesExist("title"), "empty title is no title")
    assertTrue(LiveTvRecordingBody({ start_time: 100, end_time: 200 }) = invalid, "no channel, no body")
    assertTrue(LiveTvRecordingBody({ channel_id: " ", start_time: 100, end_time: 200 }) = invalid, "whitespace channel is no channel")
    assertTrue(LiveTvRecordingBody({ channel_id: "c1", start_time: "100", end_time: 200 }) = invalid, "a boxed-string window never reaches validate")
    assertTrue(LiveTvRecordingBody({ channel_id: "c1", start_time: 100, end_time: 100 }) = invalid, "start == end is an empty window")
    assertTrue(LiveTvRecordingBody({ channel_id: "c1", start_time: 300, end_time: 200 }) = invalid, "a backwards window is refused before the wire")
    assertTrue(LiveTvRecordingBody({ channel_id: "c1", end_time: 200 }) = invalid, "missing start fails closed")
    assertTrue(LiveTvRecordingBody(invalid) = invalid, "no row, no body")
    print "TestLiveTvRecordingBodyLaw passed"
end sub

sub TestLiveTvSeriesRuleBodyLaw()
    ' Guide row -> POST /livetv/series-rules body: BOTH series_id and
    ' channel_id are required (server createSeriesRule contract); title
    ' falls back to the program's own title so the rule list reads.
    body = LiveTvSeriesRuleBody({ series_id: "s9", channel_id: "c1", title: "Show" })
    assertTrue(body <> invalid, "a series row is rule-able")
    assertEqual(body.series_id, "s9", "series rides")
    assertEqual(body.channel_id, "c1", "channel rides")
    assertEqual(body.title, "Show", "title falls back to the program")
    body = LiveTvSeriesRuleBody({ series_id: "s9", channel_id: "c1" })
    assertTrue(body <> invalid, "titleless rows still build")
    assertFalse(body.DoesExist("title"), "absent title stays absent")
    assertTrue(LiveTvSeriesRuleBody({ channel_id: "c1" }) = invalid, "not series content, no rule")
    assertTrue(LiveTvSeriesRuleBody({ series_id: "s9" }) = invalid, "no channel, no rule")
    assertTrue(LiveTvSeriesRuleBody(invalid) = invalid, "no row, no rule")
    print "TestLiveTvSeriesRuleBodyLaw passed"
end sub

sub TestLiveTvWriteRequestRefusedTable()
    ' The task-thread shape guard (DeviceSessionsRequestRefused landing):
    ' only the four write ops are judged, and each is judged on exactly the
    ' server's required shape. Bodies built by the laws above round-trip
    ' admitted; everything the server could only reject dies here.
    assertFalse(LiveTvWriteRequestRefused({ op: "getLibraries" }), "read ops are not this law")
    assertFalse(LiveTvWriteRequestRefused({}), "opless requests are not this law")
    assertFalse(LiveTvWriteRequestRefused(invalid), "non-AA never enters the chain")

    assertFalse(LiveTvWriteRequestRefused({ op: "deleteLiveTvRecording", id: "u-1" }), "a uuid delete is admissible")
    assertTrue(LiveTvWriteRequestRefused({ op: "deleteLiveTvRecording" }), "missing id refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "deleteLiveTvRecording", id: "" }), "empty id refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "deleteLiveTvRecording", id: "  " }), "whitespace id refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "deleteLiveTvRecording", id: 5 }), "boxed-int id refuses - the concat would crash")
    assertFalse(LiveTvWriteRequestRefused({ op: "deleteLiveTvSeriesRule", id: "r-9" }), "rule delete rides the same law")
    assertTrue(LiveTvWriteRequestRefused({ op: "deleteLiveTvSeriesRule", id: "" }), "empty rule id refuses")

    good = LiveTvRecordingBody({ channel_id: "c1", start_time: 100, end_time: 200, title: "T" })
    assertFalse(LiveTvWriteRequestRefused({ op: "createLiveTvRecording", body: good }), "a law-built body round-trips admitted")
    assertTrue(LiveTvWriteRequestRefused({ op: "createLiveTvRecording" }), "bodyless create refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "createLiveTvRecording", body: "x" }), "non-AA body refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "createLiveTvRecording", body: { start_time: 1, end_time: 2 } }), "channelless body refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "createLiveTvRecording", body: { channel_id: "c1" } }), "windowless body refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "createLiveTvRecording", body: { channel_id: "c1", start_time: "1", end_time: 2 } }), "string start refuses")
    assertTrue(LiveTvWriteRequestRefused({ op: "createLiveTvRecording", body: { channel_id: "c1", start_time: 2, end_time: 2 } }), "start == end refuses")

    rule = LiveTvSeriesRuleBody({ series_id: "s1", channel_id: "c1" })
    assertFalse(LiveTvWriteRequestRefused({ op: "createLiveTvSeriesRule", body: rule }), "a law-built rule round-trips admitted")
    assertTrue(LiveTvWriteRequestRefused({ op: "createLiveTvSeriesRule", body: { channel_id: "c1" } }), "seriesless rule refuses")
    assertFalse(LiveTvWriteRequestRefused({ op: "unknownOp", body: { x: 1 } }), "foreign ops are not this law")
    print "TestLiveTvWriteRequestRefusedTable passed"
end sub

sub TestLiveTvWriteInvalidReason()
    ' Shape-law refusals never reach the network, so the error is a local
    ' stable token - the DeviceSessionsInvalidReason idiom.
    assertEqual(LiveTvWriteInvalidReason(), "invalid_livetv_write_request", "stable refusal token")
    print "TestLiveTvWriteInvalidReason passed"
end sub

sub TestLiveTvGuideWindowLaw()
    ' [S-roku-39c] The window is a QUERY radius, not a duration: from < now
    ' (a program that already started must be inside the search) and to >
    ' now. Boxed numerics admit (Integer rides from roDateTime.Seconds,
    ' Float/LongInteger admit through the same IsBoxedNumber gate the write
    ' law uses); invalid, non-numbers and a zero/negative epoch refuse.
    window = LiveTvGuideWindow(1000000)
    assertTrue(window <> invalid, "a real epoch admits")
    assertEqual(window.from, 956800, "lookback is 12h before now")
    assertEqual(window.to, 1021600, "lookahead is 6h after now")
    assertTrue(window.from < 1000000, "the window reaches into the past")
    assertTrue(window.to > 1000000, "the window reaches into the future")
    assertEqual(LiveTvGuideWindow(30000).from, 0, "a pre-epoch lookback clamps to 0")
    assertEqual(LiveTvGuideWindow(0), invalid, "zero epoch refuses")
    assertEqual(LiveTvGuideWindow(-5), invalid, "negative epoch refuses")
    assertEqual(LiveTvGuideWindow(invalid), invalid, "invalid refuses")
    assertEqual(LiveTvGuideWindow("1000000"), invalid, "a boxed-string time refuses")
    print "TestLiveTvGuideWindowLaw passed"
end sub

sub TestLiveTvAiringProgramLaw()
    ' [S-roku-39c] THE duration-policy leg: exactly one program is airing
    ' when start <= now < end on the QUERIED channel. End-exclusive (now ==
    ' end has ended); start-inclusive (now == start just began). Foreign
    ' channels, boxed-string windows, missing fields and non-AA entries
    ' skip; first match in payload order wins; empty/absent payloads answer
    ' invalid - the scene then says nothing is airing and the POST never
    ' fires, because inventing a window is not this TV's prerogative.
    programs = [
        { channel_id: "other", start_time: 100, end_time: 5000 },
        { channel_id: "c1", start_time: 100, end_time: 500 },
        { channel_id: "c1", start_time: 500, end_time: 900 }
    ]
    airing = LiveTvAiringProgram(programs, 450, "c1")
    assertTrue(airing <> invalid, "a program inside its window airs")
    assertEqual(airing.end_time, 500, "the first matching row wins")
    assertEqual(LiveTvAiringProgram(programs, 100, "c1").start_time, 100, "now == start is airing (just began)")
    assertEqual(LiveTvAiringProgram(programs, 500, "other").start_time, 100, "the queried channel's row airs on its own channel")
    assertEqual(LiveTvAiringProgram(programs, 500, "c1").start_time, 500, "the row ending at 500 lost to the row starting at 500")
    assertEqual(LiveTvAiringProgram([programs[2]], 450, "c1"), invalid, "before that row starts, nothing airs")
    assertEqual(LiveTvAiringProgram(programs, 900, "c1"), invalid, "end-exclusive: now == the last end has ended")
    assertEqual(LiveTvAiringProgram({ channel_id: "c1", start_time: 100, end_time: 500 }, 450, "c1"), invalid, "a non-array payload refuses")
    assertEqual(LiveTvAiringProgram(["c1", invalid, { start_time: 100, end_time: 500 }, { channel_id: "c1", start_time: "100", end_time: 500 }], 450, "c1"), invalid, "junk rows skip: boxed-string windows and fieldless rows never air")
    assertEqual(LiveTvAiringProgram([], 450, "c1"), invalid, "no rows, nothing airing")
    assertEqual(LiveTvAiringProgram(programs, invalid, "c1"), invalid, "invalid now refuses")
    assertEqual(LiveTvAiringProgram(programs, 450, ""), invalid, "no channel to match refuses")
    assertEqual(LiveTvAiringProgram(programs, 450, "  "), invalid, "a whitespace channel is no channel")
    assertEqual(LiveTvAiringProgram([{ channel_id: " c1 ", start_time: 100, end_time: 500 }], 450, "c1").start_time, 100, "a padded row channel trim-matches the queried channel")
    assertEqual(LiveTvAiringProgram(programs, 450, " c1 ").start_time, 100, "a padded query channel trim-matches too")
    print "TestLiveTvAiringProgramLaw passed"
end sub

sub TestLiveTvAiringProgramRoundTripsTheBodyLaw()
    ' [S-roku-39c] The airing row must survive the schedule-body builder:
    ' what the EPG names as airing is exactly what POSTs, window included.
    ' A row with no channel_id cannot air and cannot build - both laws
    ' agree from the same defensive stringify.
    programs = [{ channel_id: "c1", start_time: 100, end_time: 500, title: "News", program_id: "p1" }]
    airing = LiveTvAiringProgram(programs, 450, "c1")
    assertTrue(airing <> invalid, "the row airs")
    body = LiveTvRecordingBody(airing)
    assertTrue(body <> invalid, "the airing row builds a schedulable body")
    assertEqual(body.channel_id, "c1", "the queried channel rides the body")
    assertEqual(body.start_time, 100, "the EPG window rides, unchanged")
    assertEqual(body.end_time, 500, "the EPG window rides, unchanged")
    assertEqual(body.title, "News", "the title rides")
    assertEqual(body.program_id, "p1", "the program id rides")
    assertFalse(LiveTvWriteRequestRefused({ op: "createLiveTvRecording", body: body }), "the task shape law admits what the airing law built")
    print "TestLiveTvAiringProgramRoundTripsTheBodyLaw passed"
end sub

sub TestSeriesRuleDeleteIdTextLaw()
    ' [S-roku-39c] THE wire-shape leg for rule deletes: a rule has NO
    ' top-level `id` field (the SeriesRulesScene LANDMINE) - its
    ' identifier is rule_id, and SeriesRuleManager::deleteRule keys
    ' WHERE rule_id = ? on the UUID. Same defensive stringify posture as
    ' RecordingDeleteIdText: numbers render, whitespace and wrong types
    ' collapse to "" so the scene gate refuses before any concat.
    assertEqual(SeriesRuleDeleteIdText({ rule_id: "rule-uuid-1" }), "rule-uuid-1", "rule_id rides")
    assertEqual(SeriesRuleDeleteIdText({ rule_id: 42 }), "42", "numeric stringify (a future int-keyed route stays safe)")
    assertEqual(SeriesRuleDeleteIdText({ rule_id: "   " }), "", "whitespace collapses - the concat never sees it")
    assertEqual(SeriesRuleDeleteIdText({}), "", "missing rule_id refuses")
    assertEqual(SeriesRuleDeleteIdText({ rule_id: invalid }), "", "explicit invalid refuses")
    assertEqual(SeriesRuleDeleteIdText({ rule_id: { a: 1 } }), "", "containers refuse")
    assertEqual(SeriesRuleDeleteIdText(invalid), "", "no row, no id")
    print "TestSeriesRuleDeleteIdTextLaw passed"
end sub

sub TestLiveTvFamilyMenuRoster()
    ' [S-roku-012 phlix-roku-012] The member door's roster, pinned at the pure
    ' home the scene dialog reads. The owner ruling ratifies that Live TV /
    ' Guide / Recordings / Series Rules reach MEMBERS: before this commit three
    ' of the four surfaces had exactly one creator (AdminScene, itself behind
    ' the client's is_admin reveal), so a non-admin could not reach them at any
    ' depth. This leg is the headless half of that cure - CHECK-93 R2 pins the
    ' same four entries statically against the scene's launcher.
    '
    ' The assertions are ORDER-EXACT and IDENTITY-EXACT on purpose: the array
    ' index is the dialog's button index (the scene walks it positionally and
    ' launches family[index].scene), so a reorder is a UI change and a renamed
    ' scene is a CreateObject of a node type that does not exist.
    roster = LiveTvFamilyMenu()
    assertTrue(roster <> invalid, "the roster answers")
    assertTrue(type(roster) = "roArray", "the roster is an array the dialog can walk")
    assertEqual(roster.Count(), 4, "the live family is exactly four surfaces")

    wantKeys = ["common_live_tv", "common_tv_guide", "common_recordings", "seriesrules_title"]
    wantScenes = ["LiveTvScene", "GuideScene", "RecordingsScene", "SeriesRulesScene"]
    for i = 0 to roster.Count() - 1
        entry = roster[i]
        assertTrue(entry <> invalid, "every roster entry exists")
        assertTrue(entry.DoesExist("key"), "every entry names its catalog key")
        assertTrue(entry.DoesExist("scene"), "every entry names its scene")
        assertEqual(entry.key, wantKeys[i], "roster key at the dialog index")
        assertEqual(entry.scene, wantScenes[i], "roster scene at the dialog index")
    end for

    ' The keys are ones the shipped seven catalogs already hold - this landing
    ' mints NOTHING, so the CHECK-93 R3 leaf census (638 at v1.51.0) rides
    ' unchanged - and no key repeats: a duplicate would render two dialog
    ' buttons with the same caption while launching different scenes.
    seen = {}
    for each entry in roster
        assertTrue(entry.key <> "", "every entry speaks a key")
        assertTrue(not seen.DoesExist(entry.key), "no key is reused across the family")
        seen[entry.key] = true
    end for
    assertEqual(seen.Count(), 4, "four distinct catalog keys, one per surface")

    ' The roster carries NO admin verdict: entitlement is the server's answer
    ' (the refusal envelope at the route), never a client-side flag baked into
    ' the door. Nothing here reads is_admin, so a member and an admin get the
    ' identical four-surface list.
    fresh = LiveTvFamilyMenu()
    assertEqual(fresh.Count(), roster.Count(), "the answer is stable, not state-derived")
    assertEqual(fresh[0].scene, "LiveTvScene", "the first entry is the channel list for every profile")
    print "TestLiveTvFamilyMenuRoster passed"
end sub
