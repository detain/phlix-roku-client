'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' tests/unit/AdminSummaryLaws.test.brs

' [S-roku-015 phlix-roku-016] admin-summary laws - unit tests.
'
' Wire truth (read against phlix-server):
'   user.status   pending | active | disabled            (AdminUserController)
'   job.status    queued | running | completed | failed  (ScanJobRepository)
'   job.job_type  the nine ScanJobRepository ALLOWED_TYPES
' The three admin detail summaries used to concatenate raw English labels and
' these wire tokens straight onto the TV; the cure is the marker precedent —
' frozen enum, String-only membership gate, label-KEY map — and every law
' that needs prose returns a catalog key ("" outside the enum), never the
' text itself (the scene owns the Translate step). Every judgement lives in
' source/lib/AdminSummaryLaws.brs and is convicted here through the symbol
' index (the MarkerLaws/DeviceSessionsLaws precedent: no component door, no
' Translate — pure law only).
'
' Each sub ends with its 'TestXxx passed' trailer; the runner's trailer law
' reddens the battery on a silently truncated leg instead of a vacuous PASS.

sub TestAdminUserStatusValuesOrder()
    ' The frozen server enum in wire order: an addition here without a server
    ' enum entry is a translation for a word the server never sends.
    v = AdminUserStatusValues()
    assertEqual(v.Count(), 3, "three server enum values")
    assertEqual(v[0], "pending", "leg 0")
    assertEqual(v[1], "active", "leg 1")
    assertEqual(v[2], "disabled", "leg 2")
    print "TestAdminUserStatusValuesOrder passed"
end sub

sub TestIsValidAdminUserStatus()
    assertTrue(IsValidAdminUserStatus("pending"), "pending is the server enum")
    assertTrue(IsValidAdminUserStatus("active"), "active")
    assertTrue(IsValidAdminUserStatus("disabled"), "disabled")
    ' Surrounding whitespace rides the Trim() copy (the wire JSON is not
    ' trusted to arrive clean), but case is EXACT: the server compares enum
    ' VALUES, not folded words.
    assertTrue(IsValidAdminUserStatus(" active "), "trim rides")
    assertFalse(IsValidAdminUserStatus("Active"), "capitalized is not the enum")
    assertFalse(IsValidAdminUserStatus("nope"), "unknown token")
    assertFalse(IsValidAdminUserStatus(""), "empty is absence")
    ' String-only law: no coercion lottery at the wire boundary.
    assertFalse(IsValidAdminUserStatus(123), "boxed number is not a status token")
    assertFalse(IsValidAdminUserStatus(invalid), "invalid")
    assertFalse(IsValidAdminUserStatus({}), "AA")
    assertFalse(IsValidAdminUserStatus(["active"]), "array")
    print "TestIsValidAdminUserStatus passed"
end sub

sub TestAdminUserStatusLabelKey()
    ' Catalog keys, never prose: the scene owns the Translate step.
    assertEqual(AdminUserStatusLabelKey("active"), "useradminactions_status_active", "active key")
    assertEqual(AdminUserStatusLabelKey(" pending "), "useradminactions_status_pending", "trimmed pending key")
    assertEqual(AdminUserStatusLabelKey("disabled"), "useradminactions_status_disabled", "disabled key")
    ' "" outside the enum is the invalid signal the scene respects — the raw
    ' wire text stays data, never an invented translation.
    assertEqual(AdminUserStatusLabelKey("nope"), "", "unknown status answers empty")
    assertEqual(AdminUserStatusLabelKey(123), "", "boxed number answers empty")
    assertEqual(AdminUserStatusLabelKey(invalid), "", "invalid answers empty")
    print "TestAdminUserStatusLabelKey passed"
end sub

sub TestScanJobStatusValuesOrder()
    ' The server state machine order: queued -> running -> completed | failed.
    v = ScanJobStatusValues()
    assertEqual(v.Count(), 4, "four server enum values")
    assertEqual(v[0], "queued", "leg 0")
    assertEqual(v[1], "running", "leg 1")
    assertEqual(v[2], "completed", "leg 2")
    assertEqual(v[3], "failed", "leg 3")
    print "TestScanJobStatusValuesOrder passed"
end sub

sub TestIsValidScanJobStatus()
    assertTrue(IsValidScanJobStatus("queued"), "queued is the server enum")
    assertTrue(IsValidScanJobStatus("running"), "running")
    assertTrue(IsValidScanJobStatus("completed"), "completed")
    assertTrue(IsValidScanJobStatus("failed"), "failed")
    assertTrue(IsValidScanJobStatus(" running "), "trim rides")
    assertFalse(IsValidScanJobStatus("RUNNING"), "case-exact: the server compares VALUES")
    assertFalse(IsValidScanJobStatus("done"), "unknown token")
    assertFalse(IsValidScanJobStatus(""), "empty is absence")
    assertFalse(IsValidScanJobStatus(2), "boxed number is not a status token")
    assertFalse(IsValidScanJobStatus(invalid), "invalid")
    print "TestIsValidScanJobStatus passed"
