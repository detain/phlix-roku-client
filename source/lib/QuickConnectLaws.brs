' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/QuickConnectLaws.brs

' [S-roku-09 phlix-roku-011] Quick Connect (pair-by-code) laws, PURE.
'
' Quick Connect lets a signed-out TV show a short code; the user opens the
' server's web portal on a phone, types the code, approves; the TV learns
' the approval by polling and exchanges the one-time pairing secret for a
' real token pair. The server flow is QuickConnectController.php:
'   POST /auth/quick-connect/initiate        (public) -> {code, secret, expiresIn}
'   GET  /auth/quick-connect/{code}/status   (public) -> {state: pending|approved|denied|expired}
'   POST /auth/quick-connect/{code}/token    (public) -> {accessToken, refreshToken, tokenType, expiresIn, profileId, user, serverUrl}
' The approve leg is phone-side and authenticated - the TV never calls it.
'
' Everything judgemental lives here as pure functions (the CollectionPickerLaws
' precedent: source/lib is symbol-indexed for the device program, the component
' scopes and the headless unit runner alike). NO Translate() and NO device
' state: the catalog path crashes the headless interpreter (LoadLocaleStrings
' _loaded function-object gap), so the scene composes copy around these
' verdicts and every conviction is pinned in
' tests/unit/QuickConnectPairing.test.brs.

' ---------------------------------------------------------------------
' Code shape law - mirror of the server mint. QuickConnectStateStore.php:76
' issues 6 codes drawn from ALPHABET = 'ACDEFGHJKMNPQRTVWXY' (19 visually
' unambiguous letters - the seven absent are B I L O S U Z) and
' normalizeCode accepts a code
' only when it is exactly 6 of those letters after strtoupper(trim()).
' A code the server could never mint MUST NOT reach the wire: the shape
' law refuses it locally (no concat, no network).
' ---------------------------------------------------------------------

function QuickConnectCodeAlphabet() as String
    return "ACDEFGHJKMNPQRTVWXY"
end function

' String-type gate for values lifted out of PARSED wire payloads. The device
' answers roString; the headless interpreter boxes AA-member strings as
' "String" (measured: type({state:"approved"}.state) = "String" under brs),
' so every payload-string read in this module admits both spellings - the
' Utilities.brs idiom (SafeErrorMessage's `t <> "roString" and t <>
' "String"` family, :1591) rather than a bare roString check.
function IsQuickConnectString(value as Object) as Boolean
    t = type(value)
    return t = "roString" or t = "String"
end function

' Server secret mint: rtrim(base64url(random_bytes(32)), '=') - exactly 43
' characters from [A-Za-z0-9-_]. Shape law only; the VALUE stays opaque.
function QuickConnectSecretAlphabet() as String
    return "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
end function

' [S-roku-09 r1 M1] The frame-id echo predicate. The pairing stale-frame
' belt (LoginScene discards any status/token frame whose requestId is not
' the newest) only holds while ApiTask keeps echoing the caller's id; the
' echo's condition lives HERE so the unit suite pins the same function the
' production arm calls (Check 102's task-requestid arms pin the call site
' and the write). Semantics are exactly the inline shape this replaced:
' carry iff the request AA has a requestId member that is not invalid.
function QuickConnectEchoCarries(req as Object) as Boolean
    if type(req) <> "roAssociativeArray" then return false
    if not req.DoesExist("requestId") then return false
    return req.requestId <> invalid
end function

' Case-insensitive membership check like the server's strspn gate.
function IsValidQuickConnectCode(code as Object) as Boolean
    if not IsQuickConnectString(code) then return false
    c = UCase(code)
    if Len(c) <> 6 then return false
    alphabet = QuickConnectCodeAlphabet()
    i = 1
    while i <= 6
        if Instr(1, alphabet, Mid(c, i, 1)) = 0 then return false
        i = i + 1
    end while
    return true
end function

' A pairing secret the TV carries must look like what the server mints:
' 43 characters from the base64url class. A response that fails this never
' proceeds to the token exchange.
function IsValidQuickConnectSecret(secret as Object) as Boolean
    if not IsQuickConnectString(secret) then return false
    if Len(secret) <> 43 then return false
    alphabet = QuickConnectSecretAlphabet()
    i = 1
    while i <= 43
        if Instr(1, alphabet, Mid(secret, i, 1)) = 0 then return false
        i = i + 1
    end while
    return true
end function

