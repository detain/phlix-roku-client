' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/ProfileSwitchLaws.test.brs

' ===========================================
' [S-roku-10 phlix-roku-010] Self-service profile-switch laws - unit tests
'
' Review phlix-roku-010 (HIGH): the client never gave the signed-in user a
' way to switch profile - only the ADMIN halves of the profile API existed.
' This suite pins the PURE law module the scene + task drive: the PIN shape
' mirror of the server mint policy, the ONE exhaustive verify-verdict table
' (structural data.code first, status fallback after), the re-minted-
' credential adopt gate, the defensive row reads, and the task-thread shape
' guard. Request-shape pins live HERE, never against ApiClient (its
' function-object state is brs-excluded - the QuickConnectLaws precedent).
'
' WIRE TRUTH (read at implementation, ProfilesController.php): pin/verify
' answers 200 {verified:true} | 403 code='profile.pin_mismatch' | 409
' code='profile.no_pin' | 429 (limiter profile-pin:{id}) with the envelope
' .error carrying human prose - so the verdict table MUST read the
' structural token first (pinned below). switch answers the snake_case
' mintAuthResponse (access_token/refresh_token/user/profile_id) and the
' route itself NEVER verifies - the ceremony is a UX gate, 409 no-pin
' PROCEEDS. Pin policy: exactly 4 or 6 RAW digits (the server checks
' strlen/ctype_digit on the untrimmed string), length checked BEFORE the
' digit class; the client mirrors that rawness and that order so a
' mistyped PIN costs no round-trip and no limiter tick. SET additionally
' admits the EMPTY string (its documented PIN-removal payload); VERIFY
' refuses it.
'
' Translate() crashes the headless interpreter, so NOTHING here touches the
' catalog path - copy lives in the scene, LAW lives here. Every leg reaches
' its 'passed' trailer; the suite is opted into TRAILER_REQUIRED_SUITES.
' ===========================================

sub TestProfilePinShapeLaw()
    ' Server setPin policy, RAW: exactly 4 or 6 digits; length BEFORE
    ' digit-class; no trimming anywhere on the wire path.
    assertEqual(ProfilePinShapeReason("1234"), "", "4 digits are wire-legal")
    assertEqual(ProfilePinShapeReason("123456"), "", "6 digits are wire-legal")
    assertEqual(ProfilePinShapeReason("0000"), "", "leading zeros are digits")
    assertEqual(ProfilePinShapeReason("123"), "length", "3 digits refuse on length")
    assertEqual(ProfilePinShapeReason("12345"), "length", "5 digits refuse on length")
    assertEqual(ProfilePinShapeReason("1234567"), "length", "7 digits refuse on length")
    assertEqual(ProfilePinShapeReason("123456a"), "length", "length is checked BEFORE the digit class")
    assertEqual(ProfilePinShapeReason("12a4"), "digits", "4 long but non-digit")
    assertEqual(ProfilePinShapeReason("12 34"), "length", "a 5-char space is NOT trimmed away - raw length convicts")
    assertEqual(ProfilePinShapeReason(" 1234"), "length", "a leading space breaks the raw length, as it does server-side")
    assertEqual(ProfilePinShapeReason("1234 "), "length", "a trailing space breaks the raw length, as it does server-side")
    assertEqual(ProfilePinShapeReason("12 3"), "digits", "legal raw length with an interior space reaches the class check")
    assertEqual(ProfilePinShapeReason("abcd"), "digits", "letters at legal length hit the class check")
    assertEqual(ProfilePinShapeReason(""), "missing", "empty never reaches the VERIFY wire")
    assertEqual(ProfilePinShapeReason("   "), "length", "whitespace is not trimmed - raw 3 refuses on length")
    assertEqual(ProfilePinShapeReason(invalid), "missing", "absent pin refuses")
    assertEqual(ProfilePinShapeReason(1234), "missing", "a boxed number is not a string pin")
    assertEqual(ProfilePinShapeReason({}), "missing", "associatives refuse at the type gate")
    print "TestProfilePinShapeLaw passed"
