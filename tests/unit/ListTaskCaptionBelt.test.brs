' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/ListTaskCaptionBelt.test.brs

' ===============================================================
' S-roku-005 [finding roku-005] HIGH — RT-092 boxed belt across the
' caption/normalize helpers. components/ListTask.brs's three row
' captions gated their decoded-wire reads with DoesExist + `<> invalid`
' only: absence screened, shape never. A drifted server that answers
' {"title":42} (a number where a string belongs), {"start_time":
' "1700000000"} (a quoted number) or {"number":"5"} met
' FormatUnixTime's typed numeric crossing, str(Int(...)), the `<> ""`
' String compares or the plus-concat and aborted the LIST TASK thread —
' the whole guide/recording/channel list dies, not just the row. The
' cure routes every text arm through TextOrEmpty and every numeric arm
' through IsBoxedNumber (the audiobook chapter-arm idiom, CHECK100 S6).
'
' Door law: first ListTask EXTRA_SOURCES entry (one component per suite
' - brs refuses duplicate global fns across components; the file's Init
' shares that plain name with EpisodeListTask, whose belt rides its own
' door in EpisodeListTaskSeasonBelt).
'
' Shape law (measured, not assumed): brs has no DecodeJson, so the
' vectors are hand-built. A native String literal stands in for the
' device's quoted-number roString and native Integer/Float for the
' roInteger/roDouble family — the predicates are type()-based, so every
' name in each family lands on the same answer (the PlayerSceneChapter-
' Belt precedent). FormatUnixTime's roDateTime leaf (FromSeconds/
' ToLocalTime/Get*) is headless-live (probe at this commit: brs answers
' the full wall-clock read), so the time arms convict behavior, not just
' the gate.
' ===============================================================

sub TestProgramRowCaptionBoxedNumberTitleSurvives()
    ' THE CONVICTION LEG: {"title":42} — the name-as-number arm.
    ' Pre-cure, 42 met the `<> ""` String compare and then the
    ' timeText + "  " + title concat: Type Mismatch, task thread dead.
    ' Post-cure TextOrEmpty answers "" and the row degrades to the time
    ' column alone — no abort, no lie about the content.
    row = { start_time: 1700000000, title: 42 }
    caption = ProgramRowCaption(row)
    assertEqual(caption, FormatUnixTime(1700000000), "a boxed-number title is dropped; the time still renders")
    print "TestProgramRowCaptionBoxedNumberTitleSurvives passed"
end sub

sub TestProgramRowCaptionQuotedStartTimeSkipped()
    ' The quoted-number arm: "1700000000" is the device roString shape.
    ' Pre-cure it rode into FormatUnixTime's `as Double` typed crossing.
    ' Post-cure the IsBoxedNumber gate skips it and the caption answers
    ' the title alone.
    row = { start_time: "1700000000", title: "Prime Time" }
    assertEqual(ProgramRowCaption(row), "Prime Time", "a quoted start_time is shape-gated out, never crossed")
    print "TestProgramRowCaptionQuotedStartTimeSkipped passed"
end sub

sub TestProgramRowCaptionNativeUnchanged()
    ' NO-REGRESSION LEG: the all-native row — the shape every server
    ' answer had in the pre-drift era — keeps its byte-identical
    ' composition on the belt.
    row = { start_time: 1700000000, title: "Prime Time" }
    assertEqual(ProgramRowCaption(row), FormatUnixTime(1700000000) + "  Prime Time", "the native row composes exactly as before")
    print "TestProgramRowCaptionNativeUnchanged passed"
end sub

sub TestRecordingRowCaptionAllHostileFallsToSentinel()
    ' Every arm hostile at once: title 42, status 7, start_time quoted.
    ' Pre-cure the FIRST of them aborted the thread; post-cure each
    ' answers "" and the documented "(recording)" fallback owns the row.
    row = { title: 42, status: 7, start_time: "1700000000" }
    assertEqual(RecordingRowCaption(row), "(recording)", "all-hostile row answers the sentinel, never an abort")
    print "TestRecordingRowCaptionAllHostileFallsToSentinel passed"
end sub

sub TestRecordingRowCaptionNativeUnchanged()
    ' NO-REGRESSION LEG: native title/status/start_time compose exactly
    ' as before the belt.
    row = { title: "Show", status: "completed", start_time: 1700000000 }
    assertEqual(RecordingRowCaption(row), "Show  (completed) — " + FormatUnixTime(1700000000), "the native row composes byte-identically")
    print "TestRecordingRowCaptionNativeUnchanged passed"
end sub

sub TestChannelRowCaptionHostileShapesGateOut()
    ' {"number":"5","name":7}: quoted number is not the numeric family
    ' (no str(Int()) crossing) and a number name is not a String (no
    ' concat). Both arms drop; the caption is "".
    row = { number: "5", name: 7 }
    assertEqual(ChannelRowCaption(row), "", "quoted number and boxed-number name both drop, no abort")
    print "TestChannelRowCaptionHostileShapesGateOut passed"
end sub

sub TestChannelRowCaptionNativeUnchanged()
    ' NO-REGRESSION LEG: native number + real name keep the shipped
    ' "<number>  <name>" composition.
    row = { number: 5, name: "Ch 5" }
    assertEqual(ChannelRowCaption(row), "5  Ch 5", "the native channel row composes exactly as before")
    print "TestChannelRowCaptionNativeUnchanged passed"
end sub

sub TestRowCaptionsInvalidSentinels()
    ' The invalid-input sentinels are unchanged by the belt: every
    ' caption answers "" for an absent row.
    assertEqual(ProgramRowCaption(invalid), "", "invalid program answers empty")
    assertEqual(RecordingRowCaption(invalid), "", "invalid recording answers empty")
    assertEqual(ChannelRowCaption(invalid), "", "invalid channel answers empty")
    print "TestRowCaptionsInvalidSentinels passed"
end sub
