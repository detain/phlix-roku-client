' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneSessionClassification.test.brs

' ===============================================================
' S-roku-56 [phlix-roku-083] LOW - a createSession failure is not
' proof the token died. components/PlayerScene.brs rides the
' EXTRA_SOURCES door (one component per suite, W14L1 law; the
' S-roku-27 suite already owns the OTHER PlayerScene door entry,
' this file never touches it).
'
' The bug class: the retry-exhausted createSession arm called
' ShowProgressAuthError() for ANY failure, so a DNS outage, a 5xx
' or a refusal that never touched HTTP sent the sign-in ceremony
' and stopped playback - wiping a session that was still valid
' under the failed server call. ApiTask never even crossed the
' HTTP status to the scene before this cure (the result AA was
' {op,ok,data,error}); ApplyEnvelope now mirrors env.status when
' the response IS a transport envelope (status+ok both present,
' the same predicate UnwrapApiEnvelope uses), so absent status
' honestly means "no HTTP answer" and readers DoesExist-guard.
'
' Law mirrored from ApiClient.restoreSession (R-ROKU-24): only an
' ANSWERED 401/403 is a verdict on the token - and by the time a
' 401 reaches the scene, ApiClient.request has already spent the
' refresh-once (a failed refresh clears the tokens there), so the
' auth arm stays exactly as shipped. Transport buckets (status 0
' / dns / timeout family), 5xx, and status-less refusals degrade
' to the non-blocking SetProgressWarning copy already established
' by the reportProgress counter arm - playback continues.
'
' Observation seams (brs-safe per the measured gap families):
'   - logout ceremony observable = m.errorIsAuth + m.errorOverlay
'     .visible + m.videoPlayer.control; errorMessageLabel is
'     seeded invalid so ShowProgressAuthError skips the
'     Translate -> LoadLocaleStrings function-object leg (the
'     EXCLUDED_TESTS crash family).
'   - non-auth observable = m.syncStatusLabel.text receiving the
'     warning (visible: true forces the write) and control /
'     errorIsAuth staying untouched.
'   - StopPlayback reaches ReportProgress, which buffers and
'     returns while apiSessionReady=false - no task handoff, no
'     SecondsToTicks (the device-coercion brs gap S-roku-27
'     documents).
'   - sessionCompleteReported=true keeps CompleteSession's task
'     handoff out of the auth-path walk.
' ===============================================================

sub seedPlayerSession(g, retryUsed as Boolean)
    g.currentOp = "createSession"
    g.apiSessionCreateRetry = retryUsed
    g.apiSessionReady = false
    g.waitingForApiSession = true
    g.bufferedPosition = 240!
    g.progressTask = { state: "", control: "", request: invalid }
    g.videoPlayer = { position: 240!, duration: 600!, control: "" }
    g.isPlaying = true
    g.itemId = "media-uuid-s56"
    g.sessionCompleteReported = true
    g.apiTask = { state: "", control: "", request: invalid }
    g.errorIsAuth = false
    g.errorOverlay = { visible: false }
    g.errorMessageLabel = invalid
    g.errorOkButton = invalid
    g.syncPanel = { visible: false }
    g.syncStatusLabel = { text: "", visible: true }
    g.progressConsecutiveFailures = 0
    g.progressFailuresBeforeWarning = 3
    ' S-roku-57: headless seam - PlayerCopyText answers these two keys from
    ' the harness map without touching the LoadLocaleStrings function-object
    ' read Translate performs first (brs crash family; the device path stays
    ' the real catalog and Check 20 existence-pins every literal call).
    g.playerWarningCopy = { player_save_failed: "Progress not being saved — check connection", player_mark_watched_failed: "Could not mark as watched — item may remain in Continue Watching" }
end sub

function playerProgressEvent(resp as Object) as Object
    return {
        getData: function() as Object
            return m.respBox
        end function
        respBox: resp
    }
end function

