' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/DeviceSessionsLaws.test.brs

' ===========================================
' [S-roku-45b phlix-roku-075] Device-session list/revoke laws - unit tests
'
' Review phlix-roku-075 (LOW): the estate's session-revocation crown
' feature (server+hub shipped) had NO TV surface. This suite pins the PURE
' law module the scene + task drive: the defensive id read that keeps
' "/auth/sessions/" + an Integer crash off the wire, the current-flag read,
' the caption composition over the NULL device columns, the task-thread
' shape guard and the render-status latch. Request-shape pins live HERE,
' never against ApiClient (its function-object state is brs-excluded - the
' ProfileSwitchLaws/QuickConnectLaws precedent).
'
' WIRE TRUTH (read at implementation, AuthController.php D-1a/CP-029
' session families; both routes present in the vendored
' tests/fixtures/server-route-manifest.json): GET /api/v1/auth/sessions
' answers 200 {sessions:[{id, current, created_at, last_used_at,
' device_type:null, device_name:null}]} - device_type/device_name are NULL
' on every server-minted row today, so the caption law falls back to the
' catalog's generic device label plus the id tail and NEVER fabricates a
' name the server never sent. DELETE /api/v1/auth/sessions/{id} answers 204
' on success AND on the caller's own already-gone rows (idempotent), 404
' {error:"Session not found"} for unknown OR foreign ids alike - no probe
' oracle. The current flag is the only liveness signal the payload carries;
' revoking your own session from your own device is a local no-op because
' the 204 would silently sign this very TV out.
'
' Translate() crashes the headless interpreter, so NOTHING here touches the
' catalog path - copy arrives as plain args, LAW lives here. Every leg
' reaches its 'passed' trailer; the suite is opted into
' TRAILER_REQUIRED_SUITES.
' ===========================================

sub TestDeviceSessionIdTextLaw()
    ' The ProfileRowIdText law re-armed for the auth/sessions id: a boxed
    ' number concat'd into the DELETE URL CRASHES at runtime, so ids must
    ' stringify here before any path build.
    assertEqual(DeviceSessionIdText({ id: "abc-123" }), "abc-123", "strings ride as-is")
    assertEqual(DeviceSessionIdText({ id: 42 }), "42", "numeric stringify")
    assertEqual(DeviceSessionIdText({ id: 7.5 }), "7", "a float truncates like Int()")
    assertEqual(DeviceSessionIdText({}), "", "missing id refuses")
    assertEqual(DeviceSessionIdText({ id: invalid }), "", "explicit invalid refuses")
    assertEqual(DeviceSessionIdText({ id: { a: 1 } }), "", "containers refuse")
    assertEqual(DeviceSessionIdText({ id: "  " }), "  ", "whitespace strings ride - the shape guard trims before the wire")
    assertEqual(DeviceSessionIdText(invalid), "", "no row, no id")
    print "TestDeviceSessionIdTextLaw passed"
end sub

sub TestDeviceSessionIsCurrentLaw()
    ' current arrives bool-or-TINYINT from the server (and JSON may one day
    ' box either way) - read ONLY through the boxed-type-safe flag law. A
    ' STRING "true" is not truth here: the server never sends one, and the
    ' IsTruthyFlag table fails closed on it (mirrors the profile active-leg
    ' convictions verbatim).
    assertTrue(DeviceSessionIsCurrent({ current: true }), "bool true is current")
    assertTrue(DeviceSessionIsCurrent({ current: 1 }), "TINYINT 1 is current")
    assertFalse(DeviceSessionIsCurrent({ current: false }), "bool false is a remote device")
    assertFalse(DeviceSessionIsCurrent({ current: 0 }), "TINYINT 0 is a remote device")
    assertFalse(DeviceSessionIsCurrent({ current: "true" }), "a string flag fails closed")
    assertFalse(DeviceSessionIsCurrent({}), "missing flag fails closed")
    assertFalse(DeviceSessionIsCurrent({ current: invalid }), "explicit invalid fails closed")
    assertFalse(DeviceSessionIsCurrent(invalid), "no row, no current")
    print "TestDeviceSessionIsCurrentLaw passed"
end sub

sub TestDeviceSessionRowCaptionNulls()
    ' THE wire-shape leg: device_name AND device_type are NULL on every
    ' real server row, so the caption must fall back to the passed generic
    ' label + the trimmed id tail and never print 'null' or crash.
    caption = DeviceSessionRowCaption({ id: "abcd1234ef56", device_name: invalid, device_type: invalid, current: false }, "CUR", "UNK")
    assertEqual(caption, "UNK #abcd1234", "NULL device columns fall back to the generic label plus the id tail")
    caption = DeviceSessionRowCaption({ id: "abcd1234ef56", current: false }, "CUR", "UNK")
    assertEqual(caption, "UNK #abcd1234", "absent columns behave like NULL columns")
    caption = DeviceSessionRowCaption({ id: "zz", device_name: "", device_type: "", current: false }, "CUR", "UNK")
    assertEqual(caption, "UNK #zz", "empty strings are not names - they fall back too")
    assertEqual(DeviceSessionRowCaption(invalid, "CUR", "UNK"), "", "no row, no caption")
    print "TestDeviceSessionRowCaptionNulls passed"
end sub

