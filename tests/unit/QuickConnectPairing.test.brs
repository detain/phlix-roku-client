' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/QuickConnectPairing.test.brs

' ===========================================
' [S-roku-09 phlix-roku-011] Quick Connect pairing law - unit tests
'
' Review phlix-roku-011 (HIGH): sign-in on a TV keyboard is misery, and the
' server has shipped Quick Connect (pair-by-code) since its auth wave - the
' TV was never given the other half. This suite pins the PURE law module the
' scene drives: the server-mint code/secret shape mirrors (client refuses
' locally what the server could never have minted), the status-decision
' table (the poll's ONE exhaustive verdict), the one-shot exchange payload
' gates, the backed-off cadence, the give-up ceiling, and - since
' S-roku-09b - the boxed-String admission leaf every payload-string read in
' the family routes through.
'
' WIRE TRUTH (read at implementation, QuickConnectController.php +
' QuickConnectStateStore.php): initiate answers {code, secret, expiresIn}
' (camelCase); status answers {state: pending|approved|denied|expired} and
' collapses unknown/spent to 404 {error,code}='pairing_not_found'; the
' limiter answers 429 with data.code='rate_limited' while the envelope
' .error carries the human prose "Too Many Requests" - so the decision
' table MUST read the structural token first (pinned below). token answers
' the camelCase credential contract and is ONE-SHOT (row deleted; replay
' 404s pairing_not_found). The approve leg is phone-side; the TV never
' calls it.
'
' Translate()/TranslateWithParams() crash the headless interpreter
' (LoadLocaleStrings _loaded function-object gap), so NOTHING here touches
' the catalog path - the copy lives in the scene, the LAW lives here.
' Every leg reaches its 'passed' trailer; the suite is opted into
' TRAILER_REQUIRED_SUITES (anti-vacuity law of this repo).
' ===========================================

' 43 characters from [A-Za-z0-9-_] - the server's base64url(32 bytes) shape.
' 10 digits + 10 letters + 10 digits + 11 letters + the '-' '_' pair = 43.
function QCPairingSecret() as String
    return "ABCDEFGHIJ0123456789ABCDEFGHIJabcdefghijk-_"
end function

sub TestQuickConnectCodeShapeLaw()
    ' Server mint: 6 letters from 'ACDEFGHJKMNPQRTVWXY' after strtoupper;
    ' the client must accept exactly that set (case-insensitively, because
    ' the server normalizes) and refuse every other shape.
    assertTrue(IsValidQuickConnectCode("ACDEFG"), "a mintable code passes")
    assertTrue(IsValidQuickConnectCode("acdefg"), "case follows the server's strtoupper normalize")
    assertTrue(IsValidQuickConnectCode("YYYYYY"), "single-letter repeats are mintable")
    assertFalse(IsValidQuickConnectCode("ABCDE"), "5 chars is never a code")
    assertFalse(IsValidQuickConnectCode("ABCDEFG"), "7 chars is never a code")
    assertFalse(IsValidQuickConnectCode("ACDEFG1"), "digits stay outside the alphabet")
    assertFalse(IsValidQuickConnectCode("BBBCDE"), "B is ambiguous and un-mintable")
    assertFalse(IsValidQuickConnectCode("ACDEG I"), "interior space fails the strspn mirror")
    assertFalse(IsValidQuickConnectCode(""), "empty is not a pairing")
    assertFalse(IsValidQuickConnectCode(invalid), "missing value refuses")
    assertFalse(IsValidQuickConnectCode(6), "boxed numbers refuse at the type gate")
    assertFalse(IsValidQuickConnectCode({}), "associatives refuse")
    print "TestQuickConnectCodeShapeLaw passed"
end sub

sub TestQuickConnectAlphabetMirrorsTheServerMint()
    ' The 19-char alphabet is a MIRROR, not an invention: QuickConnectState
    ' Store.php:76 owns the truth; this pin convicts any drift. The seven
    ' excluded letters (B I L O S U Z) are the ambiguous ones.
    a = QuickConnectCodeAlphabet()
    assertEqual(a, "ACDEFGHJKMNPQRTVWXY", "the mirror equals the server constant")
    assertEqual(Len(a), 19, "nineteen mintable letters")
    for i = 1 to Len(a)
        c = Mid(a, i, 1)
        if c = "B" or c = "I" or c = "L" or c = "O" or c = "S" or c = "U" or c = "Z" then
            assertTrue(false, "ambiguous letter " + c + " re-entered the alphabet")
        end if
    end for
    print "TestQuickConnectAlphabetMirrorsTheServerMint passed"
end sub

