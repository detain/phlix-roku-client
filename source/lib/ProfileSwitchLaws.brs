' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/ProfileSwitchLaws.brs

' [S-roku-10 phlix-roku-010] Self-service profile-switch laws, PURE.
'
' The roku client only ever exposed the ADMIN halves of the profile API
' (getUserProfiles/setProfileRating/clearProfilePin under /admin/*). The
' server has always carried the user-facing contract in
' ProfilesController.php:
'   GET  /api/v1/profiles                     -> {profiles:[...]}  (own rows only)
'   POST /api/v1/profiles/{id}/switch         -> 200 mintAuthResponse
'        {access_token, refresh_token, token_type, expires_in, user, profile_id}
'   POST /api/v1/profiles/{id}/pin            -> body {pin}; 4-or-6 RAW
'        digits (strlen/ctype_digit, no trim); the EMPTY string REMOVES
'   POST /api/v1/profiles/{id}/pin/verify     -> body {pin}
'        200 {verified:true} | 403 profile.pin_mismatch | 409 profile.no_pin
'        | 429 rate_limited (server limiter owns attempts - never count locally)
'
' WIRE ASYMMETRY (kept honest, mirrors the estate PinPrompt.vue doctrine):
' the switch route does NOT itself verify a PIN, and the list carries NO
' has-PIN flag - the PIN ceremony is a UX gate, so the client PRE-GATES
' every non-active switch with pin/verify and treats 409 profile.no_pin as
' "nothing to verify" (proceed to the switch). A switch success RE-MINTS
' the token pair (the profile claim lives inside the JWT), so the tokens
' must be persisted exactly like login does - on failure the session stays
' on the old profile; the switch is never optimistic.
'
' Everything judgemental lives here as pure functions (the QuickConnectLaws
' precedent: source/lib is symbol-indexed for the device program, the
' component scopes and the headless unit runner alike). NO Translate() and
' NO device state: the catalog path crashes the headless interpreter, so
' the scene composes copy around these verdicts and every conviction is
' pinned in tests/unit/ProfileSwitchLaws.test.brs.

' String-type gate for values lifted out of PARSED wire payloads. The device
' answers roString; the headless interpreter boxes AA-member strings as
' "String" (measured under brs), so every payload-string read in this module
' admits both spellings - the IsQuickConnectString idiom, not a bare check.
function IsProfileSwitchString(value as Object) as Boolean
    t = type(value)
    return t = "roString" or t = "String"
end function

' ---------------------------------------------------------------------
' PIN shape law - mirror of the server setPin policy (user-side
' ProfilesController::setPin): the pin must be a string of EXACTLY 4 or
' 6 digits, checked on the RAW string (strlen/ctype_digit, no trim),
' length BEFORE digit-class - so the returned reason token follows the
' same order and the same rawness. On the verify leg the server is more
' permissive (any non-empty string is checked against the hash, a
' bad shape simply mismatches) but its limiter strikes BEFORE the
' check, so pre-refusing an impossible shape locally is the
' limiter-preserving courtesy. "" means wire-legal; a non-empty return
' is a reason token the scene maps to catalog copy through literal
' Translate("profiles_pin_missing"/"profiles_pin_length"/
' "profiles_pin_digits") call sites (CHECK20 keeps every key provable).
' A shape the server could never accept MUST NOT reach the wire.
' ---------------------------------------------------------------------
function ProfilePinShapeReason(pin as Object) as String
    if not IsProfileSwitchString(pin) then return "missing"
    if pin = "" then return "missing"
    digits = "0123456789"
    if Len(pin) <> 4 and Len(pin) <> 6 then return "length"
    i = 1
    while i <= Len(pin)
        if Instr(1, digits, Mid(pin, i, 1)) = 0 then return "digits"
        i = i + 1
    end while
    return ""
end function