end sub

sub TestScanJobStatusLabelKey()
    assertEqual(ScanJobStatusLabelKey("queued"), "libraryadminactions_status_queued", "queued key")
    assertEqual(ScanJobStatusLabelKey("failed"), "libraryadminactions_status_failed", "failed key")
    assertEqual(ScanJobStatusLabelKey("nope"), "", "unknown status answers empty")
    assertEqual(ScanJobStatusLabelKey(0), "", "boxed number answers empty")
    print "TestScanJobStatusLabelKey passed"
end sub

sub TestScanJobTypeValuesMembership()
    ' The nine ScanJobRepository ALLOWED_TYPES (migration 027/081/084/101
    ' era). Frozen list: the server refuses anything else at dispatch.
    v = ScanJobTypeValues()
    assertEqual(v.Count(), 9, "nine server enum values")
    assertEqual(v[0], "scan", "leg 0")
    assertEqual(v[3], "metadata_refresh", "underscored leg")
    assertEqual(v[8], "media_assets", "leg 8")
    print "TestScanJobTypeValuesMembership passed"
end sub

sub TestIsValidScanJobType()
    assertTrue(IsValidScanJobType("scan"), "scan is the server enum")
    assertTrue(IsValidScanJobType("rescan"), "rescan")
    assertTrue(IsValidScanJobType("metadata"), "metadata")
    assertTrue(IsValidScanJobType("metadata_refresh"), "metadata_refresh")
    assertTrue(IsValidScanJobType("prune"), "prune")
    assertTrue(IsValidScanJobType("clear_metadata"), "clear_metadata")
    assertTrue(IsValidScanJobType("clear_artwork"), "clear_artwork")
    assertTrue(IsValidScanJobType("delete_all"), "delete_all")
    assertTrue(IsValidScanJobType("media_assets"), "media_assets")
    assertTrue(IsValidScanJobType(" scan "), "trim rides")
    assertFalse(IsValidScanJobType("Scan"), "capitalized is not the enum")
    assertFalse(IsValidScanJobType("full_scan"), "unknown token")
    assertFalse(IsValidScanJobType(""), "empty is absence")
    assertFalse(IsValidScanJobType(invalid), "invalid")
    assertFalse(IsValidScanJobType({}), "AA")
    print "TestIsValidScanJobType passed"
end sub

sub TestScanJobTypeLabelKey()
    assertEqual(ScanJobTypeLabelKey("scan"), "libraryadminactions_type_scan", "scan key")
    assertEqual(ScanJobTypeLabelKey("metadata_refresh"), "libraryadminactions_type_metadata_refresh", "underscored key")
    assertEqual(ScanJobTypeLabelKey(" clear_artwork "), "libraryadminactions_type_clear_artwork", "trimmed key")
    assertEqual(ScanJobTypeLabelKey("nope"), "", "unknown type answers empty")
    assertEqual(ScanJobTypeLabelKey(7), "", "boxed number answers empty")
    print "TestScanJobTypeLabelKey passed"
end sub

sub TestAdminFlagLabelKey()
    ' The yes/no rows are catalog copy, not raw words: the verdict rides the
    ' shipped common.yes / common.no keys.
    assertEqual(AdminFlagLabelKey(true), "common_yes", "affirmative key")
    assertEqual(AdminFlagLabelKey(false), "common_no", "negative key")
    print "TestAdminFlagLabelKey passed"
end sub

sub TestAdminSummaryIsText()
    ' The identity gate with no boxed operators: type-name table only,
    ' device and brs spellings admitted.
    assertTrue(AdminSummaryIsText("active"), "brs String spelling")
    ' Empty is still TEXT (the gate judges the type, not the content); the
    ' emptiness signal belongs to the enum-membership laws above.
    assertTrue(AdminSummaryIsText(""), "empty string is still text")
    assertFalse(AdminSummaryIsText(1), "boxed integer")
    assertFalse(AdminSummaryIsText(1.5), "boxed float")
    assertFalse(AdminSummaryIsText(true), "boolean")
    assertFalse(AdminSummaryIsText(invalid), "invalid")
    assertFalse(AdminSummaryIsText({}), "AA")
    assertFalse(AdminSummaryIsText(["a"]), "array")
    print "TestAdminSummaryIsText passed"
end sub