sub TestQuickConnectSecretShapeLaw()
    ' 43 base64url chars, no padding '=' (the server rtrims it). The secret
    ' never rides a URL; the shape law exists so a malformed initiate
    ' answer cannot open a half-pairing.
    assertTrue(IsValidQuickConnectSecret(QCPairingSecret()), "a mint-shaped secret passes")
    assertFalse(IsValidQuickConnectSecret("short"), "truncated secret")
    assertFalse(IsValidQuickConnectSecret(QCPairingSecret() + "x"), "44 chars is not the mint")
    assertFalse(IsValidQuickConnectSecret(Left(QCPairingSecret(), 42)), "42 chars is not the mint")
    assertFalse(IsValidQuickConnectSecret(Left(QCPairingSecret(), 39) + "===="), "43 chars ending in base64 padding - the rtrim mint never leaves '=' behind")
    assertFalse(IsValidQuickConnectSecret(Left(QCPairingSecret(), 40) + "a b"), "space is outside the class")
    assertFalse(IsValidQuickConnectSecret(invalid), "missing refuses")
    assertFalse(IsValidQuickConnectSecret(42), "boxed numbers refuse")
    print "TestQuickConnectSecretShapeLaw passed"
end sub

sub TestQuickConnectPollDecisionTable()
    ' THE table (ok, data, envelopeError, transport) -> verdict. The four
    ' states first, then the collapse classes, then the belt order.
    ' - approved states:
    assertEqual(QuickConnectPollDecision(true, { state: "pending" }, "", false), "wait", "pending keeps polling")
    assertEqual(QuickConnectPollDecision(true, { state: "approved" }, "", false), "exchange", "approval rides the one-shot exchange")
    assertEqual(QuickConnectPollDecision(true, { state: "denied" }, "", false), "deny", "a phone denial is final")
    assertEqual(QuickConnectPollDecision(true, { state: "expired" }, "", false), "expire", "the server's expiry is final")

    ' - ok-payload confusion NEVER assumes death (forward-compatible
    '   states, boxed values, junk): all stay "wait" and the server's own
    '   expiry clock bounds the loop.
    assertEqual(QuickConnectPollDecision(true, { state: "somesaferfuturestate" }, "", false), "wait", "unknown state strings keep polling")
    assertEqual(QuickConnectPollDecision(true, {}, "", false), "wait", "stateless 200 keeps polling")
    assertEqual(QuickConnectPollDecision(true, { state: 4 }, "", false), "wait", "boxed state is unreadable, not fatal")
    assertEqual(QuickConnectPollDecision(true, "not-an-aa", "", false), "wait", "a string payload never convicts")

    ' - the collapse: 404 pairing_not_found arrives as !ok; the structural
    '   data.code decides, the human .error prose cannot.
    assertEqual(QuickConnectPollDecision(false, { error: "Pairing not found", code: "pairing_not_found" }, "Pairing not found", false), "expire", "404 pairing collapse reads the structural token")
    assertEqual(QuickConnectPollDecision(false, invalid, "pairing_not_found", false), "expire", "the envelope belt still catches a lost payload")

    ' - limiter: .error is the human sentence 'Too Many Requests' - ONLY
    '   the data.code 'rate_limited' token may produce a retry.
    assertEqual(QuickConnectPollDecision(false, { error: "Too Many Requests", code: "rate_limited" }, "Too Many Requests", false), "retry", "429 backs off via the structural token")
    assertEqual(QuickConnectPollDecision(false, { error: "Storage", code: "storage_unavailable" }, "Storage", false), "retry", "503 storage pressure is transient")

    ' - transport death retries; anything else aborts honestly.
    assertEqual(QuickConnectPollDecision(false, invalid, "timeout", true), "retry", "a transport bucket backs off")
    assertEqual(QuickConnectPollDecision(false, invalid, "dns", true), "retry", "dns is transport too")
    assertEqual(QuickConnectPollDecision(false, { code: "invalid_request" }, "Bad Request", false), "abort", "a 400 the client provoked is not transient")
    assertEqual(QuickConnectPollDecision(false, invalid, "http_500", false), "abort", "an unbucketed 5xx fails the poll")
    print "TestQuickConnectPollDecisionTable passed"
end sub

sub TestQuickConnectBackoffCadence()
    ' 2s base; retry doubles up to a 15s cap; every other verdict returns
    ' to base (a transient hiccup that ends must not leave the poll slow).
    assertEqual(QuickConnectNextDelayMs(0, "wait"), 2000, "first arm rides the base")
    assertEqual(QuickConnectNextDelayMs(2000, "wait"), 2000, "wait keeps the base")
    assertEqual(QuickConnectNextDelayMs(2000, "retry"), 4000, "first retry doubles")
    assertEqual(QuickConnectNextDelayMs(4000, "retry"), 8000, "second retry doubles again")
    assertEqual(QuickConnectNextDelayMs(8000, "retry"), 15000, "the doubling caps at 15000")
    assertEqual(QuickConnectNextDelayMs(15000, "retry"), 15000, "capped stays capped")
    assertEqual(QuickConnectNextDelayMs(-100, "retry"), 2000, "never under the base")
    assertEqual(QuickConnectNextDelayMs(15000, "exchange"), 2000, "terminal verdicts re-base")
    print "TestQuickConnectBackoffCadence passed"
