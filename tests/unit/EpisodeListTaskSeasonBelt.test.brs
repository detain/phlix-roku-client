' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/EpisodeListTaskSeasonBelt.test.brs

' ===============================================================
' S-roku-005 [finding roku-005] HIGH — RT-092 boxed belt on the
' season/episode list task. components/EpisodeListTask.brs read the
' season row's name/season_number through DoesExist + `<> invalid`
' gates only: absence screened, shape never. A drifted server that
' answers {"season_number":"3"} (quoted) or {"name":42} (a number
' where a string belongs) met str(Int(...)) or the typed Title write
' and aborted the LIST TASK thread — the whole season/episode grid
' dies, not just the row. The cure lives in SeasonRowCaption, the
' belt arm extracted from the LoadList loop so the headless door can
' run hostile shapes through it (the loop's ContentNode AddChild leg
' stays device venue: brs has no roSGNode AddChild, the documented
' HomeScene gap). The loop's other raw reads (item.type/item.id/
' item.overview) ride the same TextOrEmpty lift law
' NormalizeCollectionItem carries.
'
' Door law: first EpisodeListTask EXTRA_SOURCES entry (one component
' per suite - brs refuses duplicate global fns across components; the
' file's Init shares that plain name with ListTask, whose belt rides
' its own door in ListTaskCaptionBelt).
'
' Shape law (measured, not assumed): hand-built vectors, native
' String stands in for the device's quoted-number roString, native
' Integer for the roInteger family (the PlayerSceneChapterBelt
' precedent). TranslateWithParams resolves through the task's shipped
' Utilities closure — the same real catalog the device reads.
' ===============================================================

sub TestSeasonBeltPredicateShapes()
    ' The predicates SeasonRowCaption gates on, pinned against the EXACT
    ' literal shapes the vectors feed it: a quoted number is not a boxed
    ' number (the gate skips it), an integer is admitted, a boxed-number
    ' name is not text (the lift drops it), invalid never is. Naming
    ' TextOrEmpty() here is also the walker's load-set edge — the closure
    ' is built from this file's references, so the product calls inside
    ' SeasonRowCaption would otherwise crash 'is not a function' (the
    ' PlayerSceneChapterBelt precedent).
    assertTrue(IsBoxedNumber(3), "a native integer is the numeric family - admitted")
    assertFalse(IsBoxedNumber("3"), "a quoted number is the string family - NOT admitted")
    assertFalse(IsBoxedNumber(invalid), "invalid is absence, not a number")
    assertEqual(TextOrEmpty(42), "", "a boxed-number name lifts to the empty sentinel")
    assertEqual(TextOrEmpty("Season One"), "Season One", "a real string passes the lift untouched")
    print "TestSeasonBeltPredicateShapes passed"
end sub

sub TestSeasonRowCaptionRealNameWins()
    ' NO-REGRESSION LEG: the server-provided name composes byte-
    ' identically on the belt.
    assertEqual(SeasonRowCaption({ name: "Season One" }), "Season One", "a real string name passes through untouched")
    print "TestSeasonRowCaptionRealNameWins passed"
end sub

sub TestSeasonRowCaptionBoxedNumberNameFallsToNumber()
    ' THE name-as-number ARM: {"name":42,"season_number":3}. Pre-cure,
    ' 42 was "present and not invalid" and rode into the typed Title
    ' write — task-thread Type Mismatch. Post-cure TextOrEmpty drops
    ' the malformed name and the boxed season_number answers the
    ' localized "Season 3" caption instead.
    assertEqual(SeasonRowCaption({ name: 42, season_number: 3 }), "Season 3", "a boxed-number name drops; the boxed number captions the row")
    print "TestSeasonRowCaptionBoxedNumberNameFallsToNumber passed"
end sub

sub TestSeasonRowCaptionQuotedSeasonNumberSkipped()
    ' THE CONVICTION LEG: {"season_number":"3"} — the quoted-number
    ' shape. Pre-cure the old gate waved it into str(Int(...)); the
    ' belt's IsBoxedNumber refuses the string family and the row
    ' answers "" (no caption, no lie) with no abort.
    assertEqual(SeasonRowCaption({ season_number: "3" }), "", "a quoted season_number is shape-gated out, never Int()'d")
    print "TestSeasonRowCaptionQuotedSeasonNumberSkipped passed"
end sub

sub TestSeasonRowCaptionAbsenceSentinels()
    ' Absence shapes the old gate already answered stay unchanged: no
    ' name and no season_number answers "", and an invalid row answers
    ' "" — the belt moved no absent-key behavior.
    assertEqual(SeasonRowCaption({}), "", "an empty row answers the empty caption")
    assertEqual(SeasonRowCaption(invalid), "", "invalid answers the empty caption")
    assertEqual(SeasonRowCaption({ name: "", season_number: invalid }), "", "empty name + invalid number answer empty")
    print "TestSeasonRowCaptionAbsenceSentinels passed"
end sub