end sub

sub TestProfileVerifyOutcomeVerified()
    ' 2xx wins over any shape: the route answered ok.
    outcome = ProfileVerifyOutcome(200, { verified: true })
    assertEqual(outcome.kind, "verified", "200 verifies")
    outcome = ProfileVerifyOutcome(204, invalid)
    assertEqual(outcome.kind, "verified", "the 2xx band verifies regardless of body")
    print "TestProfileVerifyOutcomeVerified passed"
end sub

sub TestProfileVerifyOutcomeStructuralCodeFirst()
    ' The envelope .error on these legs is HUMAN PROSE (never a token), so
    ' conviction must come from data.code - pinned with prose that would
    ' mislead any table reading .error.
    outcome = ProfileVerifyOutcome(403, { code: "profile.pin_mismatch", error: "That is not correct" })
    assertEqual(outcome.kind, "mismatch", "403 + structural mismatch code")
    assertEqual(outcome.message, "That is not correct", "server word lifts for the scene")

    outcome = ProfileVerifyOutcome(409, { code: "profile.no_pin", error: "This profile has no PIN configured to verify" })
    assertEqual(outcome.kind, "no-pin", "409 + structural no-pin is nothing-to-verify")

    ' The limiter's 429 answers prose 'Too Many Requests' + code
    ' rate_limited - the QuickConnect pairing_not_found class of trap.
    outcome = ProfileVerifyOutcome(429, { code: "rate_limited", error: "Too Many Requests" })
    assertEqual(outcome.kind, "throttled", "429 convictions through the structural token")

    ' code present but unknown: the status fallback inside the same branch
    ' still classifies a familiar status.
    outcome = ProfileVerifyOutcome(403, { code: "password.change_required", error: "Password change required" })
    assertEqual(outcome.kind, "mismatch", "unknown code at 403 falls to the status arm")
    print "TestProfileVerifyOutcomeStructuralCodeFirst passed"
end sub

sub TestProfileVerifyOutcomeStatusFallback()
    ' Plain (non-JSON-strict) refusals carry no code - status alone decides.
    outcome = ProfileVerifyOutcome(403, { error: "Forbidden" })
    assertEqual(outcome.kind, "mismatch", "bare 403")
    outcome = ProfileVerifyOutcome(409, { error: "Conflict" })
    assertEqual(outcome.kind, "no-pin", "bare 409")
    outcome = ProfileVerifyOutcome(429, { error: "Too Many Requests" })
    assertEqual(outcome.kind, "throttled", "bare 429")
    outcome = ProfileVerifyOutcome(404, { error: "Profile not found" })
    assertEqual(outcome.kind, "error", "ownership 404 is an error, never a verdict")
    outcome = ProfileVerifyOutcome(500, invalid)
    assertEqual(outcome.kind, "error", "server faults stay errors")
    outcome = ProfileVerifyOutcome(invalid, invalid)
    assertEqual(outcome.kind, "error", "absent status (task-side refusal) reads as error")
    outcome = ProfileVerifyOutcome("429", invalid)
    assertEqual(outcome.kind, "error", "a STRING status is not a numeric answer")
    outcome = ProfileVerifyOutcome(200, { code: "profile.no_pin" })
    assertEqual(outcome.kind, "verified", "2xx outranks any code (band first)")
    print "TestProfileVerifyOutcomeStatusFallback passed"
end sub

sub TestProfileVerifyOutcomeMessageLift()
    ' message is advisory copy: lifts ONLY a boxed string, else "".
    outcome = ProfileVerifyOutcome(403, { code: "profile.pin_mismatch", error: "That is not correct" })
    assertEqual(outcome.message, "That is not correct", "string error lifts")
    outcome = ProfileVerifyOutcome(403, { code: "profile.pin_mismatch", error: 5 })
    assertEqual(outcome.message, "", "a boxed number never lifts as prose")
    outcome = ProfileVerifyOutcome(403, { code: "profile.pin_mismatch" })
    assertEqual(outcome.message, "", "absent error degrades to empty")
    outcome = ProfileVerifyOutcome(403, invalid)
    assertEqual(outcome.message, "", "no data at all is still a verdict")
    print "TestProfileVerifyOutcomeMessageLift passed"