end sub

sub TestQuickConnectGiveUpCeiling()
    ' 10 consecutive transient strikes end the pairing (the limiter window
    ' at capped cadence is covered; an offline TV stops pretending).
    assertFalse(QuickConnectShouldGiveUp(0), "zero strikes keep faith")
    assertFalse(QuickConnectShouldGiveUp(9), "nine strikes still poll")
    assertTrue(QuickConnectShouldGiveUp(10), "the tenth ends it")
    assertTrue(QuickConnectShouldGiveUp(11), "and it stays ended")
    print "TestQuickConnectGiveUpCeiling passed"
end sub

sub TestQuickConnectInitiatePayloadLaw()
    ' Only a payload that COULD be a server mint opens a pairing: a valid
    ' code AND a valid secret. expiresIn is decoration; its absence or
    ' shape is not convicted here (the server owns the TTL).
    good = { code: "ACDEFG", secret: QCPairingSecret(), expiresIn: 600 }
    assertTrue(QuickConnectInitiatePayloadValid(good), "the contract shape passes")
    assertTrue(QuickConnectInitiatePayloadValid({ code: "acdefg", secret: QCPairingSecret() }), "missing expiresIn is tolerated; shape is the law")
    assertFalse(QuickConnectInitiatePayloadValid({ code: "ACDEFG" }), "a code without its secret cannot exchange")
    assertFalse(QuickConnectInitiatePayloadValid({ secret: QCPairingSecret() }), "a secret without its code has nowhere to ride")
    assertFalse(QuickConnectInitiatePayloadValid({ code: "BBBCDE", secret: QCPairingSecret() }), "unmintable code fail-closes")
    assertFalse(QuickConnectInitiatePayloadValid({ code: "ACDEFG", secret: "nope" }), "malformed secret fail-closes")
    assertFalse(QuickConnectInitiatePayloadValid(invalid), "no payload no pairing")
    assertFalse(QuickConnectInitiatePayloadValid("ACDEFG"), "strings are not pairings")
    print "TestQuickConnectInitiatePayloadLaw passed"
end sub

sub TestQuickConnectTokenPayloadLaw()
    ' The camelCase contract's accessToken is THE credential; everything
    ' else in the response is optional colour for this gate.
    assertTrue(QuickConnectTokenPayloadValid({ accessToken: "tok", refreshToken: "rt", tokenType: "Bearer" }), "the success contract passes")
    assertFalse(QuickConnectTokenPayloadValid({}), "empty success is not a session")
    assertFalse(QuickConnectTokenPayloadValid({ accessToken: "" }), "an empty token would wipe Bearer custody with nothing")
    assertFalse(QuickConnectTokenPayloadValid({ refreshToken: "rt" }), "a refresh token is not an access token")
    assertFalse(QuickConnectTokenPayloadValid({ accessToken: 42 }), "boxed tokens refuse at the type gate")
    assertFalse(QuickConnectTokenPayloadValid(invalid), "missing payload is not a login")
    print "TestQuickConnectTokenPayloadLaw passed"
end sub

sub TestQuickConnectRequestRefusedGuard()
    ' The task-thread shape law (mirrors ContentIdRequestRefused): status
    ' requires a mintable code; token requires code AND secret. initiate
    ' carries no ids - nothing to refuse. Foreign ops are never touched.
    assertFalse(QuickConnectRequestRefused({ op: "login", username: "u", password: "p" }), "password login is not pairing")
    assertFalse(QuickConnectRequestRefused({ op: "getMyServers" }), "the servers probe rides no shape gate")
    assertFalse(QuickConnectRequestRefused({ op: "quickConnectInitiate" }), "initiate carries no code")
    assertFalse(QuickConnectRequestRefused({ op: "quickConnectStatus", code: "ACDEFG" }), "a mintable code rides free")
    assertTrue(QuickConnectRequestRefused({ op: "quickConnectStatus", code: "BADCODE" }), "an unmintable code is refused before the concat")
    assertTrue(QuickConnectRequestRefused({ op: "quickConnectStatus" }), "status with no code is refused")
    assertTrue(QuickConnectRequestRefused({ op: "quickConnectStatus", code: 7 }), "boxed code is refused at the type gate")
    assertFalse(QuickConnectRequestRefused({ op: "quickConnectToken", code: "acdefg", secret: QCPairingSecret() }), "lowercase code still rides (server normalizes)")
    assertTrue(QuickConnectRequestRefused({ op: "quickConnectToken", code: "ACDEFG" }), "token without its secret is refused")
    assertTrue(QuickConnectRequestRefused({ op: "quickConnectToken", code: "ACDEFG", secret: "x" }), "malformed secret is refused")
    assertTrue(QuickConnectRequestRefused({ op: "quickConnectToken", code: "BBBBBB", secret: QCPairingSecret() }), "token with an unmintable code is refused")
    assertFalse(QuickConnectRequestRefused(invalid), "no request, no refusal")
    assertFalse(QuickConnectRequestRefused({}), "an op-less frame belongs to the outer guard")
    assertEqual(QuickConnectInvalidReason(), "invalid_quick_connect_code", "the refusal token is the named one")
    print "TestQuickConnectRequestRefusedGuard passed"