' ---------------------------------------------------------------------
' The verify verdict. ONE exhaustive outcome out of the pin/verify
' response, as {kind, message}:
'   "verified"  - 2xx: safe to proceed to the switch.
'   "mismatch"  - 403 / structural profile.pin_mismatch: stay open and
'                 show the word; the server limiter owns attempt policy.
'   "no-pin"    - 409 / structural profile.no_pin: nothing to verify -
'                 the asymmetry law says PROCEED to the switch anyway.
'   "throttled" - 429 / structural rate_limited: try again later.
'   "error"     - anything else (transport death, unfamiliar shape).
' message lifts the SERVER'S OWN word (data.error) when it is a boxed
' string, else "" so the scene composes catalog copy. Like every other
' verdict here the STRUCTURAL data.code token is consulted FIRST - the
' envelope .error on 403/409/429 is human prose, never a token.
' ---------------------------------------------------------------------
function ProfileVerifyOutcome(status as Object, data as Object) as Object
    st = -1
    t = type(status)
    if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
        st = Int(status)
    end if

    kind = "error"
    if st >= 200 and st <= 299 then
        kind = "verified"
    else if type(data) = "roAssociativeArray" and data.DoesExist("code") and IsProfileSwitchString(data.code) then
        if data.code = "profile.pin_mismatch" then
            kind = "mismatch"
        else if data.code = "profile.no_pin" then
            kind = "no-pin"
        else if data.code = "rate_limited" then
            kind = "throttled"
        else if st = 403 then
            kind = "mismatch"
        else if st = 409 then
            kind = "no-pin"
        else if st = 429 then
            kind = "throttled"
        end if
    else if st = 403 then
        kind = "mismatch"
    else if st = 409 then
        kind = "no-pin"
    else if st = 429 then
        kind = "throttled"
    end if

    message = ""
    if type(data) = "roAssociativeArray" and data.DoesExist("error") then
        ' The hostile-server prose choke (M-ROKU-12): capped, control chars
        ' stripped, trimmed - garbage falls to "" and the scene composes its
        ' own catalog copy from there. CHECK43 arm (e) convicts a raw
        ' `message = data.error` lift; the guard call IS the law.
        message = SafeErrorMessage(data.error, "")
    end if

    return { kind: kind, message: message }
end function

' ---------------------------------------------------------------------
' [S-roku-031 phlix-roku-035] The SET half of the PIN lifecycle. The
' transport + task-thread op shipped at S-roku-10 (POST
' /profiles/{id}/pin, body {pin}) but no scene ever dispatched it - the
' device could verify (self) and clear (admin) a PIN yet never SET one,
' so the kid-profile gate was undebuggable from the TV. The verdict
' table below single-sources the ceremony's SET arm; the request the
' scene dispatches is the SAME shape the task-thread guard further down
' admits or convicts (the sibling verify arm's literal idiom).
'
' WIRE TRUTH (ProfilesController::setPin, read at implementation): 2xx
' answers {message} prose for BOTH set and clear - there is no
' structural code token to read, unlike verify; an empty/absent pin
' REMOVES the PIN (the documented removal payload: the shape guard
' admits it, the SCENE pre-refuses it - Clear belongs to the admin
' arm's confirm dialog, never to a mistyped keystroke here); refusals
' are 400 prose ("Invalid PIN length", "PIN must contain only digits")
' and the ownership-as-404 ("Profile not found") that
' denyUnlessProfileManageable answers to hide existence. No limiter
' strikes this route - the write is gated by the bearer token itself.
' The scene dispatches the literal {op:"setProfilePin", profileId, pin}
' (the sibling verify arm's idiom) - the task-thread guard below is
' what admits or convicts that shape before the wire.
' ---------------------------------------------------------------------
function ProfilePinSetOutcome(status as Object, data as Object) as Object
    ' kind: "set" on the 2xx band (the body is irrelevant - the route
    ' answers {message} prose, never a token), "error" on everything
    ' else, transport death and task-side refusals (absent status)
    ' included. message lifts the SERVER'S OWN word (data.error) when
    ' it is a boxed string, else "" so the scene composes catalog copy
    ' - the same hostile-prose choke as the verify table (CHECK43 arm
    ' (e): the guard call IS the law).
    st = -1
    t = type(status)
    if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
        st = Int(status)
    end if

    kind = "error"
    if st >= 200 and st <= 299 then
        kind = "set"
    end if

    message = ""
    if type(data) = "roAssociativeArray" and data.DoesExist("error") then
        message = SafeErrorMessage(data.error, "")
    end if

    return { kind: kind, message: message }
