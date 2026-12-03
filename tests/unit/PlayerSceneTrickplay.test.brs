' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneTrickplay.test.brs

' ===============================================================
' S-roku-12 [phlix-roku-013] HIGH - trickplay scrubbing must read
' the REAL route. components/PlayerScene.brs rides the EXTRA_SOURCES
' door (one component per suite, W14L1 law; the ProgressBaseline,
' SessionClassification and FinalizeOrder files already own the
' OTHER PlayerScene door entries - this suite never touches them).
'
' The bug class: the R6.10 block read m.playbackInfo.trickplay_bif_url
' - a key NO server playback-info response ever carried - so the
' bifDisplay wiring was theater: it could never fire on any device.
' The cure dispatches GET /media/{id}/trickplay (the real
' MediaItemController::getTrickplay answer {sprite_url, timeline_url,
' trickplay_bif_url?}, signed URLs, bif key present ONLY when the
' .bif exists) through a dedicated task node and applies the response.
'
' What is executed here (the acceptance law is the ROUTE CALL SHAPE -
' the path itself is tuple-pinned against the vendored server
' manifest by tests/scripts/verify-route-manifest.mjs, and the
' content-id limb of the op by ContentIdGuard.test.brs):
'   1. dispatch: op token, itemId threading, control="run";
'   2. skip-if-busy guard (CHECK 11 doctrine - a second scrub fetch
'      must never conjoin on the in-flight task node);
'   3. empty/invalid itemId never dispatches;
'   4. apply: a signed bif URL lands byte-exact on bifDisplay;
'   5. tolerated no-ops: absent key, envelope failure, hostile
'      non-String value (the boxed-roString / numeric family - every
'      leg below runs to its print trailer; an aborted sub has no
'      trailer and the harness convicts it);
'   6. op-gate: a foreign response on this node is ignored.
' ===============================================================

sub seedPlayerTrickplay(g)
    ' Minimal live-player state the two dispatched subs evaluate. The
    ' task dict is a stand-in for the roSGNode: state is what the busy
    ' guard reads, control/request are what the dispatch writes land on
    ' (observable without a device task host, the same seam the
    ' SessionClassification suite uses for progressTask).
    g.itemId = "3f2504e0-4f89-11d3-9a0c-0305e4b66334"
    g.videoPlayer = { bifDisplay: "" }
    g.trickplayTask = { state: "", control: "", request: invalid }
end sub

function trickplayEvent(resp as Object) as Object
    ' Event stand-in on the established closure-over-m pattern: the
    ' product sub only ever calls event.getData().
    return {
        getData: function() as Object
            return m.respBox
        end function
        respBox: resp
    }
end function

sub TestTrickplayDispatchCarriesRouteCallShape()
    ' THE acceptance leg: the scene dispatches exactly the op token the
    ' ApiTask branch and the ApiClient method were wired under (the
    ' three-coupled-edits law - identical op string on all three).
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    RequestTrickplay()
    assertTrue(g.trickplayTask.request <> invalid, "dispatch must set a request")
    assertEqual(g.trickplayTask.request.op, "getTrickplay")
    assertEqual(g.trickplayTask.request.itemId, "3f2504e0-4f89-11d3-9a0c-0305e4b66334")
    assertEqual(g.trickplayTask.control, "run")
    print "TestTrickplayDispatchCarriesRouteCallShape passed"
end sub

sub TestTrickplayBusyGuardDropsSecondDispatch()
    ' CHECK 11 skip-if-busy: a run in flight must not be restarted or
    ' conjoined - request/control stay untouched.
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    g.trickplayTask.state = "run"
    RequestTrickplay()
    assertTrue(g.trickplayTask.request = invalid, "busy task must not receive a second request")
    assertTrue(g.trickplayTask.control = "", "busy task must not be re-run")
    print "TestTrickplayBusyGuardDropsSecondDispatch passed"
end sub