sub TestDeviceSessionRowCaptionNames()
    ' If the server ever NAMES a row (the columns exist for exactly that),
    ' device_name wins over device_type; the current tag rides LAST so the
    ' stable prefix sorts legibly; ids longer than 8 chars trim.
    caption = DeviceSessionRowCaption({ id: "1234567890abcdef", device_name: "Living Room TV", device_type: "tv", current: false }, "CUR", "UNK")
    assertEqual(caption, "Living Room TV #12345678", "device_name wins and the id tail trims to 8")
    caption = DeviceSessionRowCaption({ id: "1234567890abcdef", device_type: "tv", current: false }, "CUR", "UNK")
    assertEqual(caption, "tv #12345678", "device_type is the second fallback")
    caption = DeviceSessionRowCaption({ id: "short", current: true }, "CUR", "UNK")
    assertEqual(caption, "UNK #short - CUR", "the current tag rides last; a short id is not padded")
    caption = DeviceSessionRowCaption({ id: "missing", device_name: "Phone", current: true }, "CUR", "UNK")
    assertEqual(caption, "Phone #missing - CUR", "named AND current composes both marks")
    print "TestDeviceSessionRowCaptionNames passed"
end sub

sub TestDeviceSessionsRequestRefused()
    ' The task-thread shape guard: a revoke must carry a non-empty trimmed
    ' STRING sessionId. Empty, whitespace, boxed numbers and absent keys all
    ' refuse BEFORE the URL concat; the list op carries no arguments and
    ' must never be refused for shape.
    assertTrue(DeviceSessionsRequestRefused({ op: "revokeAuthSession" }), "absent sessionId refuses")
    assertTrue(DeviceSessionsRequestRefused({ op: "revokeAuthSession", sessionId: "" }), "empty id refuses")
    assertTrue(DeviceSessionsRequestRefused({ op: "revokeAuthSession", sessionId: "   " }), "whitespace id refuses")
    assertTrue(DeviceSessionsRequestRefused({ op: "revokeAuthSession", sessionId: 42 }), "a boxed number is not a string id")
    assertTrue(DeviceSessionsRequestRefused({ op: "revokeAuthSession", sessionId: invalid }), "explicit invalid refuses")
    assertFalse(DeviceSessionsRequestRefused({ op: "revokeAuthSession", sessionId: "abcd1234ef56" }), "a real id rides")
    assertFalse(DeviceSessionsRequestRefused({ op: "listAuthSessions" }), "the list op has no shape to refuse")
    assertFalse(DeviceSessionsRequestRefused({ op: "getMe" }), "foreign ops are not this law's business")
    assertFalse(DeviceSessionsRequestRefused({}), "no op, no refusal")
    assertFalse(DeviceSessionsRequestRefused(invalid), "no request, no refusal")
    print "TestDeviceSessionsRequestRefused passed"
end sub

sub TestDeviceSessionsInvalidReason()
    ' The refusal token is named via a getter because a bare string literal
    ' on the .error line is the scan-convicted shape (the ProfileSwitch
    ' law, verbatim).
    assertEqual(DeviceSessionsInvalidReason(), "invalid_device_sessions_request", "the ratified token")
    reasonType = type(DeviceSessionsInvalidReason())
    assertTrue(reasonType = "roString" or reasonType = "String", "the token is a String the task can write (device spells it roString, the headless interpreter boxes it String)")
    print "TestDeviceSessionsInvalidReason passed"
end sub

sub TestDeviceSessionsRenderStatusAction()
    ' The latch table (mirrors the ProfileSwitchRenderStatusAction law):
    ' an EMPTY or malformed refresh must fail VISIBLE ("empty") even while a
    ' hold is armed; a hold survives exactly ONE non-empty refresh and is
    ' consumed by it; a plain non-empty refresh clears. The latch travels
    ' INSIDE an assoc because a boxed boolean crossing the call boundary
    ' reads falsy under brs.
    action = DeviceSessionsRenderStatusAction({ hold: false }, 3)
    assertFalse(action.consume, "nothing to consume")
    assertEqual(action.speak, "clear", "a plain refresh clears the status line")
    action = DeviceSessionsRenderStatusAction({ hold: true }, 3)
    assertTrue(action.consume, "the armed hold is consumed by the first non-empty refresh")
    assertEqual(action.speak, "hold", "the revoked copy survives this paint")
    action = DeviceSessionsRenderStatusAction({ hold: true }, 0)
    assertEqual(action.speak, "empty", "an empty refresh fails VISIBLE even while armed")
    action = DeviceSessionsRenderStatusAction({ hold: false }, 0)
    assertEqual(action.speak, "empty", "empty without a hold still speaks empty")
    action = DeviceSessionsRenderStatusAction({ hold: true }, 1)
    assertTrue(action.consume, "one row is enough to consume the latch")
    assertEqual(action.speak, "hold", "one row still honors the latch")
    action = DeviceSessionsRenderStatusAction(invalid, 2)
    assertFalse(action.consume, "garbage state never arms")
    assertEqual(action.speak, "clear", "garbage state on a non-empty refresh just paints")
    action = DeviceSessionsRenderStatusAction({ hold: "true" }, 2)
    assertFalse(action.consume, "a string hold is not truth - fails closed")
    print "TestDeviceSessionsRenderStatusAction passed"
end sub

sub TestDeviceSessionStringGate()
    ' The payload-string gate admits BOTH boxed spellings (device roString,
    ' headless "String") - the IsProfileSwitchString idiom re-armed so a
    ' future device_name read cannot white-knuckle one spelling.
    assertTrue(IsDeviceSessionString("x"), "literal strings pass")
    assertFalse(IsDeviceSessionString(1), "numbers are not strings")
    assertFalse(IsDeviceSessionString(invalid), "invalid is not a string")
    assertFalse(IsDeviceSessionString({}), "containers are not strings")
    print "TestDeviceSessionStringGate passed"
end sub
