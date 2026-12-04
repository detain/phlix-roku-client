#!/usr/bin/env node
/*
 * Headless unit-test harness for the Phlix Roku client (M-ROKU-15 cure).
 *
 * For the life of this repo the .test.brs suites under tests/unit were "green
 * on paper, never executed": no CI job, no local runner, and the assertTrue/
 * assertEqual/assertNotEqual* helpers they call were defined NOWHERE (a
 * rooibos-era fiction). This harness ends that: it executes the pure-logic
 * suites off-device with the `brs` BrightScript interpreter (a devDependency),
 * one interpreter run per test, and fails loudly on assertion failures and
 * runtime crashes.
 *
 * Design notes:
 *   - `brs.execute(files, {root})` executes files sequentially in one global
 *     scope and registers each function when its declaration statement runs,
 *     so load order is: assertion prelude -> resolved source deps (closure)
 *     -> suite file -> generated dispatcher (declared, then called last).
 *   - Source dependency files are resolved by symbol: every global function/
 *     sub declared under source/lib and source is indexed, and the closure of
 *     what a suite references (plus what those files reference) is loaded.
 *   - Suites needing live devices, sockets, task hosts, or function-object
 *     state are NOT silently dropped: they are listed in EXCLUDED with a
 *     concrete reason and a pointer to the leg that covers the same laws
 *     on-device (scripts/verify-runtime.sh). Silent absence was the original
 *     sin. Scene-graph nuance (w12L3-R3, probe-measured): brs 0.45 mocks
 *     GENERIC content nodes well enough to drive component subs directly
 *     (CreateObject("roSGNode","ContentNode") answers a node supporting
 *     CreateChild/GetChild/property get+set, and an unset field answers the
 *     device default ""), so component-scope behavior can ship headless
 *     conviction through EXTRA_SOURCES below instead of relocating product
 *     code into source/ for test reach.
 *
 * Usage:  node tests/scripts/run-headless-unit.mjs [--suite Name] [--list]
 * Exit:   0 all allow-listed suites fully green; 1 any FAIL/CRASH; 2 usage.
 */
import fs from "fs";
import os from "os";
import path from "path";
import { createRequire } from "module";

const require = createRequire(import.meta.url);

const REPO = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..", "..");

function loadBrs() {
    const candidates = [];
    if (process.env.BRS_MODULE) candidates.push(path.resolve(process.env.BRS_MODULE));
    candidates.push("brs");
    for (const c of candidates) {
        try { return require(c); } catch (e) { /* next candidate */ }
    }
    console.error("brs interpreter not resolvable (npm ci; or BRS_MODULE=/path/to/brs). Tried: " + candidates.join(", "));
    process.exit(1);
}

// --- suite allow-list -------------------------------------------------------
// Every entry must be green before it is admitted; removals need a reason.
const ALLOWED = [
    "SyncPlayProtocol", "TranslateWithParams", "ApiEnvelope", "SyncPlayErrors",
    "Utilities", "Utilities2", "CaptionsMode", "SkipButton", "SleepTimer",
    "ContentIdGuard", "Discovery", "RedirectCustody", "Storage",
    "HubRelayOriginLaw", "WireGuard", "AuthManager", "ApiClient",
    "AppContext", "PhlixApp", "SyncPlayManager", "SyncPlayWsTls", "PanelStack",
    "SyncPlayJoinCode", "DetailSceneYear", "TrackSelection",
    // W14L1: four scene-routines suites drive one component each through
    // the EXTRA_SOURCES door (RT-047/048/049/091). One component per suite
    // is mandatory, not tidiness: the scenes share plain-text function
    // names (Init/Teardown/OnApiResponse/LoadMoreItems...) and brs refuses
    // duplicate declarations in one program.
    "AdminScanRoutines", "LibrarySceneRoutines", "SearchSceneRoutines", "HomeSceneRoutines",
    "FavoritesSceneRoutines", "CollectionSceneRoutines",
    // S-roku-27: the progress-report baseline reset law lives in component
    // scope (SeekRelative/OnPositionUpdate); same one-component-per-suite door.
    "PlayerSceneProgressBaseline",
    // S-roku-56: the createSession failure-classification law lives in
    // component scope (OnProgressResponse/IsAuthStatusVerdict); second
    // PlayerScene door entry, separate per-test interpreter runs.
    "PlayerSceneSessionClassification",
    // S-roku-07: the finalize-ordering law (report before complete + the
    // post-completion progress gate) and the error-dialog survival law
    // (stopped arm / BACK defer ClosePlayer while the modal is up) live in
    // component scope (StopPlayback/ReportProgress/OnPlayerStateChange/
    // OnBackPressed); third PlayerScene door entry, per-test runs.
    "PlayerSceneFinalizeOrder",
    // S-roku-06: the Up Next chain's busy queue-or-retry, presentation-time
    // countdown, resume threading and the bounded handoff shell - component
    // scope (ShowUpNextCard/OnUpNextResponse/OnUpNextPlayNow/
    // OnUpNextItemResponse/DrainUpNextQueue/OnUpNextRetryTimerFire/
    // OnChildRequestClose); fifth PlayerScene door entry, per-test runs.
    "PlayerSceneUpNext",
    // S-roku-55 r1: the legacy transport-key alias map is component-scope
    // (components/RemoteKeys.brs); the pure function rides the same door.
    "RemoteKeys",
    // S-roku-37 r1: the collection picker's wire-truth laws (membership map,
    // row shape law, mode/rows/exit/index resolution) are component-scope
    // pure functions in components/DetailScene.brs; second DetailScene door
    // entry, per-test interpreter runs (the PlayerScene pair precedent).
    "DetailSceneCollectionPicker",
    // S-roku-12: the trickplay/BIF scrub read's dispatch shape and response
    // application are component scope (RequestTrickplay/OnTrickplayResponse
    // in PlayerScene.brs); fourth PlayerScene door entry, per-test runs.
    "PlayerSceneTrickplay",
    // S-roku-09: the Quick Connect pairing laws (server-mint code/secret
    // shape mirror, status-decision table, one-shot payload gates, backoff
    // cadence, give-up ceiling, task shape guard) are pure functions in
    // source/lib/QuickConnectLaws.brs - an indexed module, no component
    // door (the CollectionPickerLaws r3/r4 precedent).
    "QuickConnectPairing",
    // S-roku-10: the self-service profile-switch laws (PIN shape mirror,
    // verify-verdict table with structural-code-first conviction, re-mint
    // adopt gate, defensive row reads, task-thread shape guard) are pure
    // functions in source/lib/ProfileSwitchLaws.brs - an indexed module,
    // no component door (the QuickConnectLaws precedent).
    "ProfileSwitchLaws",
    // S-roku-47: the marker create/list/delete judgement laws are pure
    // functions in source/lib/MarkerLaws.brs - an indexed module, no
    // component door (the CollectionPickerLaws r3/r4 precedent).
    "MarkerLaws",
];
// Suites kept off the headless list and why (measured, not assumed — each
// entry was run and its crash reason recorded in the W-min91 fixlog).
// [S-roku-17] The Storage and AppContext suite-level exclusions are LIFTED:
// the function-object singleton wall they cited (Storage.brs 'non-iterable'
// crash) is cured at the source — Storage() now carries its singleton on
// GetGlobalAA(), so the whole Storage suite (4/4 green, measured) and five
// AppContext legs execute headless. AppContext's six stragglers moved to
// EXCLUDED_TESTS with per-leg measured reasons; the ApiClient suite stays
// suite-level blocked one layer deeper (ChannelInfo wall, S-roku-17b).
const EXCLUDED = {
    ApiClient: "brs gap [S-roku-17 re-measured]: the Storage() function-object wall this note used to cite is CURED at the source (Storage.brs now carries the singleton on GetGlobalAA()); all 9 legs still crash, now one layer deeper — the ApiClient() constructor chain reaches ChannelInfo()'s function-object cache (AppContext.brs:352 'Attempting to retrieve property from non-iterable value', crash x9 measured); S-roku-17b territory; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap); wall shape pinned by EXCLUSION_CHECKS",
    // [S-roku-19] The Theme suite is retired (delete-path, not re-aim): the
    // 7-sub file drove `Theme()`/`THEME_*` symbols with zero definitions
    // anywhere in this repo's source/ or components/ (grep re-verified at
    // this commit: `grep -rniE '^\s*(function|sub)\s+Theme\b' source components`
    // = 0 hits; no `THEME_` constant; the only *theme* file in the tree was
    // the test itself), so the suite never ran on-device (it is deliberately
    // absent from tests/rooibos/*.spec.bs and the bsconfig.rooibos.json remap
    // — see tests/rooibos-NOTES.md "Theme 7" paragraph) nor headless. The old
    // exclusion note ("the tests never ran anywhere, device included. Delete-
    // or-rebuild is follow-up work") is now discharged by construction: the
    // fictional file is gone, so there is no suite left to exclude and no
    // reference to an undefined symbol survives here.
};