sub TestPlayerCreateSessionTransportFailureDoesNotLogout()
    ' THE RED-FIRST LEG AT BASE: a DNS-level failure (status 0,
    ' transport bucket error) exhausted the retry and fell into
    ' ShowProgressAuthError - sign-in ceremony for a broken cable.
    g = GetGlobalAA()
    seedPlayerSession(g, true)
    resp = { op: "createSession", ok: false, status: 0, data: invalid, error: "dns" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth = false, "a transport failure is not a token verdict - no logout ceremony")
    assertTrue(g.errorOverlay.visible = false, "the auth overlay must stay hidden on transport failure")
    assertTrue(g.videoPlayer.control <> "stop", "transport failure must not stop playback")
    assertEqual(g.syncStatusLabel.text, "Progress not being saved — check connection")
    ' Closure pin + second observable: the warning must also reach the
    ' toast channel (SetProgressWarning -> GetToastManager; the door
    ' file's outbound refs are not chased by the walker, so this line
    ' both loads ToastManager.brs and proves showWarning queued it).
    toast = GetToastManager()
    assertTrue(toast._pending.Count() > 0, "the non-auth warning must ride the toast channel")
    assertTrue(g.waitingForApiSession = false)
    assertTrue(g.apiSessionCreateRetry = false)
    print "TestPlayerCreateSessionTransportFailureDoesNotLogout passed"
end sub

sub TestPlayerCreateSessionServerErrorDoesNotLogout()
    ' A 5xx with an error body answers HTTP but says nothing about
    ' the token; pre-fix it was indistinguishable from expiry at
    ' this boundary and logged the user out all the same.
    g = GetGlobalAA()
    seedPlayerSession(g, true)
    resp = { op: "createSession", ok: false, status: 503, data: invalid, error: "Provider unavailable" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth = false, "503 is the server failing to answer, not a dead token")
    assertTrue(g.videoPlayer.control <> "stop", "503 must not stop playback")
    assertEqual(g.syncStatusLabel.text, "Progress not being saved — check connection")
    print "TestPlayerCreateSessionServerErrorDoesNotLogout passed"
end sub

sub TestPlayerCreateSessionAbsentStatusFailSafe()
    ' A refusal that never reached HTTP carries no status at all
    ' (ApplyEnvelope mirrors it only from transport envelopes).
    ' Unclassifiable must never wipe: the keep-path is the
    ' fail-safe, per the R-ROKU-24 keep-arms.
    g = GetGlobalAA()
    seedPlayerSession(g, true)
    resp = { op: "createSession", ok: false, data: invalid, error: "invalid_content_id" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth = false, "no HTTP answer is no token verdict")
    assertTrue(g.videoPlayer.control <> "stop")
    print "TestPlayerCreateSessionAbsentStatusFailSafe passed"
end sub

sub TestPlayerCreateSessionExpiredTokenStillLogsOut()
    ' OPPOSITE DIRECTION PIN, behavior UNCHANGED: an answered 401
    ' after the upstream refresh-once was spent IS the expiry
    ' verdict - the full ceremony must still run.
    g = GetGlobalAA()
    seedPlayerSession(g, true)
    resp = { op: "createSession", ok: false, status: 401, data: invalid, error: "http_401" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth, "401 after retry must keep the sign-in ceremony")
    assertTrue(g.errorOverlay.visible, "auth overlay must still surface on a real 401")
    assertEqual(g.videoPlayer.control, "stop")
    print "TestPlayerCreateSessionExpiredTokenStillLogsOut passed"
end sub

sub TestPlayerCreateSessionForbiddenStillLogsOut()
    ' 403 rides the same answered-verdict rule as 401 (the exact
    ' restoreSession:232 pair), so it keeps the ceremony too.
    g = GetGlobalAA()
    seedPlayerSession(g, true)
    resp = { op: "createSession", ok: false, status: 403, data: invalid, error: "http_403" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth, "403 keeps the auth verdict")
    assertEqual(g.videoPlayer.control, "stop")
    print "TestPlayerCreateSessionForbiddenStillLogsOut passed"
end sub

sub TestPlayerCreateSessionFirstFailureRetriesOnce()
    ' The R4.11 retry-once shape is untouched by the classification
    ' cure: the first failure re-arms the task and surfaces
    ' nothing, auth or otherwise.
    g = GetGlobalAA()
    seedPlayerSession(g, false)
    resp = { op: "createSession", ok: false, status: 500, data: invalid, error: "http_500" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.apiSessionCreateRetry, "first failure must arm the single retry")
    assertEqual(g.progressTask.control, "run")
    assertEqual(g.progressTask.request.op, "createSession")
    assertTrue(g.errorIsAuth = false, "retry does not logout")
    assertTrue(g.videoPlayer.control <> "stop", "retry does not stop playback")
    print "TestPlayerCreateSessionFirstFailureRetriesOnce passed"
end sub