end function

' ---------------------------------------------------------------------
' Switch-success payload gate. The re-minted auth response is THE
' credential: without a non-empty access_token nothing was switched and
' the session must stay where it was (the scene treats ok-but-unshaped
' as failure - the QuickConnectTokenPayloadValid fail-closed law).
' ---------------------------------------------------------------------
function ProfileSwitchAdoptable(payload as Object) as Boolean
    if type(payload) <> "roAssociativeArray" then return false
    if not payload.DoesExist("access_token") then return false
    if not IsProfileSwitchString(payload.access_token) then return false
    if payload.access_token = "" then return false
    return true
end function

' ---------------------------------------------------------------------
' Row reads shared by the scene's two modes.
' ---------------------------------------------------------------------

' Stringify a profile id defensively (JSON may carry a number): returns
' the string as-is, a numeric via str(Int()).trim, "" otherwise. Keeps
' "/profiles/" + an Integer (Type mismatch CRASH) off the wire.
function ProfileRowIdText(row as Object) as String
    if type(row) <> "roAssociativeArray" then return ""
    if not row.DoesExist("id") then return ""
    rawId = row.id
    t = type(rawId)
    if IsProfileSwitchString(rawId) then return rawId
    if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
        return str(Int(rawId)).trim()
    end if
    return ""
end function

' The list's own truth about which profile the current token is bound
' to. is_active arrives bool-or-TINYINT - read ONLY through the boxed-
' type-safe flag law (never a <> "" compare).
function ProfileRowIsActive(row as Object) as Boolean
    return IsTruthyFlag(row, "is_active")
end function

' ---------------------------------------------------------------------
' The task-thread shape guard (mirrors QuickConnectRequestRefused /
' InvalidQuickConnectReason): every profile-scoped op carries a
' profileId that must be a non-empty string before the URL concat. The
' two PIN-carrying ops differ exactly where the server differs:
' verifyProfilePin requires a wire-legal non-empty pin (the server 400s
' "PIN is required" on empty and never shape-checks - pre-refusing an
' impossible shape here preserves the verify limiter), while
' setProfilePin ADMITS the empty string, the server's documented
' PIN-removal payload. The refusal token is named via a getter because
' a bare string literal on the .error line is the scan-convicted shape.
' ---------------------------------------------------------------------
function ProfileSwitchInvalidReason() as String
    return "invalid_profile_switch_request"
end function

function ProfileSwitchRequestRefused(req as Object) as Boolean
    if type(req) <> "roAssociativeArray" then return false
    if not req.DoesExist("op") then return false
    if req.op = "switchProfile" or req.op = "verifyProfilePin" or req.op = "setProfilePin" then
        if not IsProfileSwitchString(req.profileId) then return true
        if req.profileId.Trim() = "" then return true
        if req.op = "verifyProfilePin" then
            if ProfilePinShapeReason(req.pin) <> "" then return true
        else if req.op = "setProfilePin" then
            if not IsProfileSwitchString(req.pin) then return true
            if req.pin <> "" and ProfilePinShapeReason(req.pin) <> "" then return true
        end if
    end if
    return false
end function

