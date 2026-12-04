' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/integration/ApiIntegration.test.brs

' copyright 2026 Joe Huss
'


' ===========================================
' API Integration Tests
' Tests against actual server (device-only venue)
' ===========================================
'
' phlix-roku-093 cure — "Integration suite skips its theater entirely".
' The pre-fix shape printed "Skipping ..." and RETURNED from inside the test
' body: under a runner that counts executed cases, a skipped case read as a
' PASS and the counts inflated coverage that was never executed. The cure
' keeps the skip SIGNAL but makes it LOUD and NEVER a pass:
'   - every path now ends in an assert verdict through the device shim
'     (tests/rooibos/assert-shim.brs); a missing server_url or an
'     unauthenticated session FAILS the case with an explicit
'     "SETUP-REQUIRED NOT-EXECUTED" reason instead of returning silently;
'   - the fictitious bare globals authManager/api are gone — the wiring uses
'     the real factories ApiClient(baseUrl) (source/lib/ApiClient.brs) and
'     AuthManager(api) (source/lib/AuthManager.brs);
'   - the old `client.request("GET", "/Users/Me", {})` assertion was doubly
'     fiction: /api/v1/Users/Me is not a registered route (the manifest owns
'     /users/me/* shapes), and request() answers with the {status,ok,data,
'     error} envelope — NEVER invalid — even unauthenticated. The connection
'     leg now probes the genuinely public GET {baseUrl}/health (probeHealth,
'     F12a) and the library leg validates the getLibraries() shape contract
'     (ENVELOPE LAW: failures degrade to [], so the honest assertion is the
'     roArray shape, not a count).
'
' Device plan: this flat rides the SEPARATE integration project
' (bsconfig.rooibos.integration.json + tests/rooibos-integration/
' integration.spec.bs), armed by make _arm_rooibos_integration. The UNIT
' device plan (bsconfig.rooibos.json) deliberately does NOT include it: the
' unit arm must stay runnable with no live server behind it.
'
' Venue note: probeHealth()/restoreSession()/getLibraries() ride bounded
' roUrlTransfer waits on the runner's main thread (the 8s probe timeout in
' source/lib/ApiClient.brs bounds each) — device-only by design; the headless
' brs gate never executes this file.
'
' Operator setup contract (state is supplied, never fabricated):
'   1. on the target device, run the app once and connect + sign in (the
'      "phlix" registry section then holds server_url + session keys), or
'      seed the registry equivalently;
'   2. export ROKU_HOST (or ROKU_TEST_HOST) + ROKU_PASSWORD;
'   3. make test-integration. Without ROKU_HOST the recipe refuses loudly
'      (exit 1); the executed run needs a device + live server.

' Registry-seeded server URL for the integration venue. Returns "" when the
' device was never pointed at a server (first-run state) — callers turn that
' into a LOUD setup-required failure, never a silent pass (phlix-roku-093).
function IntegrationServerUrl() as String
    serverUrl = GetStorage().get("server_url")
    if serverUrl = invalid then return ""
    return serverUrl
end function

sub TestApiConnection()
    serverUrl = IntegrationServerUrl()
    if serverUrl = "" then
        ' Loud non-pass: not configured is NOT the same as passing (093).
        assertTrue(false, "SETUP-REQUIRED NOT-EXECUTED: server_url missing from the registry — connect + save a server in the app first (this is a deliberate failure, not a pass - phlix-roku-093)")
        return
    end if

    client = ApiClient(serverUrl)

    ' The public, unauthenticated health probe (F12a connect-flow endpoint:
    ' GET {baseUrl}/health, NOT under /api/v1). A live Phlix server must
    ' answer state="ok"; any other verdict is an honest failure.
    health = client.probeHealth()
    healthState = "invalid"
    if type(health) = "roAssociativeArray" and type(health.state) = "roString" then
        healthState = health.state
    end if
    assertTrue(healthState = "ok", "integration server at " + serverUrl + " must answer /health with state=ok (got " + healthState + ")")

    print "TestApiConnection executed against " + serverUrl
end sub

sub TestLibraryRetrieval()
    serverUrl = IntegrationServerUrl()
    if serverUrl = "" then
        assertTrue(false, "SETUP-REQUIRED NOT-EXECUTED: server_url missing — cannot retrieve libraries (deliberate failure, not a pass - phlix-roku-093)")
        return
    end if

    client = ApiClient(serverUrl)

    ' The pre-fix fiction `authManager.checkAuth()` (bare global, never
    ' existed anywhere in the estate) is replaced by the real factory pair:
    ' AuthManager(api).checkAuth() restores the session from the registry
    ' and validates it against the live server via GET /auth/me.
    auth = AuthManager(client)
    if not auth.checkAuth() then
        ' checkAuth() consumed the registry credentials; restoreReason is the
        ' M-ROKU-04 honest bucket naming WHY (no_session / session_invalid /
        ' transport bucket / server_error). An unauthenticated device is a
        ' setup failure, never a green skip.
        reason = client.restoreReason
        assertTrue(false, "SETUP-REQUIRED NOT-EXECUTED: session not authenticated (restoreReason=" + reason + ") — sign in on the device first (deliberate failure, not a pass - phlix-roku-093)")
        return
    end if

    libraries = client.getLibraries()
    ' ENVELOPE LAW: getLibraries() degrades every failure to [] — an empty
    ' server and a transport failure are SHAPE-EQUAL here. The honest
    ' integration assertion is the shape contract (always roArray, never
    ' invalid/scalar); a content assert would be theater against a server
    ' whose library set the test does not own.
    assertTrue(type(libraries) = "roArray", "getLibraries() must return roArray (got " + type(libraries) + ")")

    print "TestLibraryRetrieval executed against " + serverUrl
end sub