// Per-test brs interpreter gaps: the test or the code it drives uses a
// construct brs does not implement the way the device does. Each entry cites
// the MEASURED construct (crash line or boxed-shape detail from the run log);
// EXCLUSION_CHECKS below re-verifies the ones with a checkable shape.
const EXCLUDED_TESTS = {
    SyncPlayProtocol: {
        // [S-roku-16] Whole block re-measured on brs 0.45 against the shipped
        // product (line anchors are this commit's). Two legs LEAVING this list:
        // TestSyncPlayProtocolBuildHandshakeRequest and ...WithBearerOffer were
        // excluded for a "BuildHandshakeRequest .Push path" that does not exist
        // (the builder is pure string ops, SyncPlayProtocol.brs:534-550); the
        // real blocker was the test-side NewWebSocketKey() call, now replaced
        // by a literal sample key — both legs execute. TestSyncPlayProtocol-
        // BuildHandshakeRequest* keys are re-admitted, the rest stay:
        TestSyncPlayProtocolNewWebSocketKey: "brs gap: brs 0.45 has NO roByteArray component at all (grep node_modules/brs/lib = zero); product-internal CreateObject(\"roByteArray\") at SyncPlayProtocol.brs:488 returns invalid and the first ba.Push :491 throws 'Push' is not a function (measured). Generator itself must stay on-device",
        TestSyncPlayProtocolNewWebSocketKeyUniqueness: "brs gap: same :488/:491 roByteArray-invalid .Push crash through the same generator (measured)",
        TestSyncPlayProtocolBuildClientFrameEmpty: "brs gap: product-internal frame = CreateObject(\"roByteArray\") at SyncPlayProtocol.brs:126 is invalid; first frame.Push :132 throws 'Push' is not a function (measured) — every outbound builder leg rides this one crash",
        TestSyncPlayProtocolBuildCloseFrame: "brs gap: empty = CreateObject(\"roByteArray\") at :184 → delegates to BuildClientFrame → :132 .Push throws (measured)",
        TestSyncPlayProtocolBuildPongFrame: "brs gap: delegates payloadBA onto BuildClientFrame at :189-190 → :132 .Push throws (measured)",
        TestSyncPlayProtocolBuildTextFrame: "brs gap: ba = CreateObject(\"roByteArray\") at :177 is invalid; ba.FromAsciiString :178 throws 'FromAsciiString' is not a function (measured)",
        TestSyncPlayProtocolRemainderBuffer: "brs gap: DOUBLE — the test-side buf = CreateObject(\"roByteArray\") at test:325 dies at buf.Push test:326, AND the product path is equally unrunnable here (out invalid at :407 → out.Push :412, measured), so re-admission with a native array would still crash; device runs execute it (Rooibos plan)",
        TestSyncPlayProtocolRemainderBufferWithInvalid: "brs gap: product returns the invalid out object headless (:407-408 — on device the same guard answers an EMPTY roByteArray the test can Count); remainder.Count() test:341 then throws 'Count' is not a function on invalid (measured shape divergence)",
        TestSyncPlayProtocolXorByte: "brs gap: 'not' on integers unsupported (brs 'not' is logical-only, device is bitwise); product XorByte body SyncPlayProtocol.brs:202-203 throws 'Attempting to NOT non-boolean value' (measured); pinned by EXCLUSION_CHECKS (no roByteArray inside, 'not' still present)",
        TestSyncPlayProtocolHandshakeAcceptedInvalid: "brs gap: brs refuses invalid for the 'as String' formal at SyncPlayProtocol.brs:567 (measured signature-mismatch throw); the device coerces invalid to '' and the product guard answers — pinned by EXCLUSION_CHECKS; device runs execute it",
        TestSyncPlayProtocolDecodeInvalidInput: "brs gap: same invalid-to-typed-String-formal strictness at SyncPlayProtocol.brs:701 (measured throw on the invalid arm; the ''-arm is legal headless but the leg is atomic); pinned by EXCLUSION_CHECKS",
        // [S-roku-16] DISCOVERED BY ARMING TRAILER_REQUIRED_SUITES: these five
        // legs executed 'green' all along but NEVER reached their trailers —
        // brs aborts (loudly to stderr, silently to the HDR-OK dispatcher) on
        // the product's `as Double` typed returns when the value flowing in is
        // a Float (brs keeps the two distinct; the device coerces). The abort
        // point is the first GetOffset/Max1 call in each sub. Prior to the
        // trailer door these were VACUOUS passes; exclusion converts them into
        // honest headless-absences while the Rooibos device plan keeps running
        // them for real on-box.
        TestSyncPlayProtocolTimeSyncInitialState: "brs gap: GetOffset/GetLatency declare 'as Double' (SyncPlayProtocol.brs:816/:821) and brs aborts the Float return at :817 'Attempting to return value of type Float, but function declares Double' (measured); device coerces; device runs execute it — pinned by EXCLUSION_CHECKS",
        TestSyncPlayProtocolMax1: "brs gap: Max1 as Double formal/return at :810 aborts at :811 on the same Float-vs-Double enforcement (measured); device runs execute it — pinned by EXCLUSION_CHECKS",
        TestSyncPlayProtocolReset: "brs gap: Reset asserts post-reset state through GetOffset → :817 Float-vs-Double abort (measured); device runs execute it — pinned by EXCLUSION_CHECKS",
        TestSyncPlayProtocolAddPongRejectsNegativeRtt: "brs gap: the rejection arms run, the follow-up GetOffset conviction aborts at :817 (measured); the leg is atomic — device runs it whole",
        TestSyncPlayProtocolAddPongRejectsExcessiveRtt: "brs gap: same :817 GetOffset abort after the ceiling-rejection arms (measured); device runs it whole",
    },
    TranslateWithParams: {
        TestTranslateWithParamsEqualsTranslateOnDegradedParams: "brs gap: Translate() -> LoadLocaleStrings._loaded function-object state (Utilities.brs:1462) — brs cannot carry properties on function objects",
        TestTranslateWithParamsNeverCrashesOnUnknownKey: "brs gap: same LoadLocaleStrings._loaded function-object state through Translate",
        TestTranslateWithParamsKnownCodeNeverEmpty: "brs gap: same LoadLocaleStrings._loaded function-object state through Translate",
    },
    Utilities: {
        TestConcurrentStreamLimitTextSelectionLaw: "brs gap: ConcurrentStreamLimitText -> TranslateWithParams -> Translate -> LoadLocaleStrings._loaded function-object state (Utilities.brs:1542) — the same exclusion family as the TranslateWithParams trio above; device runs execute it — now PINNED: S-roku-03 batch 1 puts the whole Utilities file in the Rooibos device plan (tests/rooibos/unit-batch.spec.bs + bsconfig.rooibos.json remap)",
        TestTrackAndChapterCountSelectionLaw: "brs gap: the four [S-roku-14c] count helpers -> TranslateWithParams -> Translate -> LoadLocaleStrings._loaded function-object state — same family as TestConcurrentStreamLimitTextSelectionLaw above (its 1542 ref was already era-stale; the measured crash point at this commit is Utilities.brs:1992); device runs execute it — PINNED at mint: tests/rooibos/unit-batch.spec.bs Utilities suite @it entry (the S-roku-03 batch 1 whole-file remap)",
    },
    WireGuard: {
        // RT-095: the catalog-minted GetErrorMessage returns now traverse
        // Translate(), landing these two legs on the EXCLUDED family below.
        TestGetErrorMessageTraversesGuardBeforeMap: "brs gap: Translate -> LoadLocaleStrings._loaded function-object state (Utilities.brs:1689) — same family as the Utilities2/TranslateWithParams exclusions; device runs execute it — now PINNED: S-roku-03 batch 1 puts the whole WireGuard file in the Rooibos device plan (tests/rooibos/unit-batch.spec.bs + bsconfig.rooibos.json remap)",
        TestGetErrorMessageSurvivesHostileEnvelopes: "brs gap: same LoadLocaleStrings function-object state through Translate",
    },
    Utilities2: {
        TestNormalizeServerUrlInvalid: "brs gap: brs refuses invalid for an 'as String' formal (NormalizeServerUrl, Utilities.brs:160) — the device coerces invalid to '' and the product guard answers; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Utilities2 file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestUrlEncodeInvalid: "brs gap: same invalid-to-typed-String-formal strictness (UrlEncode); device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Utilities2 file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestPhotoAlbumCaptionInvalid: "brs gap: PhotoAlbumCaption -> Translate -> LoadLocaleStrings function-object state (Utilities.brs:1462); device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Utilities2 file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestPhotoAlbumCaptionUnknown: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Utilities2 file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestPhotoAlbumCaptionEmpty: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Utilities2 file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestRatingLabelValid: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Utilities2 file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestRatingLabelOutOfRange: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Utilities2 file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
    },
    CaptionsMode: {
        TestCaptionsModeLabelsAreIndexParallel: "brs gap: CaptionsModeLabels -> Translate -> LoadLocaleStrings function-object state (Utilities.brs:1462); device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole CaptionsMode file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestCaptionsModeLabelMapsWireToLocalizedLabel: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole CaptionsMode file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestCaptionsModeLabelNormalizesSystemOff: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole CaptionsMode file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestCaptionsModeLabelPassesUnknownThrough: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole CaptionsMode file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
    },
    SleepTimer: {
        TestSleepTimerBuildPresetContent: "brs gap: the cancel row now speaks catalog copy — buildPresetContent -> Translate(\"player_sleep_timer\") [S-roku-14 r1] -> LoadLocaleStrings function-object state (measured at Utilities.brs:1981 — the same family as the CaptionsMode/TranslateWithParams/WireGuard entries); device runs execute it — the whole SleepTimer file rides the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
    },
    SyncPlayErrors: {
        TestLocalizeSyncPlayErrorUnknownCodeUsesServerMessage: "brs gap: LocalizeSyncPlayError -> Translate -> LoadLocaleStrings function-object state (Utilities.brs:1462); device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole SyncPlayErrors file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestLocalizeSyncPlayErrorKnownCodeNeverEmpty: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole SyncPlayErrors file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestLocalizeSyncPlayLocalErrorNeverEmpty: "brs gap: same LoadLocaleStrings function-object state through Translate; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole SyncPlayErrors file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
    },
    ContentIdGuard: {
        TestIsSafeContentIdRejectsNulByte: "brs gap: Chr(0) collapses to the empty string in brs (measured Len(Chr(0))=0), so the NUL the device embeds cannot be built here",
    },
    RedirectCustody: {
        TestResolveRedirectTargetShapes: "brs gap: Chr(0) collapses to \"\" in brs (measured Len(Chr(0))=0) — ResolveRedirectTarget's injection guard Instr(1,loc,Chr(0)) then fires on EVERY input here; the device sees a real NUL and the guard is inert on clean URLs (law unchanged); device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole RedirectCustody file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
    },
    Discovery: {
        TestClassifyUrlFailureUnreachableIsTheHonestDefault: "brs gap: brs refuses invalid for a typed formal (ClassifyUrlFailure) — device coerces; measured signature rejection; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Discovery file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestExtractServerOriginRejectsForeignSchemes: "brs gap: same invalid-to-typed-formal strictness (ExtractServerOrigin); device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Discovery file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestParseSsdpResponseRejectsGarbage: "brs gap: same invalid-to-typed-formal strictness (ParseSsdpResponse); device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Discovery file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
    },
    AuthManager: {
        // [S-roku-17] Re-anchored by measurement: the Storage() function-object
        // wall these legs cited is cured at the source; the surviving wall is the
        // ApiClient() constructor chain into ChannelInfo()'s function-object
        // cache. The three invalid-api legs (never constructing an ApiClient)
        // execute headless green; these six construct and crash at :352.
        TestAuthManagerInit: "brs gap [S-roku-17 re-measured]: leg constructs ApiClient() whose chain reaches ChannelInfo()'s function-object cache (AppContext.brs:352 'Attempting to retrieve property from non-iterable value', measured crash); the old Storage.brs:78 wall is cured (S-roku-17); S-roku-17b territory; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole AuthManager file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap); wall shape pinned by EXCLUSION_CHECKS",
        TestAuthManagerCheckAuthWithValidApi: "brs gap [S-roku-17 re-measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole AuthManager file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestAuthManagerLogout: "brs gap [S-roku-17 re-measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole AuthManager file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestAuthManagerLogoutWithApi: "brs gap [S-roku-17 re-measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole AuthManager file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestAuthManagerGetCurrentUser: "brs gap [S-roku-17 re-measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole AuthManager file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestAuthManagerGetCurrentUserAfterLogin: "brs gap [S-roku-17 re-measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction; device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole AuthManager file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
    },
    // [S-roku-17] AppContext suite re-admitted headless after the Storage
    // singleton cure — the five legs that never construct a client (state
    // readers and mode probes) execute green. The six stragglers stay out with per-leg MEASURED
    // reasons: four construct through the ApiClient chain and hit the same
    // ChannelInfo wall as the ApiClient suite (S-roku-17b territory); two are
    // test artifacts — they assert a non-empty server URL out of a clean
    // registry, where the product's unset arm legitimately answers "" (a
    // factory-fresh device fails the same way, so nothing real hides here).
    AppContext: {
        TestGetServerUrl: "test artifact (no brs gap) [S-roku-17 measured]: leg asserts url.Len() > 0 but headless starts with a clean registry and GetServerUrl's unset arm returns \"\" (AppContext.brs:31) — the leg depends on previously-chosen-server device state; the same arm is pinned by EXCLUSION_CHECKS; device runs with stored state execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestGetMediaBaseUrl: "test artifact (no brs gap) [S-roku-17 measured]: same clean-registry dependency as TestGetServerUrl — derives from server_url, so a fresh process answers \"\" and the Len() > 0 conviction fails (measured HDR-FAIL assertTrue); source unset arm pinned by EXCLUSION_CHECKS; device runs with stored state execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestGetApiClient: "brs gap [S-roku-17 measured]: GetApiClient() constructs ApiClient() whose chain reaches ChannelInfo()'s function-object cache (AppContext.brs:352 'Attempting to retrieve property from non-iterable value', measured crash x4 across these four legs) — same wall as the suite-level ApiClient exclusion; S-roku-17b territory; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap); wall shape pinned by EXCLUSION_CHECKS",
        TestGetHubApiClient: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352) reached through the hub-client construction; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestAppContextMultipleGetApiClient: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352) reached through repeated GetApiClient() construction; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestAppContextHubApiClientVsMediaApiClient: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352) reached through both client constructions; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
    },
    SyncPlayManager: {
        // [S-roku-17] Re-anchored by measurement: the Storage() function-object
        // wall these legs cited is cured at the source; the surviving wall is the
        // valid-ApiClient construction in each leg's setup, which reaches
        // ChannelInfo()'s function-object cache. The five invalid-api legs
        // (never constructing a client) execute headless green; these twelve
        // construct and crash at AppContext.brs:352.
        TestSyncPlayManagerInit: "brs gap [S-roku-17 measured]: the Storage() function-object wall this leg cited is cured at the source; the surviving wall is the valid-ApiClient construction in the leg setup reaching ChannelInfo()'s function-object cache (AppContext.brs:352 'Attempting to retrieve property from non-iterable value', measured crash) — S-roku-17b territory; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap); wall shape pinned by EXCLUSION_CHECKS",
        TestSyncPlayManagerGetGroupsWithNonArrayResult: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerLeaveGroupWithNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerIsInGroup: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerIsHostWhenNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerGetGroupIdWhenNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerGetSessionIdWhenNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerGetServerUrlWhenNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerGetGroupNameWhenNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerGetMemberCountWhenNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerBuildWsPartsWithNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestSyncPlayManagerUpdateFromGroupStateWithNoSession: "brs gap [S-roku-17 measured]: same ChannelInfo._cache wall class (AppContext.brs:352, measured) reached through the valid-ApiClient construction in the leg setup; device runs execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
    },
};