end sub

sub TestProfileSwitchAdoptableGate()
    ' Without a non-empty access_token NOTHING was switched - the scene must
    ' refuse to announce success (fail-closed, QuickConnectTokenPayloadValid
    ' family).
    assertTrue(ProfileSwitchAdoptable({ access_token: "jwt-like", token_type: "bearer" }), "shaped re-mint adopts")
    assertFalse(ProfileSwitchAdoptable({ access_token: "" }), "empty credential refuses")
    assertFalse(ProfileSwitchAdoptable({ token_type: "bearer" }), "missing credential refuses")
    assertFalse(ProfileSwitchAdoptable({ access_token: 1 }), "non-string credential refuses")
    assertFalse(ProfileSwitchAdoptable(invalid), "no payload refuses")
    assertFalse(ProfileSwitchAdoptable("access_token"), "a string is not a payload")
    print "TestProfileSwitchAdoptableGate passed"
end sub

sub TestProfileRowIdTextLaw()
    ' Ids arrive String OR JSON-number; "/profiles/" + an Integer CRASHES,
    ' so every leg crosses as text.
    assertEqual(ProfileRowIdText({ id: "abc-123" }), "abc-123", "strings ride as-is")
    assertEqual(ProfileRowIdText({ id: 42 }), "42", "numeric stringify")
    assertEqual(ProfileRowIdText({}), "", "missing id refuses")
    assertEqual(ProfileRowIdText({ id: invalid }), "", "explicit invalid refuses")
    assertEqual(ProfileRowIdText({ id: { a: 1 } }), "", "containers refuse")
    assertEqual(ProfileRowIdText(invalid), "", "no row, no id")
    print "TestProfileRowIdTextLaw passed"
end sub

sub TestProfileRowIsActiveLaw()
    ' is_active is bool-or-TINYINT - the flag law is the ONLY safe read
    ' (a <> "" compare on an Integer CRASHES, the LANDMINES law).
    assertTrue(ProfileRowIsActive({ is_active: true }), "boolean true")
    assertTrue(ProfileRowIsActive({ is_active: 1 }), "TINYINT 1")
    assertFalse(ProfileRowIsActive({ is_active: false }), "boolean false")
    assertFalse(ProfileRowIsActive({ is_active: 0 }), "TINYINT 0")
    assertFalse(ProfileRowIsActive({}), "absent flag is not active")
    assertFalse(ProfileRowIsActive({ is_active: "yes" }), "strings never fabricate truth")
    print "TestProfileRowIsActiveLaw passed"
end sub

