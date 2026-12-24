'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/AdminSummaryLaws.brs

' [S-roku-015 phlix-roku-016] The admin-summary surface, as pure,
' headless-drivable judgement (tests/unit/AdminSummaryLaws.test.brs pins every
' law). Living under source/ makes these symbol-indexed globals the headless
' unit runner resolves through the ordinary closure — the MarkerLaws /
' DeviceSessionsLaws precedent (r4: functions reached through a suite's
' component DOOR could not be convicted by mutation tests, indexed modules
' are the cure).
'
' NO user-facing string lives here: every law that needs prose returns a
' catalog KEY (or "" for the invalid signal) and the scene turns it into text
' via Translate() / TranslateWithParams() — the Check 19 / Check 20 posture
' the pure modules keep.
'
' THE DEFECT this cures: the three admin detail summaries
' (ProfileActionsScene.ProfileDetailSummary, UserAdminActionsScene.
' UserDetailSummary, LibraryAdminActionsScene.ScanStatusSummary) concatenated
' raw English field labels ("Name: ", "Status: ") and the server's wire
' vocabulary ("active", "pending", "queued", "scan", yes/no) straight onto
' the TV in every locale. CHECK-20 never saw them: the literals were built by
' string concatenation behind indirection, not through a Translate("…") call.
' The cure is the marker precedent — a frozen enum, a String-only membership
' gate, a label-KEY map — plus catalog rows for every field label so the
' composed line ships through TranslateWithParams (the CHECK-24 token law).
'
' WIRE TRUTH this mirrors (read against phlix-server):
'   user.status        pending | active | disabled   (AdminUserController)
'   job.status         queued | running | completed | failed
'                      (ScanJobRepository state machine)
'   job.job_type       the nine ScanJobRepository ALLOWED_TYPES: scan,
'                      rescan, metadata, metadata_refresh, prune,
'                      clear_metadata, clear_artwork, delete_all,
'                      media_assets
' Like the marker enum law, membership is CASE-EXACT: the server compares
' enum VALUES, not folded words. A value outside the enum answers "" from the
' label-key law — the scene then shows the raw wire text (data, not copy)
' rather than inventing a translation for a word the catalogs never ratified.

' Text identity gate with NO boxed operators: type-name table only, device
' and brs spellings admitted (prelude-proven: type() answers "String" in the
' headless interpreter, "roString" on device — the MarkerIsText exemplar).
function AdminSummaryIsText(value as Object) as Boolean
    t = type(value)
    return t = "roString" or t = "String"
end function

' The three server user-status values in wire order. Frozen list: a
' server-side enum addition must arrive here deliberately, never implicitly.
function AdminUserStatusValues() as Object
    return ["pending", "active", "disabled"]
end function

' String-only membership in the user-status enum. Boxed numbers and
' everything else fail: the wire carries a status token, not a coercion
' lottery (the MarkerLaws IsValidMarkerType posture).
function IsValidAdminUserStatus(value as Object) as Boolean
    if not AdminSummaryIsText(value) then return false
    ' [brs-parity, S-roku-47 r1] ONE comparison ever touches the box: the
    ' identity gate; membership runs on the text copy.
    text = value.Trim()
    for each s in AdminUserStatusValues()
        if text = s then return true
    end for
    return false
end function

' Catalog key carrying the localized label for a user status; "" outside the
' enum — an empty answer is the invalid signal the scene respects, never an
' English fallback word. [S-roku-47 r1 brs-parity] concat on a Trim() copy,
' never on the raw Object-formal.
function AdminUserStatusLabelKey(status as Object) as String
    if not IsValidAdminUserStatus(status) then return ""
    text = status.Trim()
    return "useradminactions_status_" + text
end function

' The four scan-job status values in state-machine order (queued -> running
' -> completed | failed). Frozen list, same law as the status enum above.
function ScanJobStatusValues() as Object
    return ["queued", "running", "completed", "failed"]
end function

' String-only membership in the scan-job status enum, case-exact.
function IsValidScanJobStatus(value as Object) as Boolean
    if not AdminSummaryIsText(value) then return false
    text = value.Trim()
    for each s in ScanJobStatusValues()
        if text = s then return true
    end for
    return false
end function

' Catalog key carrying the localized label for a scan-job status; "" outside
' the enum.
function ScanJobStatusLabelKey(status as Object) as String
    if not IsValidScanJobStatus(status) then return ""
    text = status.Trim()
    return "libraryadminactions_status_" + text
end function

' The nine scan-job type values (ScanJobRepository ALLOWED_TYPES, migration
' 027/081/084/101 era). Frozen list: the server 400s anything else at
' dispatch, so a client-side addition without a server entry is a bug, and a
' server-side addition must arrive here deliberately.
function ScanJobTypeValues() as Object
    return ["scan", "rescan", "metadata", "metadata_refresh", "prune", "clear_metadata", "clear_artwork", "delete_all", "media_assets"]
end function

' String-only membership in the scan-job type enum, case-exact (the server
' compares the parsed JSON value against the enum).
function IsValidScanJobType(value as Object) as Boolean
    if not AdminSummaryIsText(value) then return false
    text = value.Trim()
    for each s in ScanJobTypeValues()
        if text = s then return true
    end for
    return false
end function

' Catalog key carrying the localized label for a scan-job type; "" outside
' the enum — the scene's honest answer for an unknown type is the raw wire
' text, never a guessed translation.
function ScanJobTypeLabelKey(jobType as Object) as String
    if not IsValidScanJobType(jobType) then return ""
    text = jobType.Trim()
    return "libraryadminactions_type_" + text
end function

' Yes/no rows are catalog copy too: the summary's Admin/Active/PIN lines
' used to ship the raw words "yes"/"no". The flag laws (IsAdminUser /
' IsTruthyFlag) already answer Boolean; this maps the verdict to the shipped
' common.yes / common.no keys.
function AdminFlagLabelKey(flag as Boolean) as String
    if flag then return "common_yes"
    return "common_no"
end function