sub TestTrickplayEmptyItemIdNeverDispatches()
    ' Both shipped "no item" shapes: the field default "" and invalid.
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    g.itemId = ""
    RequestTrickplay()
    assertTrue(g.trickplayTask.request = invalid, "empty itemId must not dispatch")
    g.itemId = invalid
    RequestTrickplay()
    assertTrue(g.trickplayTask.request = invalid, "invalid itemId must not dispatch")
    print "TestTrickplayEmptyItemIdNeverDispatches passed"
end sub

sub TestTrickplayResponseSetsBifDisplayByteExact()
    ' The happy path: server hands the signed bif URL, Video node gets
    ' it unchanged (scene mints nothing, rewrites nothing).
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    signed = "https://honeypot.example/api/v1/trickplay/job-1/thumbs.bif?exp=1790000000&sig=abc123"
    OnTrickplayResponse(trickplayEvent({ op: "getTrickplay", ok: true, data: { trickplay_bif_url: signed } }))
    assertEqual(g.videoPlayer.bifDisplay, signed)
    ' Contract identity: TextOrEmpty passes a real String through untouched
    ' (Utilities.brs docblock), so byte-exact application == helper output.
    assertEqual(g.videoPlayer.bifDisplay, TextOrEmpty(signed))
    print "TestTrickplayResponseSetsBifDisplayByteExact passed"
end sub

sub TestTrickplayResponseAbsentKeyIsToleratedNoOp()
    ' Contract truth: the server OMITS trickplay_bif_url when no .bif
    ' exists (never nulls it). Absence must scrub on silently - the
    ' envelope is ok, the item simply has no strip yet.
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    OnTrickplayResponse(trickplayEvent({ op: "getTrickplay", ok: true, data: { sprite_url: "https://s/sp.jpg", timeline_url: "https://s/timeline.json" } }))
    assertTrue(g.videoPlayer.bifDisplay = "", "absent bif key must leave the scrub strip unset")
    print "TestTrickplayResponseAbsentKeyIsToleratedNoOp passed"
end sub

sub TestTrickplayResponseHostileValueIsNoOp()
    ' The boxed-family leg: a numeric (or any non-String) value under
    ' the key is hostile/contract-breaking data - TextOrEmpty's
    ' type-gate must swallow it, and the sub must still REACH its
    ' trailer (a silent mid-sub abort is the estate hazard this shape
    ' exists to convict).
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    OnTrickplayResponse(trickplayEvent({ op: "getTrickplay", ok: true, data: { trickplay_bif_url: 42 } }))
    assertTrue(g.videoPlayer.bifDisplay = "", "non-String bif value must be refused")
    OnTrickplayResponse(trickplayEvent({ op: "getTrickplay", ok: true, data: { trickplay_bif_url: {} } }))
    assertTrue(g.videoPlayer.bifDisplay = "", "AA bif value must be refused")
    print "TestTrickplayResponseHostileValueIsNoOp passed"
end sub

sub TestTrickplayResponseFailureEnvelopeIsNoOp()
    ' 404/400/5xx from the route (unknown item, empty id, server down)
    ' ride back as !ok envelopes - tolerated, never user-visible.
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    OnTrickplayResponse(trickplayEvent({ op: "getTrickplay", ok: false, error: "not_found", data: invalid }))
    assertTrue(g.videoPlayer.bifDisplay = "", "failed envelope must not set the strip")
    print "TestTrickplayResponseFailureEnvelopeIsNoOp passed"
end sub

sub TestTrickplayResponseForeignOpIgnored()
    ' Belt for the dedicated-node law: a response carrying any other op
    ' token on this task node changes nothing.
    g = GetGlobalAA()
    seedPlayerTrickplay(g)
    OnTrickplayResponse(trickplayEvent({ op: "getItemPlaybackInfo", ok: true, data: { trickplay_bif_url: "https://s/elsewhere.bif" } }))
    assertTrue(g.videoPlayer.bifDisplay = "", "foreign op response must be ignored")
    print "TestTrickplayResponseForeignOpIgnored passed"
end sub