// Per-suite program files OUTSIDE the source/ symbol index (added w12L3-R3
// for the RT-036 render conviction): suites whose subject lives in component
// scope list it here and the harness loads the shipped file verbatim between
// the dependency closure and the suite. brs parses every component file
// cleanly (measured); unresolved runtime refs would crash the test loudly,
// never silently green. Suites WITHOUT an entry keep a byte-identical load
// set — the existing battery cannot shift shape through this door.
const EXTRA_SOURCES = {
    DetailSceneYear: ["components/DetailScene.brs"],
    // W13L3 RT-045: the warm-deeplink timer-release + in-flight-choke legs
    // drive components/PhlixApp.brs subs directly (same door, same law).
    PhlixApp: ["components/PhlixApp.brs"],
    // W14L1 RT-047/048/049/091: one scene behind each new door (see the
    // ALLOWED comment - shared plain-text names forbid co-loading).
    AdminScanRoutines: ["components/LibraryAdminActionsScene.brs"],
    LibrarySceneRoutines: ["components/LibraryScene.brs"],
    SearchSceneRoutines: ["components/SearchScene.brs"],
    HomeSceneRoutines: ["components/HomeScene.brs"],
    // W15L9-R2 RT-094: one scene behind each new door (same law).
    FavoritesSceneRoutines: ["components/FavoritesScene.brs"],
    CollectionSceneRoutines: ["components/CollectionScene.brs"],
    // W16L5 RT-093: the transport choke lives in components/ApiTask.brs —
    // OpCarriesContentId/ContentIdRequestRefused are pure, same door law.
    ContentIdGuard: ["components/ApiTask.brs"],
    // S-roku-27: the progress-report baseline + throttle gate are component-
    // scope (SeekRelative invalidates, OnPositionUpdate reports on next tick).
    PlayerSceneProgressBaseline: ["components/PlayerScene.brs"],
    // S-roku-56: createSession transport/5xx/auth classification, component
    // scope (OnProgressResponse retry-exhausted arm).
    PlayerSceneSessionClassification: ["components/PlayerScene.brs"],
    // S-roku-07: finalize ordering (StopPlayback/ReportProgress gate) +
    // error-dialog survival (OnPlayerStateChange stopped arm / OnBackPressed).
    PlayerSceneFinalizeOrder: ["components/PlayerScene.brs"],
    // S-roku-12: trickplay/BIF scrub dispatch shape + response application
    // (RequestTrickplay/OnTrickplayResponse), component scope.
    PlayerSceneTrickplay: ["components/PlayerScene.brs"],
    // S-roku-06: the Up Next chain (card/countdown/launch-queue/shell) is
    // component scope; the symbol index auto-resolves the source/lib
    // closure, so the door names only PlayerScene.brs.
    PlayerSceneUpNext: ["components/PlayerScene.brs"],
    // S-roku-55 r1: symbol index covers source/ only; the pure alias map in
    // components/RemoteKeys.brs rides the DetailSceneYear/PhlixApp door.
    RemoteKeys: ["components/RemoteKeys.brs"],
    // [S-roku-14] the headless SkipButton factory is retired - this suite now
    // drives the ONE live implementation. The legacy intro/outro logic is
    // component-scope (components/SkipButton.brs); the whole file rides the
    // same door, one component per suite (duplicate plain-text names).
    SkipButton: ["components/SkipButton.brs"],
    // S-roku-37 r3 fix: the component door for DetailSceneCollectionPicker is
    // GONE — the 14 pure picker laws now live in source/lib/CollectionPickerLaws.brs,
    // which the symbol index resolves normally (device program + headless suite
    // alike). The r4 review proved tail subs calling through the extras path bound
    // silently without executing their convictions; the indexed module is the cure.
};
// [S-roku-37 r4 fix] Opt-in completion sentinel: a sub that aborts mid-body (brs
// silent typed-boundary abort, r5 MAJOR-1) never prints its 'Name passed' trailer,
// so HDR-OK alone can mask a vacuous PASS. Suites listed here must reach trailers.
// Scoped opt-in per r5 INFO-1: the estate-wide vacuity sweep is closeout's.
// S-roku-12 r1: PlayerSceneTrickplay opts in — its suite header claims trailer
// conviction for every leg (and the hostile-value leg is themed on exactly that
// silent-abort class); reviewer mutation M5 proved all 8 legs reach their trailers
// today, so the claim is armed, not reworded.
const TRAILER_REQUIRED_SUITES = {
    DetailSceneCollectionPicker: true,
    // S-roku-47: every marker law leg prints its trailer; a silently
    // truncated brs leg must redden the battery, not vacuously pass.
    MarkerLaws: true,
    PlayerSceneTrickplay: true,
    // S-roku-06: every leg convicts through typed gates; a silently
    // truncated brs leg must redden the battery, not vacuously pass.
    PlayerSceneUpNext: true,
    // [S-roku-14] re-aimed onto the live component through the door: this
    // suite convicts the RT-003 parse boundary, so a silently truncated
    // leg must redden the battery instead of vacuously passing.
    SkipButton: true,
    // S-roku-09: every pairing leg convicts through typed gates; the suite
    // header claims trailer conviction for all eleven legs (the eleventh
    // joined with S-roku-09b's boxed-String leaf pin) - armed, not reworded.
    QuickConnectPairing: true,
    // S-roku-57: the advisory-copy legs convict through catalog equality;
    // all eight legs print trailers (the eighth joined with the mint), so a
    // silently truncated leg must redden the battery, not vacuously pass.
    PlayerSceneSessionClassification: true,
    // S-roku-10: every verdict-table and shape-guard leg pins a conviction
    // that the scene/task read paths depend on; the suite header claims
    // trailer conviction for all twelve legs (the twelfth joined with the
    // S-roku-10 fix1 render-latch table), so the claim is armed here.
    ProfileSwitchLaws: true,
    // [S-roku-16] armed with the framing family: every SyncPlayProtocol leg
    // (executed ones included the two re-admitted handshake builders and the
    // sixteen ParseFrames vectors) prints its name-bearing completion trailer
    // — the one stale trailer this file carried (EncodeDecode) was fixed in
    // the same commit, so the sentinel convicts every leg.
    SyncPlayProtocol: true,
    // [S-roku-17] the storage round-trip legs convict through real asserts;
    // all four print their completion trailers, so a silently truncated leg
    // must redden the battery rather than vacuously pass.
    Storage: true,
};

