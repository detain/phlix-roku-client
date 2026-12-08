' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/DeviceSessionsLaws.brs

' [S-roku-45b phlix-roku-075] Device-session list/revoke laws, PURE.
'
' The estate's session-revocation crown feature shipped server-side
' (AuthController D-1a/CP-029 session families) and hub-side long ago;
' the TV had NO surface at all. The wire contract (both routes live in
' the vendored tests/fixtures/server-route-manifest.json, 418 tuples):
'   GET    /api/v1/auth/sessions   -> 200 {sessions:[
'            {id, current, created_at, last_used_at,
'             device_type:null, device_name:null}]}
'   DELETE /api/v1/auth/sessions/{id} -> 204 (idempotent for the
'            CALLER's own already-gone rows) | 404 {error:
'            "Session not found"} for unknown OR foreign ids alike —
'            deliberately no probe oracle.
'
' WIRE HONESTY kept on the TV: device_type/device_name are NULL on
' every server-minted row today (the fields exist, nothing populates
' them), so the caption law falls back to the catalog's generic device
' label and the id tail — the client must NEVER fabricate "Roku" rows
' the server never named. The current-row flag is the ONLY liveness
' signal the payload carries; revoking your own session from your own
' device is a local no-op because the server's 204 would silently sign
' this very TV out.
'
' Everything judgemental lives here as pure functions (the
' ProfileSwitchLaws/QuickConnectLaws precedent: source/lib is
' symbol-indexed for the device program, the component scopes and the
' headless unit runner alike). NO Translate() and NO device state: the
' catalog path crashes the headless interpreter, so the scene composes
' copy around these verdicts and every conviction is pinned in
' tests/unit/DeviceSessionsLaws.test.brs.

' String-type gate for values lifted out of PARSED wire payloads. The
' device answers roString; the headless interpreter boxes AA-member
' strings as "String" (measured under brs), so every payload-string read
' in this module admits both spellings - the IsProfileSwitchString
' idiom, not a bare check.
function IsDeviceSessionString(value as Object) as Boolean
    t = type(value)
    return t = "roString" or t = "String"
end function

' Stringify a session id defensively (JSON may one day carry a number
' even though the server mints opaque strings today): returns the string
' as-is, a numeric via str(Int()).trim, "" otherwise. Keeps
' "/auth/sessions/" + an Integer (Type mismatch CRASH) off the wire -
' the exact ProfileRowIdText law, enforced before any concat.
function DeviceSessionIdText(row as Object) as String
    if type(row) <> "roAssociativeArray" then return ""
    if not row.DoesExist("id") then return ""
    rawId = row.id
    t = type(rawId)
    if IsDeviceSessionString(rawId) then return rawId
    if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
        return str(Int(rawId)).trim()
    end if
    return ""
end function

' The list's own truth about which row is THIS device. current arrives
' bool-or-TINYINT from the server - read ONLY through the boxed-type-safe
' flag law (never a <> "" compare).
function DeviceSessionIsCurrent(row as Object) as Boolean
    if type(row) <> "roAssociativeArray" then return false
    return IsTruthyFlag(row, "current")
end function

' Build the row caption. Pure args (currentTag/unknownLabel arrive as
' already-translated strings - the law itself never touches the catalog):
' name falls back to unknownLabel (device_name is NULL on real rows), a
' trimmed 8-char id tail disambiguates same-name rows, and the current
' tag rides last. device_type is NULL server-side, so it is only shown
' when it is a real non-empty string - no fabricated chrome.
function DeviceSessionRowCaption(row as Object, currentTag as String, unknownLabel as String) as String
    if type(row) <> "roAssociativeArray" then return ""

    name = ""
    if row.DoesExist("device_name") and IsDeviceSessionString(row.device_name) and row.device_name <> "" then
        name = row.device_name
    end if
    if name = "" and row.DoesExist("device_type") and IsDeviceSessionString(row.device_type) and row.device_type <> "" then
        name = row.device_type
    end if
    if name = "" then
        name = unknownLabel
    end if

    caption = name
    idText = DeviceSessionIdText(row)
    if idText <> "" then
        tail = idText
        if Len(tail) > 8 then tail = Left(tail, 8)
        caption = caption + " #" + tail
    end if
    if DeviceSessionIsCurrent(row) then
        caption = caption + " - " + currentTag
    end if
    return caption
end function

' ---------------------------------------------------------------------
' The task-thread shape guard (mirrors ProfileSwitchRequestRefused):
' revokeAuthSession must carry a non-empty STRING sessionId before the
' URL concat. The list op carries no arguments. The refusal token is
' named via a getter because a bare string literal on the .error line
' is the scan-convicted shape.
' ---------------------------------------------------------------------
function DeviceSessionsInvalidReason() as String
    return "invalid_device_sessions_request"
end function

function DeviceSessionsRequestRefused(req as Object) as Boolean
    if type(req) <> "roAssociativeArray" then return false
    if not req.DoesExist("op") then return false
    if req.op = "revokeAuthSession" then
        if not req.DoesExist("sessionId") then return true
        if not IsDeviceSessionString(req.sessionId) then return true
        if req.sessionId.Trim() = "" then return true
    end if
    return false
end function

' ---------------------------------------------------------------------
' The renderer latch table (the ProfileSwitchRenderStatusAction law
' verbatim): the scene arms m.holdStatus when a revoke succeeds, so the
' revoked copy survives exactly ONE re-list refresh; an EMPTY or
' malformed refresh must fail VISIBLE (speak "empty"), never silently
' hold. The latch travels INSIDE an assoc because a boxed boolean
' crossing the call boundary reads falsy under brs (the measured law
' that minted the {hold:...} idiom).
' ---------------------------------------------------------------------
function DeviceSessionsRenderStatusAction(state as Object, rowCount as Object) as Object
    held = IsTruthyFlag(state, "hold")
    n = 0
    t = type(rowCount)
    if t = "roInt" or t = "roInteger" or t = "Integer" or t = "roLong" or t = "Long" then
        n = Int(rowCount)
    end if
    speak = "clear"
    if n <= 0 then
        speak = "empty"
    else if held then
        speak = "hold"
    end if
    return { consume: held, speak: speak }
end function