' ---------------------------------------------------------------------
' The renderer latch table ([S-roku-10 fix1] review MINOR-2). The scene
' arms m.holdStatus when a switch succeeds, so the switch copy survives
' exactly ONE re-list refresh; the r1 verdict caught that an EMPTY
' refresh left the latch armed - a later rows render then consumed it
' silently and the stale copy stayed on screen. Law: EVERY completed
' render consumes an armed latch, and the same call says what the
' status line must do: "empty" (the re-list came back with no rows),
' "hold" (rows present, the armed copy stays), "clear" (rows present,
' nothing armed, the line goes blank). A rowCount of unknown type
' reads as 0, so a malformed refresh fails VISIBLE - it speaks
' "empty", never a silent hold.
' ---------------------------------------------------------------------
function ProfileSwitchRenderStatusAction(state as Object, rowCount as Object) as Object
    ' The latch travels INSIDE an assoc - the fix1 harness probe measured
    ' that a boxed boolean crossing this function's call boundary reads
    ' falsy under brs under BOTH truthiness and equality, while the same
    ' boxed boolean built as an AA member behaves (the proven
    ' IsTruthyFlag / ProfileRowIsActive path). So the scene hands
    ' {hold: m.holdStatus} and the law asks IsTruthyFlag - the repo's
    ' single canonical truthiness door, fail-closed exactly the way the
    ' active-row law already pins it (absent / invalid / 0 false;
    ' boolean true and numeric 1 true). "hold" absent is simply disarmed.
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

' ---------------------------------------------------------------------
' The settings-menu action table ([S-roku-10b] phlix-roku-010 part 2).
' The SettingsScene builder is a flat array - seven section headers plus
' the entries - and a LabelList selection arrives as a BARE INDEX. Before
' this step the dispatch compared magic integers inside the scene, so
' inserting the profile-switcher entry under Account silently shifted
' EVERY arm behind it: a stale table would still compile, still lint and
' still draw the menu, then open the wrong dialog (or none) on TV. The
' mapping now lives here as data the headless harness convicts row by
' row. The table is the SHIPPED post-S-roku-45b shape:
'   1 account | 2 profiles | 3 sessions | 5 server | 7 playback
'   9 captions | 10 pip | 12 theme | 14 clearHistory | 20 about
' and everything else answers "" fail-closed - the headers (0/4/6/8/11/
' 13/16/19), the static push/email info rows (17/18), the pre-existing
' handler-less view-history row (15, unchanged here) and any negative,
' out-of-range or non-integer index all mean "this row does not act".
' The S-roku-45b sessions row (device list/revoke entry under Account)
' shifted 4/6/8/11/17 to 5/7/9/12/18 in the same commit that rotated
' CHECK110's pin and the builder; the S-roku-41 appearance pair shifted
' the tail again (12->14 clearHistory, 18->20 about) with this table
' rotated in the same commit. The scene keeps its header early-return BEFORE calling
' this law; the "" answer for a header is belt-and-braces, never a
' silently-stale int comparison (CHECK110).
' ---------------------------------------------------------------------
function SettingsMenuActionForIndex(index as Object) as String
    t = type(index)
    if t <> "roInt" and t <> "roInteger" and t <> "Integer" and t <> "roLong" and t <> "Long" then return ""
    i = Int(index)
    if i = 1 then return "account"
    if i = 2 then return "profiles"
    ' [S-roku-45b phlix-roku-075] Device-session entry minted at 3; every
    ' arm behind it shifts one row (the magic-index drift this law exists
    ' to convict - CHECK110/R1 + CHECK114).
    if i = 3 then return "sessions"
    if i = 5 then return "server"
    if i = 7 then return "playback"
    if i = 9 then return "captions"
    if i = 10 then return "pip"
    ' [S-roku-41 phlix-roku-038 part 1] The theme picker entry minted at
    ' 12 under Appearance; clearHistory and about shift by two in the same
    ' commit that rotates CHECK110's pin, the builder and this sweep.
    if i = 12 then return "theme"
    if i = 14 then return "clearHistory"
    if i = 20 then return "about"
    return ""
end function