// --- symbol index -----------------------------------------------------------
function declNames(src) {
    const names = [];
    const re = /^\s*(?:function|sub)\s+([A-Za-z_][A-Za-z0-9_]*)/im;
    for (const line of src.split(/\r?\n/)) {
        const m = line.match(re);
        if (m) names.push(m[1].toLowerCase());
    }
    return names;
}

function buildIndex() {
    const index = new Map(); // lowercase name -> absolute file
    const files = [];
    for (const dir of ["source/lib", "source"]) {
        const full = path.join(REPO, dir);
        if (!fs.existsSync(full)) continue;
        const walk = (d) => {
            for (const e of fs.readdirSync(d, { withFileTypes: true })) {
                const p = path.join(d, e.name);
                if (e.isDirectory()) walk(p);
                else if (e.name.endsWith(".brs")) files.push(p);
            }
        };
        walk(full);
    }
    // Deeper dirs first so the more specific module wins ties (none today).
    for (const f of files.sort().reverse()) {
        for (const name of declNames(fs.readFileSync(f, "utf8"))) {
            if (!index.has(name)) index.set(name, f);
        }
    }
    return { index, files };
}

function referencedNames(src) {
    const names = new Set();
    const re = /(?<![.\w])([A-Za-z_][A-Za-z0-9_]*)\s*\(/gim;
    let m;
    while ((m = re.exec(src))) names.add(m[1].toLowerCase());
    return names;
}

// BrightScript's own stdlib keywords that the closure walker must not chase.
const BUILTINS = new Set([
    "if", "for", "while", "function", "sub", "print", "return", "end", "then", "else",
    "each", "type", "lcase", "ucase", "left", "right", "instr", "str", "val", "int",
    "fix", "abs", "sqr", "mid", "len", "asc", "chr", "string", "join", "split",
    "parsejson", "encodejson", "createdate", "createtime", "getglobalaa",
    "createobject", "run", "stop", "sleep", "getversion", "messagebox",
]);

function closureOf(seeds, index) {
    const queue = [...seeds];
    const files = new Set();
    const missing = [];
    const seen = new Set();
    while (queue.length) {
        const name = queue.shift();
        if (seen.has(name) || BUILTINS.has(name)) continue;
        seen.add(name);
        const file = index.get(name);
        if (!file) { missing.push(name); continue; }
        if (!files.has(file)) {
            files.add(file);
            for (const ref of referencedNames(fs.readFileSync(file, "utf8"))) queue.push(ref);
        }
    }
    return { files: [...files], missing: missing.filter((n) => !BUILTINS.has(n)) };
}

// --- prelude ----------------------------------------------------------------
const PRELUDE = `
sub __brsHdrFail(msg)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + msg
end sub
sub assertTrue(cond, msg = "")
    if not cond then __brsHdrFail("assertTrue: " + msg)
end sub
sub assertFalse(cond, msg = "")
    if cond then __brsHdrFail("assertFalse: " + msg)
end sub
function ToCompareText(v as dynamic) as String
    if v = invalid then return "invalid"
    t = type(v)
    if t = "roArray" or t = "roAssociativeArray" or t = "array" then
        return EncodeJSON(v)
    end if
    if t = "Boolean" then
        if v then return "true"
        return "false"
    end if
    return v + ""
end function
sub assertEqual(actual, expected, msg = "", note = "")
    if actual <> expected then
        print "HDR-DETAIL actual=[" + ToCompareText(actual) + "] expected=[" + ToCompareText(expected) + "] " + note
        __brsHdrFail("assertEqual: " + msg)
    end if
end sub
sub assertNotEqual(actual, expected, msg = "")
    if actual = expected then __brsHdrFail("assertNotEqual: " + msg)
end sub
' Device-faithful RIGHT (measured brs defect): brs implements Right(s, n) as
' Mid(s, len(s) - n) — off by one — so Right("01", 2) yields "0" here while
' the Roku device yields "01". Every zero-pad idiom in this repo
' (Right("0" + str(x).trim(), 2)) hits the defect exactly when the value is
' one digit. Declaring the function in-program shadows the builtin (probed),
' restoring device semantics for the run.
function Right(s as String, n as Integer) as String
    if n >= Len(s) then return s
    return Mid(s, Len(s) - n + 1)
end function
`;

// --- execution --------------------------------------------------------------
// Finds a top-level function/sub (BrightScript names are case-insensitive) in
// a source string and returns its body; "" when no definition exists. The
// exclusion self-check uses it so a brs-gap exclusion can only stand while the
// construct it MEASURED is still the one in the product code.
function functionBody(src, name) {
    const lines = src.split(/\r?\n/);
    // Top-level `function name(` / `sub name(` AND object-member `name: function`.
    const open = new RegExp("^\\s*(?:(?:function|sub)\\s+" + name + "\\b|" + name + ":\\s*(?:function|sub)\\b)", "i");
    const close = new RegExp("^\\s*end\\s+(function|sub)\\s*$", "i");
    for (let i = 0; i < lines.length; i++) {
        if (!open.test(lines[i])) continue;
        const body = [];
        for (let j = i + 1; j < lines.length && !close.test(lines[j]); j++) body.push(lines[j]);
        return body.join("\n");
    }
    return "";
}
(function selfCheckFunctionBody() {
    const sample = "function Foo()\n    x = Foo._s\nend function\nsub Bar()\nend sub\nobj = {\n    Baz: function()\n        y = 1\n    end function\n}\n";
    if (!/Foo\._s/.test(functionBody(sample, "foo"))) throw new Error("harness self-check: functionBody broken");
    if (!/y = 1/.test(functionBody(sample, "baz"))) throw new Error("harness self-check: functionBody misses AA-member form");
    if (functionBody(sample, "Missing") !== "") throw new Error("harness self-check: functionBody false-positive");
})();

// Each brs-gap exclusion must still describe the measured construct when the
// suite runs. If the product code changes such that the cited reason no longer
// explains the failure, the stale exclusion aborts the run (fail-loud, like
// every CHECK leg in scripts/verify-runtime.sh).
const EXCLUSION_CHECKS = {
    "SyncPlayProtocol::XorByte": (load) => {
        const body = functionBody(load("XorByte"), "XorByte");
        if (!body) throw new Error("exclusion check: XorByte definition not found");
        if (!/\bnot\b/i.test(body)) {
            throw new Error("exclusion stale: product XorByte body no longer uses 'not' — re-admit the test");
        }
        if (/roByteArray/i.test(body)) {
            throw new Error("exclusion mislabeled: XorByte body contains a roByteArray use, not a 'not' gap");
        }
    },
    // [S-roku-16] The framing exclusions carry their own product-shape pins:
    // while a leg sits excluded for an internal roByteArray use, that use must
    // still exist in the shipped body; if a future cure removes it, the
    // exclusion goes stale and the run aborts — forcing re-admission, the
    // same law the XorByte gate above enforces.
    "SyncPlayProtocol::BuildClientFrame": (load) => {
        const body = functionBody(load("BuildClientFrame"), "BuildClientFrame");
        if (!body) throw new Error("exclusion check: BuildClientFrame definition not found");
        if (!/CreateObject\s*\(\s*"roByteArray"/i.test(body)) {
            throw new Error("exclusion stale: BuildClientFrame no longer builds an internal roByteArray — re-admit the outbound-builder legs");
        }
    },
    "SyncPlayProtocol::BuildTextFrame": (load) => {
        const body = functionBody(load("BuildTextFrame"), "BuildTextFrame");
        if (!body) throw new Error("exclusion check: BuildTextFrame definition not found");
        if (!/roByteArray/i.test(body) || !/FromAsciiString/i.test(body)) {
            throw new Error("exclusion stale: BuildTextFrame no longer uses the roByteArray FromAsciiString path — re-admit the test");
        }
    },
    "SyncPlayProtocol::NewWebSocketKey": (load) => {
        const body = functionBody(load("NewWebSocketKey"), "NewWebSocketKey");
        if (!body) throw new Error("exclusion check: NewWebSocketKey definition not found");
        if (!/CreateObject\s*\(\s*"roByteArray"/i.test(body)) {
            throw new Error("exclusion stale: NewWebSocketKey no longer builds an internal roByteArray — re-admit the key-generation legs");
        }
    },
    "SyncPlayProtocol::RemainderBuffer": (load) => {
        const body = functionBody(load("RemainderBuffer"), "RemainderBuffer");
        if (!body) throw new Error("exclusion check: RemainderBuffer definition not found");
        if (!/CreateObject\s*\(\s*"roByteArray"/i.test(body)) {
            throw new Error("exclusion stale: RemainderBuffer no longer builds an internal roByteArray — re-admit the remainder legs");
        }
    },
    "SyncPlayProtocol::HandshakeAccepted": (load) => {
        const src = load("HandshakeAccepted");
        if (!/HandshakeAccepted:\s*function\s*\([^)]*as\s+String/i.test(src)) {
            throw new Error("exclusion stale: HandshakeAccepted no longer takes a typed 'as String' formal — re-admit the invalid-input leg");
        }
    },
    "SyncPlayProtocol::Decode": (load) => {
        const src = load("Decode");
        if (!/Decode:\s*function\s*\([^)]*as\s+String/i.test(src)) {
            throw new Error("exclusion stale: Decode no longer takes a typed 'as String' formal — re-admit the invalid-input leg");
        }
    },
    // [S-roku-16] Float-vs-Double typed-return family (the five timesync legs):
    // while the exclusion stands, the product must still DECLARE the Double
    // returns that brs cannot carry; a cure that widens them re-admits the legs.
    "SyncPlayProtocol::TimeSyncDoubleReturns": (load) => {
        const src = load("GetOffset");
        if (!/GetOffset:\s*function\s*\(\s*\)\s*as\s+Double/i.test(src) || !/Max1:\s*function\s*\([^)]*as\s+Double\)\s*as\s+Double/i.test(src)) {
            throw new Error("exclusion stale: the GetOffset/Max1 'as Double' shapes changed — re-admit the timesync legs");
        }
    },
    // [S-roku-17] The post-Storage-cure wall for every construction chain: while
    // the ChannelInfo-wall exclusions stand (ApiClient suite, AuthManager 6,
    // SyncPlayManager 12, AppContext 4), the product must still carry the
    // function-object cache; S-roku-17b's cure re-admits via this pin aborting.
    "ApiClient::ChannelInfoFunctionObject": (load) => {
        const body = functionBody(load("ChannelInfo"), "ChannelInfo");
        if (!body) throw new Error("exclusion check: ChannelInfo definition not found");
        if (!/ChannelInfo\._cache\s*<>\s*invalid/.test(body)) {
            throw new Error("exclusion stale: ChannelInfo no longer caches on the function object — re-admit the construction-chain legs");
        }
    },
    // [S-roku-17] The two AppContext clean-registry artifact legs: while they
    // stay out, the product must still answer the empty-string unset arm that
    // makes a fresh-process Len()>0 assertion fail on any platform.
    "AppContext::ServerUrlEmptyUnsetArm": (load) => {
        const body = functionBody(load("GetServerUrl"), "GetServerUrl");
        if (!body) throw new Error("exclusion check: GetServerUrl definition not found");
        if (!/return\s*""/.test(body)) {
            throw new Error("exclusion stale: GetServerUrl no longer answers the empty unset arm — re-admit the state-dependency legs");
        }
    },
};

const testRe = /^\s*sub\s+(Test[A-Za-z0-9_]*)/im;

function extractTests(src) {
    const names = [];
    for (const line of src.split(/\r?\n/)) {
        const m = line.match(testRe);
        if (m) names.push(m[1]);
    }
    return names;
}

async function main() {
    const argv = process.argv.slice(2);
    let only = null;
    if (argv.includes("--list")) {
        for (const s of ALLOWED) console.log("allowed " + s);
        for (const [s, why] of Object.entries(EXCLUDED)) console.log("excluded " + s + " — " + why);
        return 0;
    }
    if (argv.includes("--suite")) {
        only = argv[argv.indexOf("--suite") + 1];
        if (!only) { console.error("--suite needs a name"); return 2; }
    }
    const brs = loadBrs();
    const { index, files: sourceFiles } = buildIndex();
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "brs-unit-"));
    fs.writeFileSync(path.join(tmp, "manifest"), "title=BrsUnit\nmajor_version=0\nminor_version=0\nbuild_version=0\n");
    // W14L1 LW-034: stage tests/fixtures under the brs root so a suite can
    // ReadAsciiFile("pkg:/tests/fixtures/...") the VENDORED bytes (probe-
    // measured: ReadAsciiFile resolves pkg:/ against the execution root in
    // brs, so the .brs census test reads the real artifact, not a twin).
    // bsconfig ships tests/**/*.brs into the channel zip but NOT
    // tests/**/*.json - nothing under source/ or components/ ever reads
    // these fixtures (the battery and Check 99 are their only consumers),
    // so the zip stays lean and the pkg:/ leg only resolves under this
    // harness's staged root.
    if (fs.existsSync(path.join(REPO, "tests", "fixtures"))) {
        fs.cpSync(path.join(REPO, "tests", "fixtures"), path.join(tmp, "tests", "fixtures"), { recursive: true });
    }
    const preludePath = path.join(tmp, "__prelude.brs");
    fs.writeFileSync(preludePath, PRELUDE);

    // Stale exclusion gate before anything runs: a cited brs gap must still be
    // the construct in the product source, or the run aborts (fail-loud).
    for (const [key, check] of Object.entries(EXCLUSION_CHECKS)) {
        const [s] = key.split("::");
        const load = (fn) => {
            const f = index.get(fn.toLowerCase());
            if (f) return fs.readFileSync(f, "utf8");
            // AA-member declarations (XorByte lives inside the protocol object).
            for (const sf of sourceFiles) {
                const txt = fs.readFileSync(sf, "utf8");
                if (functionBody(txt, fn)) return txt;
            }
            return "";
        };
        try {
            check(load);
        } catch (e) {
            console.error("EXCLUSION CHECK FAILED [" + key + "]: " + (e && e.message ? e.message : e));
            fs.rmSync(tmp, { recursive: true, force: true });
            return 1;
        }
    }

    let total = 0, failed = 0, excluded = 0;
    const unitDir = path.join(REPO, "tests", "unit");
    const suites = (only ? [only] : ALLOWED).map((s) => {
        const file = path.join(unitDir, s + ".test.brs");
        if (!fs.existsSync(file)) { console.error("no such suite: " + s + " (" + file + ")"); process.exit(2); }
        return { s, file };
    });

    for (const { s, file } of suites) {
        if (EXCLUDED[s]) { console.log("EXCLUDED " + s + " — " + EXCLUDED[s]); continue; }
        const src = fs.readFileSync(file, "utf8");
        const tests = extractTests(src);
        const seeds = [...referencedNames(src)].filter((n) => index.has(n));
        const { files: deps, missing } = closureOf(seeds, index);
        // Never load the dispatcher's own name or assert helpers as deps.
        // EXTRA_SOURCES (w12L3-R3): component-scope files ride between the
        // closure and the suite; a missing entry file fails the run loudly.
        const extras = (EXTRA_SOURCES[s] || []).map((rel) => path.join(REPO, rel));
        for (const e of extras) {
            if (!fs.existsSync(e)) { console.error("EXTRA_SOURCES entry missing: " + e); return 2; }
        }
        const programBase = [preludePath, ...deps, ...extras, file];
        let suiteFails = 0;
        for (const t of tests) {
            const tReason = (EXCLUDED_TESTS[s] || {})[t];
            if (tReason) { excluded += 1; console.log("EXCLUDE " + s + "::" + t + " — " + tReason); continue; }
            total += 1;
            const dispatch = path.join(tmp, "__dispatch.brs");
            fs.writeFileSync(dispatch,
                "sub __Dispatch()\n    g = GetGlobalAA()\n    if g.doesExist(\"hdr_fails\") = false then g.addReplace(\"hdr_fails\", 0)\n    before = g.hdr_fails\n    " + t + "()\n    if g.hdr_fails = before then print \"HDR-OK " + s + "::" + t + "\" else print \"HDR-BAD " + s + "::" + t + "\"\nend sub\n__Dispatch()\n");
            let out = "";
            const collect = { write: (msg) => { out += msg; } };
            try {
                await brs.execute([...programBase, dispatch], { root: tmp, stdout: collect, stderr: collect });
            } catch (e) {
                const msgs = e && e.messages ? e.messages.join("\n") : String((e && e.message) || e);
                out += msgs;
            }
            let crashed = /HDR-BAD/.test(out) || !/HDR-OK /.test(out);
            if (!crashed && TRAILER_REQUIRED_SUITES[s] === true && !out.includes(t + " passed")) {
                console.log("NO-TRAILER " + s + "::" + t);
                crashed = true;
            }
            if (crashed) {
                failed += 1; suiteFails += 1;
                console.log("FAIL " + s + "::" + t);
                console.log(out.split(/\r?\n/).filter((l) => l.includes("HDR-") || l.includes("):")).slice(0, 6).map((l) => "     " + l).join("\n"));
            } else if (process.env.HEADLESS_UNIT_VERBOSE) {
                console.log("ok   " + s + "::" + t);
            }
        }
        const note = missing.length ? " (unresolved refs: " + missing.slice(0, 4).join(",") + (missing.length > 4 ? ",…" : "") + ")" : "";
        console.log(suiteFails === 0 ? "PASS " + s + " (" + tests.length + " tests)" + note
                                      : "SUITE " + s + ": " + suiteFails + "/" + tests.length + note);
    }
    fs.rmSync(tmp, { recursive: true, force: true });
    console.log("HEADLESS-UNIT total=" + total + " failed=" + failed + " excluded=" + excluded);
    return failed === 0 ? 0 : 1;
}

main().then((rc) => { process.exitCode = rc; }).catch((e) => { console.error(e); process.exitCode = 1; });