end sub

sub TestQuickConnectFrameIdEchoPredicate()
    ' [S-roku-09 r1 M1] The stale-frame belt's predicate, pinned against
    ' PRODUCTION: ApiTask's requestId echo arm now calls exactly this
    ' function, so a leg that reddens here convicts the same condition the
    ' task evaluates (the r0 leg asserted on an inline copy and could never
    ' see the arm deleted - the reviewer's vacuity probe). The CALL SITE
    ' side of the belt is Check 102's task-requestid-echo arms (arm + write
    ' + never-cache trio + guard family) in scripts/verify-runtime.sh: strip
    ' the arm from ApiTask.brs and the static census reddens even though the
    ' battery stays green, which is the honest split of labor this repo
    ' already uses for the RT-093 content-id family.
    assertTrue(QuickConnectEchoCarries({ requestId: 9 }), "a set id carries")
    assertTrue(QuickConnectEchoCarries({ op: "quickConnectStatus", code: "ACDEFG", requestId: 1 }), "pairing frames carry their id")
    assertFalse(QuickConnectEchoCarries({ op: "login", username: "u", password: "p" }), "the password era's frame has no id")
    assertFalse(QuickConnectEchoCarries({ requestId: invalid }), "an explicit invalid never echoes")
    assertFalse(QuickConnectEchoCarries({}), "an empty request carries nothing")
    assertFalse(QuickConnectEchoCarries(invalid), "no request, no echo")
    assertFalse(QuickConnectEchoCarries("requestId"), "a string is not a request")
    print "TestQuickConnectFrameIdEchoPredicate passed"
end sub

sub TestQuickConnectBoxedStringAdmission()
    ' [S-roku-09b phlix-roku-011] The boxed-String law, pinned at its leaf.
    ' The device boxes parsed payload strings as "roString" while the
    ' headless interpreter answers "String" (measured above the law file),
    ' so a read admitting only ONE spelling is live on device and blind in
    ' the battery. The r0 token-failure collapse in LoginScene carried
    ' exactly that bug (type(result.data.code) = "roString"); Check 108
    ' owns the static carrier side, this leg owns the leaf and mirrors the
    ' collapse verdict through the same admission the scene now calls.
    assertTrue(IsQuickConnectString("pairing_not_found"), "the headless boxed 'String' spelling is admitted")
    assertTrue(IsQuickConnectString("ACDEFG"), "codes admit through the same door")
    assertTrue(IsQuickConnectString(""), "admission is a TYPE law - emptiness is the callers' gate (the collapse compares against the token, the payload gates check <>'')")
    assertFalse(IsQuickConnectString(42), "boxed integers refuse")
    assertFalse(IsQuickConnectString(1.5), "boxed floats refuse")
    assertFalse(IsQuickConnectString(invalid), "missing refuses")
    assertFalse(IsQuickConnectString({ state: "approved" }), "associatives refuse")
    assertFalse(IsQuickConnectString(["pairing_not_found"]), "arrays refuse")
    ' The collapse verdict, mirrored: a boxed-String wire code must reach
    ' the pairing_not_found branch exactly as the device's roString would.
    data = { error: "Pairing not found", code: "pairing_not_found" }
    code = ""
    if data.DoesExist("code") and IsQuickConnectString(data.code) then
        code = data.code
    end if
    assertEqual(code, "pairing_not_found", "the boxed spelling reaches the collapse verdict")
    data2 = { error: "Bad Request", code: 400 }
    code2 = ""
    if data2.DoesExist("code") and IsQuickConnectString(data2.code) then
        code2 = data2.code
    end if
    assertEqual(code2, "", "a boxed-number code never impersonates a wire token")
    print "TestQuickConnectBoxedStringAdmission passed"
end sub