sub TestPlayerAuthStatusVerdictHelper()
    ' The classifier itself, both directions: only an answered
    ' 401/403 is a token verdict; 0/5xx/absent/invalid are not.
    assertTrue(IsAuthStatusVerdict({ status: 401 }))
    assertTrue(IsAuthStatusVerdict({ status: 403 }))
    assertTrue(IsAuthStatusVerdict({ ok: false, status: 401, data: invalid, error: "http_401" }), "full scene-shape 401 is a verdict")
    assertTrue(IsAuthStatusVerdict({ status: 0 }) = false)
    assertTrue(IsAuthStatusVerdict({ status: 503 }) = false)
    assertTrue(IsAuthStatusVerdict({ error: "dns" }) = false)
    assertTrue(IsAuthStatusVerdict(invalid) = false)
    assertTrue(IsAuthStatusVerdict({}) = false)
    print "TestPlayerAuthStatusVerdictHelper passed"
end sub

' ===============================================================
' S-roku-021 [phlix-roku-022] MEDIUM - the reportProgress twin of
' the createSession law this file already pins. The retired arm
' treated ANY data=invalid answer as the dead-session verdict
' ("401 after refresh exhaustion makes data invalid"), so an
' ok-without-payload progress reply (boxed/failed-parse, the
' RT-092 shape family) or a transport bucket ran
' ShowProgressAuthError - StopPlayback + sign-in ceremony - over a
' healthy session. The createSession arm gates with
' IsAuthStatusVerdict first (:1408); this is the same gate, the
' same observables, the same component walk (seedPlayerProgress
' reuses seedPlayerSession's harness seams, minus the op latch).
' ===============================================================

sub seedPlayerProgress(g as Object)
    ' Same component walk as seedPlayerSession, minus the createSession
    ' op latch: the reportProgress arm answers when currentOp is
    ' "reportProgress" (or empty for the legacy dispatch paths).
    seedPlayerSession(g, false)
    g.currentOp = "reportProgress"
end sub

sub TestPlayerProgressOkNoDataRetriesSilently()
    ' THE RED-FIRST LEG AT BASE: ok:true with an unparseable/absent
    ' payload fell into ShowProgressAuthError - a live session torn
    ' down by a malformed answer. Post-cure it is a counted failure:
    ' the periodic tick retries silently (no overlay, no stop, no
    ' warning below the consecutive threshold).
    g = GetGlobalAA()
    seedPlayerProgress(g)
    resp = { op: "reportProgress", ok: true, status: 200, data: invalid }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth = false, "ok-without-data is not a token verdict")
    assertTrue(g.errorOverlay.visible = false, "the auth overlay must stay hidden on a boxed answer")
    assertTrue(g.videoPlayer.control <> "stop", "a malformed answer must not stop playback")
    assertEqual(g.progressConsecutiveFailures, 1, "a counted failure leaves the retry to the periodic tick")
    assertEqual(g.syncStatusLabel.text, "", "one counted failure stays silent - the warning needs 3")
    print "TestPlayerProgressOkNoDataRetriesSilently passed"
end sub

sub TestPlayerProgressTransportFailureDoesNotLogout()
    ' A DNS outage answers nothing about the token; pre-fix the
    ' data=invalid inference logged the user out anyway.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    resp = { op: "reportProgress", ok: false, status: 0, data: invalid, error: "dns" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth = false, "a transport failure is not a token verdict")
    assertTrue(g.errorOverlay.visible = false)
    assertTrue(g.videoPlayer.control <> "stop", "transport failure must not stop playback")
    assertEqual(g.progressConsecutiveFailures, 1)
    print "TestPlayerProgressTransportFailureDoesNotLogout passed"
end sub

sub TestPlayerProgressAbsentStatusFailSafe()
    ' A refusal that never reached HTTP carries no status at all
    ' (ApplyEnvelope mirrors it only from transport envelopes) -
    ' unclassifiable must never wipe, the same keep-arm as :1408.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    resp = { op: "reportProgress", ok: false, data: invalid, error: "invalid_content_id" }
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth = false, "no HTTP answer is no token verdict")
    assertTrue(g.videoPlayer.control <> "stop")
    assertEqual(g.progressConsecutiveFailures, 1)
    print "TestPlayerProgressAbsentStatusFailSafe passed"
end sub