' ---------------------------------------------------------------------
' The poll decision. ONE exhaustive verdict out of a status response:
'   "exchange" - approved: stop the poll, exchange the secret ONCE.
'   "deny"     - user denied on the phone: stop, honest error, keep the
'                password form exactly as typed (never mutate it).
'   "expire"   - state expired or the pairing row is gone (404
'                pairing_not_found - the server collapses unknown, spent
'                and wrong-code lookups to that one 404): stop, honest
'                error.
'   "retry"    - transient (429 rate_limited, 503 storage_unavailable,
'                transport death): keep polling on a BACKED-OFF cadence.
'   "wait"     - still pending (or an ok payload whose shape we cannot
'                read - never assume death from confusion; the server's
'                own expiry clock bounds the loop).
'   "abort"    - anything else: stop with the generic status error.
'
' Wire truth: on 429 the envelope .error lifts the human text "Too Many
' Requests", so the STRUCTURAL data.code token is consulted FIRST and
' envelopeError only rides as the belt on the pairing-collapsed 404 whose
' body also carries 'pairing_not_found' in .error.
' ---------------------------------------------------------------------
function QuickConnectPollDecision(ok as Boolean, data as Object, envelopeError as String, transport as Boolean) as String
    if ok then
        if type(data) <> "roAssociativeArray" then return "wait"
        if not data.DoesExist("state") then return "wait"
        state = data.state
        if not IsQuickConnectString(state) then return "wait"
        if state = "approved" then return "exchange"
        if state = "denied" then return "deny"
        if state = "expired" then return "expire"
        return "wait"
    end if

    ' !ok: read the structural token first (never the human prose).
    if type(data) = "roAssociativeArray" and data.DoesExist("code") and IsQuickConnectString(data.code) then
        if data.code = "pairing_not_found" then return "expire"
        if data.code = "rate_limited" then return "retry"
        if data.code = "storage_unavailable" then return "retry"
    end if
    if envelopeError = "pairing_not_found" then return "expire"
    if transport then return "retry"
    return "abort"
end function

' Poll cadence: 2s base; a "retry" verdict doubles the current gap up to a
' 15s cap (server limiter windows are seconds-scale; hammering 429s buys
' nothing). Every other verdict re-arms the base cadence.
function QuickConnectNextDelayMs(currentMs as Integer, decision as String) as Integer
    base = 2000
    cap = 15000
    if decision = "retry" then
        grown = currentMs * 2
        if grown < base then grown = base
        if grown > cap then grown = cap
        return grown
    end if
    return base
end function

' Give-up ceiling for consecutive transient failures (retry verdicts):
' 10 strikes ~ covers a limiter window at the capped cadence. A long offline
' TV must stop pretending to pair and say so.
function QuickConnectShouldGiveUp(failures as Integer) as Boolean
    return failures >= 10
end function

' ---------------------------------------------------------------------
' Response-shape gates. Both ride the fail-closed law: an ok envelope whose
' payload cannot carry the pairing contract is treated as a START/EXCHANGE
' failure, not a half-trusted success.
' ---------------------------------------------------------------------

' initiate payload: {code (server-mintable), secret (base64url-43)}.
function QuickConnectInitiatePayloadValid(payload as Object) as Boolean
    if type(payload) <> "roAssociativeArray" then return false
    if not payload.DoesExist("code") then return false
    if not IsValidQuickConnectCode(payload.code) then return false
    if not payload.DoesExist("secret") then return false
    if not IsValidQuickConnectSecret(payload.secret) then return false
    return true
end function

' token payload: the camelCase contract's accessToken is THE credential;
' without it nothing was exchanged and the session must stay signed-out.
function QuickConnectTokenPayloadValid(payload as Object) as Boolean
    if type(payload) <> "roAssociativeArray" then return false
    if not payload.DoesExist("accessToken") then return false
    if not IsQuickConnectString(payload.accessToken) then return false
    if payload.accessToken = "" then return false
    return true
end function

' ---------------------------------------------------------------------
' The task-thread shape guard (mirrors ContentIdRequestRefused/
' InvalidContentIdReason): the refusal token is named via a getter because
' a bare string literal on the .error line is the scan-convicted shape.
' ---------------------------------------------------------------------
function QuickConnectInvalidReason() as String
    return "invalid_quick_connect_code"
end function

' Status and token carry a code the client never mints locally (it rode
' initiate's response); a drifted/garbage value must never reach the URL
' concat. Token additionally requires the shape-valid secret (it rides the
' JSON body). initiate itself carries no id - nothing to refuse.
function QuickConnectRequestRefused(req as Object) as Boolean
    if type(req) <> "roAssociativeArray" then return false
    if not req.DoesExist("op") then return false
    if req.op = "quickConnectStatus" then
        return not IsValidQuickConnectCode(req.code)
    end if
    if req.op = "quickConnectToken" then
        if not IsValidQuickConnectCode(req.code) then return true
        return not IsValidQuickConnectSecret(req.secret)
    end if
    return false
end function