sub TestProfileSwitchRequestRefusedMatrix()
    ' The task-thread guard: every profile-scoped op needs a non-empty
    ' string profileId. The PIN legs differ exactly where the server
    ' differs: VERIFY demands a wire-legal non-empty pin (its limiter
    ' strikes before any body check, so an impossible shape is refused
    ' locally to save the tick); SET ADMITS the empty string - the
    ' server's documented PIN-removal payload. Nothing else (other ops,
    ' foreign shapes) may be convicted by this arm.
    assertFalse(ProfileSwitchRequestRefused({ op: "switchProfile", profileId: "p1" }), "well-shaped switch")
    assertTrue(ProfileSwitchRequestRefused({ op: "switchProfile" }), "missing id")
    assertTrue(ProfileSwitchRequestRefused({ op: "switchProfile", profileId: "" }), "empty id")
    assertTrue(ProfileSwitchRequestRefused({ op: "switchProfile", profileId: "   " }), "whitespace id")
    assertTrue(ProfileSwitchRequestRefused({ op: "switchProfile", profileId: 7 }), "numeric id never crosses typed legs")

    assertFalse(ProfileSwitchRequestRefused({ op: "verifyProfilePin", profileId: "p1", pin: "1234" }), "well-shaped verify")
    assertTrue(ProfileSwitchRequestRefused({ op: "verifyProfilePin", profileId: "p1" }), "verify without pin")
    assertTrue(ProfileSwitchRequestRefused({ op: "verifyProfilePin", profileId: "p1", pin: "" }), "verify refuses the empty string (400 PIN is required server-side)")
    assertTrue(ProfileSwitchRequestRefused({ op: "verifyProfilePin", profileId: "p1", pin: "12" }), "illegal pin shape")
    assertTrue(ProfileSwitchRequestRefused({ op: "verifyProfilePin", profileId: "p1", pin: "12a4" }), "non-digit pin")
    assertFalse(ProfileSwitchRequestRefused({ op: "setProfilePin", profileId: "p1", pin: "123456" }), "well-shaped set")
    assertFalse(ProfileSwitchRequestRefused({ op: "setProfilePin", profileId: "p1", pin: "" }), "empty SET is the legal removal payload")
    assertTrue(ProfileSwitchRequestRefused({ op: "setProfilePin", profileId: "p1" }), "SET without a pin string")
    assertTrue(ProfileSwitchRequestRefused({ op: "setProfilePin", profileId: "p1", pin: "12 3" }), "SET still convicts a bad shape")
    assertTrue(ProfileSwitchRequestRefused({ op: "setProfilePin", pin: "1234" }), "set without id")

    assertFalse(ProfileSwitchRequestRefused({ op: "listUserProfiles" }), "the id-less list op is never convicted")
    assertFalse(ProfileSwitchRequestRefused({ op: "getLibraries" }), "foreign ops pass through untouched")
    assertFalse(ProfileSwitchRequestRefused({}), "no op, no jurisdiction")
    assertFalse(ProfileSwitchRequestRefused(invalid), "non-AA refuses to refuse")
    print "TestProfileSwitchRequestRefusedMatrix passed"
end sub

sub TestProfileSwitchInvalidReasonLeaf()
    ' The refusal token rides a named getter (a bare literal on the .error
    ' line is the scan-convicted shape).
    assertEqual(ProfileSwitchInvalidReason(), "invalid_profile_switch_request", "token leaf")
    print "TestProfileSwitchInvalidReasonLeaf passed"
end sub

sub TestProfileSwitchStringAdmissionLeaf()
    ' The boxed-String admission leaf (IsQuickConnectString idiom): the
    ' headless harness type-boxes AA-member strings as "String" while the
    ' device answers "roString" - every payload read admits both.
    row = { id: "boxed-leaf" }
    assertTrue(IsProfileSwitchString(row.id), "harness-boxed String admits")
    assertTrue(IsProfileSwitchString("direct"), "direct literal admits")
    assertFalse(IsProfileSwitchString(invalid), "invalid refuses")
    assertFalse(IsProfileSwitchString(3), "numbers refuse")
    print "TestProfileSwitchStringAdmissionLeaf passed"
end sub

sub TestProfileSwitchRenderLatchTable()
    ' [S-roku-10 fix1] MINOR-2 conviction: the empty refresh CONSUMES the
    ' armed latch - the carrier code replayed stale switch copy later.
    ' The latch travels as an AA member (the measured harness truth: a
    ' boxed boolean crossing a call boundary reads falsy under brs; the
    ' member read behind IsTruthyFlag is the proven path) and the arm
    ' question goes through IsTruthyFlag - the repo's one canonical
    ' truthiness door, so the fail-closed matrix matches the active-row
    ' pins: absent / invalid / 0 false, boolean true and numeric 1 true.
    a = ProfileSwitchRenderStatusAction({ hold: true }, 0)
    assertTrue(a.consume, "empty render consumes the armed latch")
    assertEqual(a.speak, "empty", "no rows speaks empty")
    b = ProfileSwitchRenderStatusAction({ hold: true }, 2)
    assertTrue(b.consume, "rows render consumes the armed latch")
    assertEqual(b.speak, "hold", "armed copy survives exactly one refresh")
    c = ProfileSwitchRenderStatusAction({ hold: false }, 2)
    assertFalse(c.consume, "disarmed nothing to consume")
    assertEqual(c.speak, "clear", "plain rows render clears the line")
    d = ProfileSwitchRenderStatusAction({ hold: false }, 0)
    assertFalse(d.consume, "empty without latch")
    assertEqual(d.speak, "empty", "empty still speaks empty")
    e = ProfileSwitchRenderStatusAction({}, 2)
    assertFalse(e.consume, "absent hold is disarmed")
    assertEqual(e.speak, "clear", "...and never holds")
    f = ProfileSwitchRenderStatusAction({ hold: invalid }, 2)
    assertFalse(f.consume, "an invalid hold is disarmed")
    g = ProfileSwitchRenderStatusAction({ hold: 0 }, 2)
    assertFalse(g.consume, "numeric zero is disarmed")
    h = ProfileSwitchRenderStatusAction({ hold: 1 }, 2)
    assertTrue(h.consume, "numeric one arms - the same door, the same law")
    assertEqual(h.speak, "hold", "...and survives exactly one refresh")
    i = ProfileSwitchRenderStatusAction(invalid, 2)
    assertFalse(i.consume, "a non-assoc state is disarmed")
    assertEqual(i.speak, "clear", "...and clears the line")
    j = ProfileSwitchRenderStatusAction({ hold: true }, invalid)
    assertTrue(j.consume, "malformed rowCount still consumes")
    assertEqual(j.speak, "empty", "malformed rowCount fails visible")
    print "TestProfileSwitchRenderLatchTable passed"
end sub

' ---------------------------------------------------------------------
' [S-roku-10b] The settings-menu action table, [S-roku-45b] ROTATED,
' [S-roku-41] ROTATED AGAIN. The appearance header and theme entry land
' at indices 11/12 between picture-in-picture and watch-history, shifting
' every row behind them by two; these pins are the whole defense against
' a stale magic-int dispatch compiling, linting and drawing the menu
' fine, then opening the wrong dialog on TV. The table is the SHIPPED
' 21-row post-S-roku-41 shape (1 account | 2 profiles | 3 sessions |
' 5 server | 7 playback | 9 captions | 10 pip | 12 theme |
' 14 clearHistory | 20 about); the non-table indices are the headers
' (0/4/6/8/11/13/16/19), the static info rows (17/18) and the
' pre-existing handler-less view-history row (15) - all honest ""
' no-ops, fail-closed.
' ---------------------------------------------------------------------
sub TestSettingsMenuActionTable()
    assertEqual(SettingsMenuActionForIndex(1), "account", "row 1 stays the account dialog")
    assertEqual(SettingsMenuActionForIndex(2), "profiles", "row 2 is the self-service switcher")
    assertEqual(SettingsMenuActionForIndex(3), "sessions", "row 3 is the new device-session entry")
    assertEqual(SettingsMenuActionForIndex(5), "server", "row 5 server (was 4 - shifted by S-roku-45b)")
    assertEqual(SettingsMenuActionForIndex(7), "playback", "row 7 playback (was 6 - shifted)")
    assertEqual(SettingsMenuActionForIndex(9), "captions", "row 9 captions (was 8 - shifted)")
    assertEqual(SettingsMenuActionForIndex(10), "pip", "row 10 picture-in-picture (was 9 - shifted)")
    assertEqual(SettingsMenuActionForIndex(12), "theme", "row 12 is the S-roku-41 theme picker entry")
    assertEqual(SettingsMenuActionForIndex(14), "clearHistory", "row 14 clear-history (was 12 - shifted by S-roku-41)")
    assertEqual(SettingsMenuActionForIndex(20), "about", "row 20 version/about (was 18 - shifted by S-roku-41)")

    ' The pre-S-roku-45b and pre-S-roku-41 spellings must answer "" - a
    ' table that kept a pre-insertion index would open the row BEHIND the
    ' press; these legs convict that exact drift.
    assertEqual(SettingsMenuActionForIndex(4), "", "old server index 4 is now the server header - no action")
    assertEqual(SettingsMenuActionForIndex(6), "", "old playback index 6 is now a header - no action")
    assertEqual(SettingsMenuActionForIndex(8), "", "old captions index 8 is now a header - no action")
    assertEqual(SettingsMenuActionForIndex(18), "", "old about index 18 is now the email info row - no action")

    ' Headers and static rows answer "".
    assertEqual(SettingsMenuActionForIndex(0), "", "account header - no action")
    assertEqual(SettingsMenuActionForIndex(11), "", "appearance header - no action (S-roku-41)")
    assertEqual(SettingsMenuActionForIndex(13), "", "watch-history header - no action (was 11 pre-S-roku-41)")
    assertEqual(SettingsMenuActionForIndex(15), "", "view-history row keeps its pre-existing no-handler (was 13)")
    assertEqual(SettingsMenuActionForIndex(16), "", "notifications header - no action (was 14)")
    assertEqual(SettingsMenuActionForIndex(17), "", "push info row - no action (was 15)")
    assertEqual(SettingsMenuActionForIndex(19), "", "about header - no action (was 17)")

    ' Out-of-range and non-integer answers fail CLOSED.
    assertEqual(SettingsMenuActionForIndex(-1), "", "negative index - no action")
    assertEqual(SettingsMenuActionForIndex(21), "", "past the last row - no action")
    assertEqual(SettingsMenuActionForIndex(999), "", "far past the end - no action")
    assertEqual(SettingsMenuActionForIndex(invalid), "", "invalid index - no action")
    assertEqual(SettingsMenuActionForIndex("2"), "", "a string is NOT an index - no action")
    assertEqual(SettingsMenuActionForIndex(2.0), "", "a float is NOT an index - no action")
    print "TestSettingsMenuActionTable passed"
end sub

' ---------------------------------------------------------------------
' [S-roku-031 phlix-roku-035] The SET half of the PIN lifecycle. The op
' shipped at S-roku-10 (ApiClient.setProfilePin + the ApiTask arm + the
' task-thread guard admission) but NO scene ever dispatched it, so the
' kid-profile gate was undebuggable from the TV. These legs pin the
' headless round-trip of the ceremony's SET arm exactly as the file's
' header demands: the REQUEST SHAPE the scene dispatches is convicted
' or admitted by the same ProfileSwitchRequestRefused guard the Task
' runs before the wire (ApiClient itself is brs-excluded - function-
' object state), and the RESPONSE verdict table maps every answer the
' route can give. WIRE TRUTH re-read at implementation
' (ProfilesController::setPin): 2xx answers {message} prose for BOTH
' set and clear with NO structural token, an empty pin REMOVES the PIN,
' refusals are 400 prose / the ownership-as-404, and NO limiter strikes
' this route (unlike verify's 5-per-300s).
' ---------------------------------------------------------------------
sub TestProfilePinSetRoundTripAdmitsTheCeremonyRequest()
    ' The dispatch the SET button performs: the op leaf byte-matches the
    ' ApiTask arm, the id rides ProfileRowIdText's stringify (a JSON-
    ' number id would CRASH the URL concat), the pin crosses RAW.
    row = { id: 42, name: "Kids" }
    req = { op: "setProfilePin", profileId: ProfileRowIdText(row), pin: "1234" }
    assertFalse(ProfileSwitchRequestRefused(req), "the ceremony's well-shaped SET reaches the wire")
    assertEqual(req.op, "setProfilePin", "the op leaf is the shipped ApiTask arm")
    assertEqual(req.profileId, "42", "a numeric row id crosses as text")
    assertEqual(req.pin, "1234", "the pin is untouched - RAW, no trim")

    req6 = { op: "setProfilePin", profileId: "p1", pin: "123456" }
    assertFalse(ProfileSwitchRequestRefused(req6), "6 digits is the other legal length")

    ' The scene pre-refuses what the guard would admit: "" is the
    ' server's documented REMOVE payload, and a self-service keystroke
    ' must never clear a PIN silently - removal is the ADMIN arm's
    ' confirm-dialog path (ProfileActionsScene OnClearPin). The task
    ' guard keeps its admission (the wire contract is unchanged); the
    ' ceremony refuses it locally.
    assertTrue(ProfilePinShapeReason("") = "missing", "the ceremony's SET refuses the empty string locally")
    assertTrue(ProfilePinShapeReason("12a4") = "digits", "an impossible shape never reaches the wire")
    assertTrue(ProfilePinShapeReason("123") = "length", "3 digits refuse on raw length")
    assertFalse(ProfileSwitchRequestRefused({ op: "setProfilePin", profileId: "p1", pin: "" }), "the guard still admits removal for any caller that means it")
    print "TestProfilePinSetRoundTripAdmitsTheCeremonyRequest passed"
end sub

sub TestProfilePinSetOutcomeTable()
    ' 2xx band wins regardless of body: the route answers {message}
    ' prose, never a structural token, so there is nothing to read
    ' beneath the band (unlike the verify table's code-first law).
    outcome = ProfilePinSetOutcome(200, { message: "PIN set successfully." })
    assertEqual(outcome.kind, "set", "200 with the set prose is a set")
    outcome = ProfilePinSetOutcome(200, { message: "PIN cleared successfully." })
    assertEqual(outcome.kind, "set", "the clear prose is the same 2xx verdict")
    outcome = ProfilePinSetOutcome(204, invalid)
    assertEqual(outcome.kind, "set", "the whole 2xx band lands regardless of body")

    ' Refusals are errors: the 400 prose arms, the ownership-as-404
    ' (denyUnlessProfileManageable hides existence), the 5xx fault and
    ' transport death (absent status reads as error, never success).
    outcome = ProfilePinSetOutcome(400, { error: "Invalid PIN length" })
    assertEqual(outcome.kind, "error", "400 length prose is an error")
    assertEqual(outcome.message, "Invalid PIN length", "the server word lifts for the scene")
    outcome = ProfilePinSetOutcome(400, { error: "PIN must contain only digits" })
    assertEqual(outcome.kind, "error", "400 digit prose is an error")
    outcome = ProfilePinSetOutcome(404, { error: "Profile not found" })
    assertEqual(outcome.kind, "error", "the ownership 404 is an error, never a verdict")
    outcome = ProfilePinSetOutcome(500, invalid)
    assertEqual(outcome.kind, "error", "a server fault stays an error")
    outcome = ProfilePinSetOutcome(invalid, invalid)
    assertEqual(outcome.kind, "error", "absent status (task-side refusal) is an error")
    outcome = ProfilePinSetOutcome("200", invalid)
    assertEqual(outcome.kind, "error", "a STRING status is not a numeric 2xx")

    ' The hostile-prose choke (CHECK43 arm (e) family): only a boxed
    ' string lifts, everything else degrades to "" so the scene
    ' composes its own catalog copy.
    outcome = ProfilePinSetOutcome(400, { error: 5 })
    assertEqual(outcome.message, "", "a boxed number never lifts as prose")
    outcome = ProfilePinSetOutcome(400, { message: "wrong key" })
    assertEqual(outcome.message, "", "the .error key is the only prose lift")
    outcome = ProfilePinSetOutcome(400, invalid)
    assertEqual(outcome.message, "", "no data at all is still a verdict")
    print "TestProfilePinSetOutcomeTable passed"
end sub
