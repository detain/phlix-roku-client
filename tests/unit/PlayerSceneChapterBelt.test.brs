' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneChapterBelt.test.brs

' ===============================================================
' S-roku-023 [finding roku-026] MED - the PlayerScene chapter
' builder read ch.start_seconds / ch.end_seconds straight off the
' decoded wire. Those members are boxed values: a quoted number
' arrives as roString, an unquoted decimal as roDouble, and the
' old `= invalid` guards screened absence, never shape - a boxed
' row reached the ordered compares and the typed crossing and
' aborted the chapter leg (the RT-092 class). The audiobook
' sibling already carried the IsBoxedNumber gate (CHECK100 S6
' arms); this file lands the video-player trio's cure and pins
' the headless-reachable limbs of it.
'
' Door law: tenth PlayerScene EXTRA_SOURCES entry (one component
' per suite - brs refuses duplicate global fns across components;
' the ProgressBaseline / SessionClassification / FinalizeOrder /
' Trickplay / UpNext / SyncPlayInbound / SyncPlayOutbound /
' QualitySwitchGuard / DurationGuard suites own the other nine
' entries and this file never touches them).
'
' Shape law (measured, not assumed): brs has no DecodeJson, so
' the vectors are hand-built. A native String literal stands in
' for the device's quoted-number roString - IsBoxedNumber answers
' false for both shapes (the predicate is type()-based, so every
' name in the string family lands on the same false; the
' Utilities2 truth table pins the same arm). A native Float
' literal stands in for the device's roDouble - IsBoxedNumber
' admits both names, exactly as its docblock recites.
'
' Reach law (measured at this commit): brs 0.45 does not
' implement LABEL statements - executing a bare `nextIt:` line
' throws "Not implemented" (scratch repro). The getter's SKIP arm
' routes through its `nextGetChapter:` label, so a row that gets
' gated out is headless-unreachable: those two legs ride
' EXCLUDED_TESTS with their measured reason. What DOES convict
' headless: the predicate itself on the exact literal shapes the
' vectors feed (the belt's decision), and the first-row HIT path,
' which returns before any label executes. The boxed-skip
' BEHAVIOUR and the marker/picker inline limbs carry the era's
' static custody - the CHECK100 P23-* census arms added in the
' same commit (the cohort doctrine for inline scene legs:
' strip-limb convicts by name in the portable twin).
' ===============================================================

function chapterBeltInfo(rows as Object) as Object
    return { chapters: rows }
end function

sub TestChapterBeltPredicateShapes()
    ' The predicate the trio gates on, pinned against the EXACT
    ' literal shapes the vectors feed it: a quoted number is not
    ' a boxed number (the gate skips it), an unquoted decimal and
    ' an integer are admitted, invalid never is. Naming
    ' IsBoxedNumber() here is also the walker's load-set edge -
    ' the closure is built from this file's references, so the
    ' product call in PlayerScene.brs would otherwise crash 'is
    ' not a function' (the NowMs() precedent, DurationGuard).
    assertTrue(IsBoxedNumber(60.5), "an unquoted decimal is the roDouble family - admitted")
    assertTrue(IsBoxedNumber(90), "a native integer is admitted")
    assertFalse(IsBoxedNumber("60"), "a quoted number is the string family - NOT admitted")
    assertFalse(IsBoxedNumber(""), "an empty string is not a number")
    assertFalse(IsBoxedNumber(invalid), "invalid is absence, not a number")
    print "TestChapterBeltPredicateShapes passed"
end sub

sub TestChapterIndexAdmitsBoxedDoubleFirstRow()
    ' The acceptance's roDouble arm, headless-reachable: the
    ' decimal-spaced first row passes the gate, the Int() lift
    ' feeds the native compares, and the hit returns before any
    ' label executes. NO-REGRESSION at base too (native doubles
    ' were always admissible) - the belt must keep answering them.
    g = GetGlobalAA()
    rows = []
    rows.Push({ start_seconds: 0.0, end_seconds: 60.5, title: "a" })
    rows.Push({ start_seconds: 60.5, end_seconds: 120.0, title: "b" })
    g.playbackInfo = chapterBeltInfo(rows)
    assertEqual(GetChapterIndexAtPosition(30!, 300!), 0, "a decimal-spaced first row still owns its span")
    print "TestChapterIndexAdmitsBoxedDoubleFirstRow passed"
end sub

sub TestChapterIndexNativeFirstRowUnchanged()
    ' NO-REGRESSION LEG: the all-native integer vector - the
    ' shape every server answer had in the pre-boxed era - keeps
    ' its byte-identical resolution on the first row (the
    ' position-0 boundary law: the first row owns 0).
    g = GetGlobalAA()
    rows = []
    rows.Push({ start_seconds: 0, end_seconds: 60, title: "a" })
    rows.Push({ start_seconds: 60, end_seconds: 120, title: "b" })
    g.playbackInfo = chapterBeltInfo(rows)
    assertEqual(GetChapterIndexAtPosition(0!, 300!), 0, "the native first row owns position 0")
    print "TestChapterIndexNativeFirstRowUnchanged passed"
end sub

sub TestChapterIndexSkipsBoxedStringRow()
    ' THE CONVICTION LEG (device; headless-excluded per the reach
    ' law above): row 0 carries quoted numbers - the device
    ' roString shape. The pre-cure getter tested only
    ' `= invalid`, so "60" reached `position >= startSec` against
    ' a string and the leg died (Type Mismatch). The cure
    ' shape-gates the row out via the label route, so no chapter
    ' claims 75! and the answer is -1 with no abort.
    g = GetGlobalAA()
    rows = []
    rows.Push({ start_seconds: "60", end_seconds: "90", title: "b" })
    rows.Push({ start_seconds: 90, end_seconds: 300, title: "c" })
    g.playbackInfo = chapterBeltInfo(rows)
    assertEqual(GetChapterIndexAtPosition(75!, 300!), -1, "a quoted-number row must be shape-gated out, never compared")
    print "TestChapterIndexSkipsBoxedStringRow passed"
end sub

sub TestChapterIndexSkipsInvalidAndMissingRows()
    ' Absence shapes - an explicit invalid and a missing key -
    ' were already the old guard's only case; the belt must keep
    ' answering them (skip, not abort) exactly as before. Device
    ' leg (headless-excluded: the skip routes through the label).
    g = GetGlobalAA()
    rows = []
    rows.Push({ start_seconds: invalid, end_seconds: 60, title: "a" })
    rows.Push({ end_seconds: 60, title: "b" })
    rows.Push({ start_seconds: 90, end_seconds: 300, title: "c" })
    g.playbackInfo = chapterBeltInfo(rows)
    assertEqual(GetChapterIndexAtPosition(120!, 300!), 2, "malformed rows are skipped and the good row still answers")
    print "TestChapterIndexSkipsInvalidAndMissingRows passed"
end sub