sub TestPlayerProgressThreeFailuresWarnsNonBlocking()
    ' The counter law the fall-through feeds: three consecutive
    ' non-verdict failures land the non-blocking advisory - and
    ' still no auth ceremony.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    resp = { op: "reportProgress", ok: false, status: 503, data: invalid, error: "Provider unavailable" }
    OnProgressResponse(playerProgressEvent(resp))
    OnProgressResponse(playerProgressEvent(resp))
    assertEqual(g.progressConsecutiveFailures, 2, "two failures stay below the warning threshold")
    assertEqual(g.syncStatusLabel.text, "")
    OnProgressResponse(playerProgressEvent(resp))
    assertEqual(g.progressConsecutiveFailures, 3)
    assertEqual(g.syncStatusLabel.text, "Progress not being saved — check connection")
    assertTrue(g.errorIsAuth = false, "the warning is non-blocking, never a logout")
    assertTrue(g.videoPlayer.control <> "stop")
    print "TestPlayerProgressThreeFailuresWarnsNonBlocking passed"
end sub

sub TestPlayerProgressExpiredTokenStillLogsOut()
    ' OPPOSITE DIRECTION PIN, behavior UNCHANGED: the verdict this
    ' arm exists for - an answered 401 after the upstream
    ' refresh-once was spent, credentials cleared, data invalid -
    ' keeps the full ceremony and resets the counter.
    g = GetGlobalAA()
    seedPlayerProgress(g)
    resp = { op: "reportProgress", ok: false, status: 401, data: invalid, error: "http_401" }
    g.progressConsecutiveFailures = 2
    OnProgressResponse(playerProgressEvent(resp))
    assertTrue(g.errorIsAuth, "answered 401 must keep the sign-in ceremony")
    assertTrue(g.errorOverlay.visible, "auth overlay must still surface on a real 401")
    assertEqual(g.videoPlayer.control, "stop")
    assertEqual(g.progressConsecutiveFailures, 0, "the verdict resets the counter")
    print "TestPlayerProgressExpiredTokenStillLogsOut passed"
end sub

sub TestProgressWarningClearIsLocalizedCopy()
    ' S-roku-57 [phlix-roku-084/060]: the advisory copy rides the catalog and
    ' the label clear is EQUALITY against what SetProgressWarning rendered.
    ' The retired Left-7 "Progress" matcher knew only English — it stranded
    ' every localized advisory (and never matched the mark-watched line at
    ' all) on the label after a later success. German copy first: the clear
    ' must find what it wrote by identity, not by an English prefix.
    g = GetGlobalAA()
    g.syncPanel = { visible: false }
    g.syncStatusLabel = { text: "", visible: true }
    ' The toast door on brs has no attachable scene: show() queues
    ' pre-attach, and a LATER setScene drains that queue into deliver(),
    ' which walks GetParent() off the invalid scene and crashes the harness
    ' (the device drain path is pinned by PlayerSceneProgressBaseline). One
    ' SetProgressWarning per prior leg never drains; this leg renders several
    ' advisories in one process, so the pre-attach queue is cleared at each
    ' seam — the label custody under test lives entirely in the label.
    GetToastManager()._pending = []
    g.playerWarningCopy = { player_save_failed: "Fortschritt wird nicht gespeichert — Verbindung prüfen" }
    SetProgressWarning(PlayerCopyText("player_save_failed"))
    assertEqual(g.syncStatusLabel.text, "Fortschritt wird nicht gespeichert — Verbindung prüfen", "the German advisory renders verbatim")
    ClearProgressWarning()
    assertEqual(g.syncStatusLabel.text, "", "a localized advisory clears by equality")

    ' Arm 2: the English advisory still clears on success — the retired
    ' matcher's promise is preserved by identity, not regressed.
    GetToastManager()._pending = []
    g.playerWarningCopy = { player_save_failed: "Progress not being saved — check connection" }
    SetProgressWarning(PlayerCopyText("player_save_failed"))
    assertEqual(g.syncStatusLabel.text, "Progress not being saved — check connection")
    ClearProgressWarning()
    assertEqual(g.syncStatusLabel.text, "")

    ' Arm 3: a label owned by something else (SyncPlay status or any other
    ' writer) is never wiped by this clear.
    GetToastManager()._pending = []
    g.playerWarningCopy = { player_save_failed: "O progresso não está sendo salvo — verifique sua conexão" }
    SetProgressWarning(PlayerCopyText("player_save_failed"))
    g.syncStatusLabel.text = "Sincronizzato"
    ClearProgressWarning()
    assertEqual(g.syncStatusLabel.text, "Sincronizzato", "the clear never touches a label it did not write")
    print "TestProgressWarningClearIsLocalizedCopy passed"
end sub
