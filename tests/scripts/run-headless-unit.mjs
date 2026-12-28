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
 *   - Coverage is asserted, not just printed (S-roku-18): full-battery runs
 *     check executed/suite totals against a measured floor, cap the excluded
 *     count, floor the EXCLUSION_CHECKS gate size, and the test extractor
 *     matches both `sub Test...` and `function Test...` declaration forms.
 *   - Trailer discipline is opt-OUT (S-roku-037 / finding roku-042): every
 *     executed leg must print its 'Name passed' completion sentinel unless
 *     its suite stands in TRAILER_EXEMPT_SUITES with a measured reason, and
 *     a tests/unit/*.test.brs file that is neither ALLOWED nor EXCLUDED
 *     reddens the run at boot — omission cannot report vacuous green.
 *
 * Usage:  node tests/scripts/run-headless-unit.mjs [--suite Name] [--list]
 * Exit:   0 all allow-listed suites fully green AND coverage floor held;
 *         1 any FAIL/CRASH or coverage-floor breach; 2 usage.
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
    // S-roku-43c: [phlix-roku-044] the enrichment-chain pure laws and the
    // scene serialization legs (door: components/DetailScene.brs).
    "DetailEnrichmentLaws", "DetailSceneExtrasChain",
    "SyncPlayProtocol", "TranslateWithParams", "ApiEnvelope", "SyncPlayErrors",
    "Utilities", "Utilities2", "CaptionsMode", "SkipButton", "SleepTimer",
    "ContentIdGuard", "Discovery", "RedirectCustody", "Storage",
    "HubRelayOriginLaw", "WireGuard", "AuthManager", "ApiClient",
    "AppContext", "PhlixApp", "SyncPlayWsTls", "PanelStack",
    "SyncPlayJoinCode", "DetailSceneYear", "TrackSelection",
    // W14L1: four scene-routines suites drive one component each through
    // the EXTRA_SOURCES door (RT-047/048/049/091). One component per suite
    // is mandatory, not tidiness: the scenes share plain-text function
    // names (Init/Teardown/OnApiResponse/LoadMoreItems...) and brs refuses
    // duplicate declarations in one program.
    "AdminScanRoutines", "LibrarySceneRoutines", "SearchSceneRoutines", "HomeSceneRoutines",
    "FavoritesSceneRoutines", "CollectionSceneRoutines",
    // S-roku-013: the photo-album windowing laws (page-append cursor, lazy
    // poster at build time, focus lookahead, bounded request shape) are
    // component scope; driven through the PhotoAlbumScene door with a fake
    // content recorder (brs has no roSGNode AddChild - the HomeScene gap).
    "PhotoAlbumSceneRoutines",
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
    // S-roku-40b: the playlist-manage escape laws (sentinel index/selection,
    // zero-collections escape, manager open gate, child identity) are pure
    // functions in components/DetailScene.brs; third DetailScene door entry.
    "DetailScenePlaylistManage",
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
    // S-roku-45b: the device-session list/revoke laws (id stringify guard,
    // current-flag read, caption composition, task-thread shape guard,
    // render-status latch) are pure functions in
    // source/lib/DeviceSessionsLaws.brs - an indexed module, no component
    // door (the ProfileSwitchLaws/QuickConnectLaws precedent).
    "DeviceSessionsLaws",
    // S-roku-47: the marker create/list/delete judgement laws are pure
    // functions in source/lib/MarkerLaws.brs - an indexed module, no
    // component door (the CollectionPickerLaws r3/r4 precedent).
    "MarkerLaws",
    // S-roku-39: the live-tv DVR laws (playback-target gate, delete-id
    // read, schedule-body builders, task-thread write guard, deletable
    // table) are pure functions in source/lib/LiveTvLaws.brs - an indexed
    // module, no component door (the DeviceSessionsLaws/MarkerLaws precedent).
    "LiveTvLaws",
    // S-roku-36: [phlix-roku-040] SPEC §3 inbound dispatch legs — the
    // chat/typing/queue/playback_sync arms, the §7 invention-drop decision,
    // and the host_transfer wire custody, driven through the component door.
    "SyncPlayTaskInboundLaws",
    // S-roku-36b: [phlix-roku-040] SPEC §3 inbound CONSUMPTION legs - the
    // roster/typing-expiry/queue/nudge-seek laws and the crown relay, driven
    // through the PlayerScene door.
    "PlayerSceneSyncPlayInbound",
    // S-roku-36c: [phlix-roku-040] SPEC §3 outbound SENDER half - the chat and
    // typing command arms and the payload-builder custody (trim/blank
    // non-frame conformant drop, strict-Boolean typing write law, task
    // member_id custody), driven through the task component door.
    "SyncPlayTaskOutboundLaws",
    // S-roku-35: [phlix-roku-059]+[phlix-roku-061] legs - the remembered
    // transport intent + post-re-join replay seam custody (queue/suppress/
    // invalidate/self-heal) and the playback server_time degradation flag,
    // driven through the task component door.
    "SyncPlayTaskTransportReplay",
    // S-roku-36c: the chat composer legs (joined gate, edge-latched typing
    // flip + 4 s idle self-retract, send/cancel fold custody, chrome resting
    // visibility) driven through the PlayerScene door.
    "PlayerSceneSyncPlayOutbound",
    // S-roku-40: the playlist scene legs (create/rename/delete request
    // shapes, write-action gate) driven through the PlaylistScene door.
    "PlaylistSceneRoutines",
    // S-roku-018: the quality-switch guard refusal leg (PlayHls stands the
    // one-shot switchingQuality guard down on every refusal so the next
    // genuine stop still reports session completion) is component scope;
    // eighth PlayerScene door entry, per-test runs.
    "PlayerSceneQualitySwitchGuard",
    // S-roku-019: the pre-manifest seek law (SeekRelative refuses a jump
    // while duration <= 0 instead of clamping the playhead to 0 and letting
    // the next tick POST a zero resume point over the server's stored one)
    // is component scope; ninth PlayerScene door entry, per-test runs.
    "PlayerSceneDurationGuard",
    // S-roku-023: the chapter index getter's boxed-shape gate (finding
    // roku-026) is component scope (GetChapterIndexAtPosition); tenth
    // PlayerScene door entry, per-test runs.
    "PlayerSceneChapterBelt",
    // S-roku-051: the bounded transcode-wait exit (degraded getTranscodeStatus
    // answers counted, advisory surfaced, give-up into the existing timeout
    // dialog at the named budget) is component scope (OnTranscodePollResponse/
    // HandleTranscodePollDegraded/TranscodePollFailureBudget/
    // startTranscodePollTimer); eleventh PlayerScene door entry, per-test runs.
    "PlayerSceneTranscodePollExit",
    // S-roku-002: the Up Next stop-custody law (a firmware "stopped"
    // arriving under the end-of-playback fallback or with the card shown
    // finalizes the session but never runs ClosePlayer - the card's own
    // close law owns the egress) is component scope (OnPlayerStateChange
    // stopped arm / OnUpNextCancel); twelfth PlayerScene door entry,
    // per-test runs.
    "PlayerSceneUpNextStopCustody",
    // S-roku-049: the keyless crown picker (finding roku-056 — the host-
    // transfer relay reachable without the list/info crown keys: the panel
    // trigger + the Next/Confirm/Cancel swap driving the same cursor and the
    // same SendSyncHostTransfer egress) is component scope (OnSyncCrownPressed/
    // OnSyncCrownNextPressed/OnSyncCrownConfirmPressed/OnSyncCrownCancelPressed/
    // UpdateSyncCrownChrome/SyncCrownModeOpen); thirteenth PlayerScene door
    // entry, per-test runs.
    "PlayerSceneCrownPicker",
    // S-roku-058: the Settings playback toggle (finding roku-067 — the row
    // was "info" over a theater that rendered client defaults the wire never
    // carries) is component scope (TogglePlaybackPrefs/NextPlaybackBitrate/
    // SettingsCopyText/OnApiResponse arms); first SettingsScene door entry,
    // per-test runs.
    "SettingsScenePlayback",
    // S-roku-001: the PlayHls pair-accepts law (finding roku-001, RT-092 —
    // the boxed roString master url the device's transcode lane actually
    // hands over must play, not re-open the no-stream dialog its own Retry
    // feeds the same url into) is component scope (PlayHlsUrlRefused/
    // PlayHls/CaptureVariants/PlayPreferredOrMaster/OnTranscodeNoStreamRetry);
    // fourteenth PlayerScene door entry, per-test runs.
    "PlayerSceneBoxedMasterUrl",
    // S-roku-003: the mini-master law (finding roku-003 — a pinned rung must
    // load its playlist_url index, the only document announcing the audio
    // renditions of an -an-encoded rung; the bare url plays silent) is
    // component scope (CaptureVariants/FindVariantUrl/PlayPreferredOrMaster
    // over the ApiClient parse boundary); fifteenth PlayerScene door entry,
    // per-test runs.
    "PlayerSceneRungMiniMaster",
    // S-roku-022: the read-drain custody law (finding roku-025 — one
    // roSocketEvent can cover a burst larger than one 4096-byte Receive, and
    // the single-read body stalled a frame split across the chunk boundary
    // forever) is component scope (HandleSocketEvent/FlushBatchedEvents);
    // fifth SyncPlayTask door entry, per-test runs.
    "SyncPlayTaskDrainCustody",
    // S-roku-022 twin door: the hub-command socket adopts the same drain;
    // the recv pass + MN-14 queue custody are component scope
    // (HandleSocketEvent/HandleFrame/FlushPendingEvents); first HubCommandTask
    // door entry, per-test runs.
    "HubCommandTaskDrainCustody",
    // S-roku-028: the play-from-beginning menu laws (start-over answer
    // ownership over the completeSession reached_end:false clear, and the
    // menu-open gate table — playable + real bookmark + idle door) are
    // component-scope pure fns in components/DetailScene.brs; fourth
    // DetailScene door entry (the DetailScenePlaylistManage precedent),
    // per-test runs.
    "DetailSceneStartOver",
    // S-roku-029: the series page's next-episode CTA laws (the RT-090
    // {items:[...]} wrapper walk matched by series_id, the RT-093 content-id
    // belt on the row's launch target, the arm's ownership re-judge, and the
    // empty-when-complete no-stop degrade) are component-scope pure fns + one
    // response arm in components/DetailScene.brs; fifth DetailScene door
    // entry (the DetailSceneStartOver precedent), per-test runs.
    "DetailSceneNextEpisode",
    // S-roku-032: the access-schedule PIN unlock and the stream-limit
    // retry-with-backoff (finding roku-036 — both P5-S5 error arms were
    // terminal dead ends: StopPlayback + one sentence + an OK that only
    // quit) are component scope (OpenAccessUnlock/OnUnlockApiResponse/
    // OnUnlockVerifyPressed/OnUnlockPinVerdict/CloseAccessUnlock/
    // ArmStreamLimitRetry/OnStreamLimitRetryFire/StopStreamLimitRetry/
    // StreamLimitRetryDelay/StreamLimitRetryBudget); sixteenth PlayerScene
    // door entry, per-test runs.
    "PlayerSceneAccessUnlock",
    // S-roku-006: the epoch-safe ms normalization SSOT (findings roku-006
    // High, roku-023, roku-024, roku-038) — one table (NormalizeMsReported in
    // source/lib/SyncPlayProtocol.brs) with an Int64 float arm + degraded
    // flag, reached from BOTH scopes: the protocol's ProtoNum/
    // ProtoServerTimeMs and the task's ReadLongReported/ReadStampReported.
    // Legs pin the vectors (1.7e12 float kept, zero refused, seconds scaled
    // exactly), the pong sampler's sub-epoch refusal, the play/pause/seek
    // stamp normalization, and the single-path agreement between the scopes.
    // Component scope (BuildSceneEvent/ReadMsReported); sixth SyncPlayTask
    // door entry, per-test runs.
    "SyncPlayMsSsotLaws",
    // S-roku-015: the admin-summary wire-enum laws (finding phlix-roku-016 —
    // the three admin detail summaries concatenated raw English labels and
    // the server's wire vocabulary onto the TV in every locale) are pure
    // functions in source/lib/AdminSummaryLaws.brs — an indexed module, no
    // component door (the MarkerLaws/DeviceSessionsLaws precedent).
    "AdminSummaryLaws",
    // S-roku-063: the WS endpoint seam (finding phlix-roku-072 — the :8097
    // /syncplay dial target was a literal law with no operator seam) — two
    // OPTIONAL Storage keys (server_ws_url / ws_path) resolve at Task entry:
    // ws://-only authority through the canonical HostOfUrl choke, path-safe
    // ws_path grammar, malformed pins fail soft to the shipped literal with
    // a loud notice, and the accepted parts still ride the ONE
    // BuildHandshakeRequest CR/LF choke. Component scope (SyncPlayDialParts/
    // SyncPlayParseWsAuthority/SyncPlayWsPathValid); seventh SyncPlayTask
    // door entry, per-test runs.
    "SyncPlayWsSeamLaws",
    // S-roku-005: the RT-092 boxed belt across the caption/normalize helpers
    // (finding roku-005 High) — ListTask's three row captions, EpisodeListTask's
    // season arm (extracted as SeasonRowCaption) and RecommendationsScene's
    // response normalize (extracted as NormalizeRecommendationRows) gate every
    // decoded-wire read with TextOrEmpty / IsBoxedNumber before it meets a
    // typed crossing, a String compare or the Int() lift. Component scope,
    // one door per component (brs refuses duplicate global fns across
    // components — ListTask and EpisodeListTask both own an Init).
    "ListTaskCaptionBelt", "EpisodeListTaskSeasonBelt", "RecommendationsRowsBelt",
    // S-roku-020: the audiobook player mirrors the PlayerScene fix-laws
    // (finding roku-021 — play-then-seek-on-playing per S-roku-27, seeks
    // clamped against the known duration per S-roku-019, the periodic
    // throttled progress POST instead of ClosePlayer-only, and the remote
    // transport keys routed through the shared RemoteKeys.brs alias map)
    // are component scope (StartPlaybackWithUrl/OnPlayerStateChange/
    // SeekRelative/SeekToChapterStart/OnPositionUpdate/OnKeyEvent); first
    // AudiobookPlayerScene door entry, per-test runs. The door carries the
    // component plus the pure alias map its OnKeyEvent consumes (brs's
    // symbol index covers source/ only — the RemoteKeys suite precedent).
    "AudiobookPlayerLaws",
    // S-roku-030: the client-side music queue laws (finding roku-034 — the
    // album never played through, a track tap could never join a live run,
    // and nothing could be shuffled) are pure functions in
    // source/lib/MusicQueue.brs — an indexed module, no component door
    // (the MarkerLaws/AdminSummaryLaws precedent). The shuffle law is
    // convicted through the injected picker; GenRandomInt rides only the
    // device default arm, which no headless leg touches.
    "MusicQueueLaws",
    // S-roku-052: the proactive signed-URL re-mint laws (finding roku-059 —
    // re-sign existed only reactively, so a multi-hour item whose minted
    // ?exp= bound passed mid-play stalled until the error leg recovered)
    // are component scope (MaybeRefreshSignedStream/OnResignResponse/
    // SignedStreamResignBudget) plus the three pure leaves in
    // source/lib/Utilities.brs (SignedUrlExpiry/SignedUrlRefreshDue/
    // SignedStreamRefreshMargin, resolved through the source/ index);
    // seventeenth PlayerScene door entry, per-test runs.
    "PlayerSceneSignedResign",
    // S-roku-046: the LIVE PLAYER affordances (finding roku-053 — the scene
    // armed Back only, so the surface was a video wall with an exit) are
    // pure laws in source/lib/LiveTvLaws.brs: LivePlayerKeyArm (which key
    // drives which arm, with the transport/OK arms convicted UNARMED — the
    // S-roku-55 refusal law), LivePlayerChannelStep (the wrapping zap
    // arithmetic) and LiveTvProgramDetailText (the INFO line, composed from
    // the guide row's own fields). An indexed module, no component door (the
    // MusicQueueLaws/LiveTvLaws precedent) — the scenes stay thin
    // dispatchers over these verdicts, and the seat's NOTE gate keeps the
    // on-device feel of the result device-confirmed.
    "LivePlayerKeys",
    // S-roku-046 (second entry, same finding): the player's OWN dispatcher —
    // the file the finding cited for "OnKeyEvent handles Back only" — is
    // component scope (components/LivePlayerScene.brs), so it rides the door
    // plus components/RemoteKeys.brs for the alias map its handler consults
    // at the boundary (the AudiobookPlayerLaws precedent: two entries, no
    // name clash between those two files, measured). Convicts the raise-a-
    // signal behaviour, the release guard, the unarmed transport keys and the
    // ShowProgramInfo answer sink — legs the pure-map suite above cannot run.
    "LivePlayerSceneKeys",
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
// [S-roku-17b] That deeper wall is now cured the same way: ChannelInfo()
// carries its cache on GetGlobalAA() (roAppInfo itself is fully mocked by brs —
// probe measured GetVersion=".."/GetID="dev"), so the ApiClient suite is LIFTED
// and the twenty-two construction-chain stragglers executed: all six
// AuthManager legs, all four AppContext client legs, ten of the twelve
// SyncPlayManager legs and six of nine ApiClient legs run green (battery
// measured: executed 460 -> 486, excluded 67 -> 50, failed 0). Five legs
// re-enter EXCLUDED_TESTS with freshly MEASURED reasons: one brs mock gap
// (device-id firmware source), one brs transport gap (roUrlTransfer carries no
// SetPort headless), and three test artifacts that fail identically on
// firmware (deviceProfile/buildWsParts symbols never existed anywhere in
// source/ or components/; the wipe-verdicts leg asserts invalid where the
// product contractually answers ""). Each stays pinned by EXCLUSION_CHECKS;
// the two AppContext clean-registry artifacts stay out too.
const EXCLUDED = {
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
        // [S-roku-037 / roku-042] DISCOVERED BY INVERTING THE TRAILER DOOR TO
        // OPT-OUT: this leg executed 'green' (HDR-OK) all along but never
        // reached its trailer — the opt-in door simply never looked at the
        // Utilities suite. Exclusion converts it into an honest headless-
        // absence, the S-roku-16 timesync-family precedent.
        TestParseTime: "brs gap [S-roku-037 measured]: the leg drives ParseTime's 3-part arm, which returns the Integer product Val(h)*3600+Val(m)*60+Val(s) through the 'as Float' declaration (Utilities.brs:46) — brs aborts the typed return 'Attempting to return value of type Integer, but function ParseTime declares return value of type Float' (measured: HDR-OK with NO trailer, so every conviction after the abort was vacuous); the device coerces Integer->Float; device runs execute it — @it in tests/rooibos/unit-batch.spec.bs; return-declaration shape pinned by EXCLUSION_CHECKS",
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
        // [S-roku-005 r1] The two catalog-copy arms of the newly added
        // hostile-shape legs. Each routes through Translate, so brs 0.45
        // aborts reading LoadLocaleStrings._loaded; measured at
        // Utilities.brs:2050 on this commit (identical family to the five
        // entries above, whose carrier shape is pinned by
        // Utilities::LoadLocaleStringsFunctionObjectState — that pin reddens
        // the run the moment the GetGlobalAA carrier cure lands, forcing
        // both legs' re-admission). Each helper's belt DECISION still
        // convicts headless: the boxed-date refusal rides the TextOrEmpty
        // truth table plus TestPhotoAlbumCaptionDateArmsSurviveBelt, and the
        // quoted-iso refusal (the conviction arm) runs inside
        // TestFormatExifSummaryLiftsMalformedShapes.
        TestPhotoAlbumCaptionBoxedDateDropsToUndated: "brs gap [S-roku-005 r1 measured]: the malformed-box arm answers the catalog \"Undated\" through Translate -> LoadLocaleStrings._loaded, which brs 0.45 cannot read (measured 'Attempting to retrieve property from non-iterable value' at Utilities.brs:2050); device runs execute it — @it in tests/rooibos/unit-batch2.spec.bs; carrier shape pinned by EXCLUSION_CHECKS (Utilities::LoadLocaleStringsFunctionObjectState)",
        TestFormatExifSummaryBoxedIsoArm: "brs gap [S-roku-005 r1 measured]: the admitted-iso arm composes the localized \"ISO \" prefix through Translate -> LoadLocaleStrings._loaded (measured 'Attempting to retrieve property from non-iterable value' at Utilities.brs:2050); device runs execute it — @it in tests/rooibos/unit-batch2.spec.bs; carrier shape pinned by EXCLUSION_CHECKS (Utilities::LoadLocaleStringsFunctionObjectState); the quoted-iso REFUSAL the belt convicts runs headless in TestFormatExifSummaryLiftsMalformedShapes",
        // [S-roku-007 / finding roku-043] The guard's only headless exclusion
        // RELOCATED here from ContentIdGuard.test.brs: the roster conviction
        // below demands every entry name an @it sub in the device plan, and
        // ContentIdGuard.test.brs cannot ride that plan — its RT-093 legs
        // drive component-scope OpCarriesContentId/ContentIdRequestRefused
        // (components/ApiTask.brs) through the harness door, and a source-
        // scope remap of that file fails the device build (BS1140, measured
        // at this step). This leg's subject — IsSafeContentId — is global
        // (source/lib/Utilities.brs), so it rides the plan from this file.
        TestIsSafeContentIdRejectsNulByte: "brs gap: Chr(0) collapses to the empty string in brs (measured Len(Chr(0))=0), so the NUL the device embeds cannot be built here; device runs execute it — relocated head from ContentIdGuard.test.brs at S-roku-007 so the leg rides the Rooibos plan — @it in tests/rooibos/unit-batch2.spec.bs; guard shape pinned by EXCLUSION_CHECKS (ContentIdGuard::IsSafeContentIdCharWalk)",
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
    // [S-roku-007 / finding roku-043] The ContentIdGuard per-leg block is
    // GONE: its sole member, TestIsSafeContentIdRejectsNulByte, moved to
    // tests/unit/Utilities2.test.brs (block above) so it rides the Rooibos
    // device plan — the guard itself is global (source/lib/Utilities.brs)
    // while the ContentIdGuard file is door-only (its ApiTask legs cannot
    // compile at source scope: BS1140, measured). The suite's remaining 21
    // legs execute headless here unchanged.
    RedirectCustody: {
        TestResolveRedirectTargetShapes: "brs gap: Chr(0) collapses to \"\" in brs (measured Len(Chr(0))=0) — ResolveRedirectTarget's injection guard Instr(1,loc,Chr(0)) then fires on EVERY input here; the device sees a real NUL and the guard is inert on clean URLs (law unchanged); device runs execute it — now PINNED: S-roku-03 batch 3 puts the whole RedirectCustody file in the Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
    },
    Discovery: {
        TestClassifyUrlFailureUnreachableIsTheHonestDefault: "brs gap: brs refuses invalid for a typed formal (ClassifyUrlFailure) — device coerces; measured signature rejection; device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Discovery file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestExtractServerOriginRejectsForeignSchemes: "brs gap: same invalid-to-typed-formal strictness (ExtractServerOrigin); device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Discovery file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
        TestParseSsdpResponseRejectsGarbage: "brs gap: same invalid-to-typed-formal strictness (ParseSsdpResponse); device runs execute it — now PINNED: S-roku-03 batch 2 puts the whole Discovery file in the Rooibos device plan (tests/rooibos/unit-batch2.spec.bs + bsconfig.rooibos.json remap)",
    },
    // [S-roku-17] AppContext suite re-admitted headless after the Storage
    // singleton cure. [S-roku-17b] The four ChannelInfo-wall client legs are
    // re-admitted too (the wall is cured; they execute green as measured in
    // this step's battery run). Two stragglers stay out with per-leg MEASURED
    // reasons: they are test artifacts — they assert a non-empty server URL
    // out of a clean registry, where the product's unset arm legitimately
    // answers "" (a factory-fresh device fails the same way, so nothing real
    // hides here).
    AppContext: {
        TestGetServerUrl: "test artifact (no brs gap) [S-roku-17 measured]: leg asserts url.Len() > 0 but headless starts with a clean registry and GetServerUrl's unset arm returns \"\" (AppContext.brs:31) — the leg depends on previously-chosen-server device state; the same arm is pinned by EXCLUSION_CHECKS; device runs with stored state execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
        TestGetMediaBaseUrl: "test artifact (no brs gap) [S-roku-17 measured]: same clean-registry dependency as TestGetServerUrl — derives from server_url, so a fresh process answers \"\" and the Len() > 0 conviction fails (measured HDR-FAIL assertTrue); source unset arm pinned by EXCLUSION_CHECKS; device runs with stored state execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap)",
    },
    ApiClient: {
        // [S-roku-17b] The suite is admitted (ChannelInfo wall cured; 6/9 legs
        // execute green) and these three re-join the per-leg list with freshly
        // MEASURED reasons — none is the construction crash the suite-level
        // note used to cite.
        TestApiClientDeviceId: "brs gap [S-roku-17b measured]: the leg asserts firmware identity (deviceId Len() > 0 and 'roku-' prefix) but the product sources the id straight from roDeviceInfo.GetChannelClientId() (ApiClient.brs constructor, measured HDR-FAIL assertTrue x2) and brs's roDeviceInfo mock answers \"\" on a clean registry; device runs with a real firmware id execute it — stays PINNED: Rooibos device plan (tests/rooibos/unit-batch3.spec.bs + bsconfig.rooibos.json remap); firmware-sourced arm pinned by EXCLUSION_CHECKS",
        TestApiClientDeviceProfile: "test artifact (no brs gap) [S-roku-17b measured]: asserts client.deviceProfile.MaxStreamingBitrate/.Name but deviceProfile is never built anywhere (source/ + components/ grep = 0 hits at this commit; the reads return invalid and the 'Attempting to add non-homogeneous values' prelude abort is brs rendering that invalid read — measured HDR-BAD); the leg fails identically on firmware; delete-or-re-aim is follow-up work outside this step; absent-shape pinned by EXCLUSION_CHECKS; device plan unaffected (no profile exists to execute)",
        TestRestoreSessionWipesOnVerdictsOnly: "test artifact (no brs gap) [S-roku-17b measured]: wipe arm expects token/sessionId to read invalid after restore wipes them, but the product wipes by DELETION (setToken/setSession empty arms call GetStorage().delete, ApiClient.brs:143-165) and Storage.get contractually answers \"\" for absent keys (Storage.brs:154-165 docblock; registry fallback maps invalid->\"\"); the assertEqual(actual=[], expected=[invalid]) conviction x3 fails identically on firmware; the sibling keeps-on-server-error leg executes green; delete-or-re-aim is follow-up work outside this step; delete-on-wipe shape pinned by EXCLUSION_CHECKS",
    },
    // [S-roku-023] Three of the five chapter-belt legs execute headless green
    // (the predicate shapes and both first-row HIT paths, which return before
    // the getter's label is reached). These two SKIP arms cannot: the cure
    // routes a gated row through nextGetChapter: and brs 0.45 does not
    // implement LABEL statements at all (measured at this commit: executing a
    // bare label line throws "Not implemented" — scratch repro of a for-loop
    // whose body reaches one). goto/labels are core BrightScript, so the
    // device runs both legs whole; the boxed-skip BEHAVIOUR carries static
    // custody in CHECK100's P23-ch-getter-gate arm meanwhile.
    PlayerSceneChapterBelt: {
        TestChapterIndexSkipsBoxedStringRow: "brs gap [S-roku-023 measured]: the leg's row 0 is a quoted number, so the getter's ONLY route past it is the nextGetChapter: label and brs 0.45 throws 'Not implemented' executing any label line (measured; the first-row HIT legs, which return before the label, run green); label-route shape pinned by EXCLUSION_CHECKS. [S-roku-007 / roku-043 truth-rotation] DOOR-ONLY — NO device @it twin exists and none is mintable: the subject GetChapterIndexAtPosition is component-scope (components/PlayerScene.brs) and remapping this flat file into bsconfig.rooibos.json fails the device build (BS1140 'Cannot find function', measured at this step), so the leg runs NOWHERE until a device-side door lands; the boxed-skip BEHAVIOUR keeps static custody in CHECK100's P23-ch-getter-gate arm; exempted from the roster conviction by DOOR_ONLY_EXCLUSIONS",
        TestChapterIndexSkipsInvalidAndMissingRows: "brs gap [S-roku-023 measured]: same nextGetChapter: label-route crash — the leg's conviction starts on malformed row 0, skippable only via the label; the absence arms themselves are unchanged by the cure; label-route shape pinned by EXCLUSION_CHECKS. [S-roku-007 / roku-043 truth-rotation] DOOR-ONLY — no device @it twin mintable (same component-scope wall as the leg above; exempted by DOOR_ONLY_EXCLUSIONS)",
    },
    // [S-roku-005] The season arm's admitted-number leg is the era's
    // largest documented brs family: SeasonRowCaption's boxed-number route
    // calls TranslateWithParams -> Translate, whose LoadLocaleStrings._loaded
    // function-object state brs 0.45 cannot read (measured at this commit:
    // 'Attempting to retrieve property from non-iterable value' at
    // Utilities.brs:2050 — the same wall the 20-leg Translate cluster rides;
    // Utilities::LoadLocaleStringsFunctionObjectState is the family pin and
    // reddens the moment the GetGlobalAA carrier cure lands, forcing this
    // leg's re-measure). The belt's decision ITSELF is headless-pinned by
    // TestSeasonBeltPredicateShapes (IsBoxedNumber admits the native
    // integer, refuses the quoted one) and the quoted-number conviction by
    // TestSeasonRowCaptionQuotedSeasonNumberSkipped; device runs execute
    // this leg whole.
    EpisodeListTaskSeasonBelt: {
        TestSeasonRowCaptionBoxedNumberNameFallsToNumber: "brs gap [S-roku-005 measured]: the admitted-number arm routes through TranslateWithParams -> Translate -> LoadLocaleStrings._loaded, which brs 0.45 cannot read (measured 'Attempting to retrieve property from non-iterable value' at Utilities.brs:2050; the documented Translate family wall); carrier shape pinned by EXCLUSION_CHECKS (Utilities::LoadLocaleStringsFunctionObjectState) and the belt's own gate by EpisodeListTaskSeasonBelt::SeasonCaptionBelt. [S-roku-007 / roku-043 truth-rotation] DOOR-ONLY — NO device @it twin mintable: SeasonRowCaption is component-scope (components/EpisodeListTask.brs) and the flat file cannot ride the Rooibos plan (BS1140 at source scope, measured); runs NOWHERE until a device-side door lands; exempted from the roster conviction by DOOR_ONLY_EXCLUSIONS",
    },
    // [S-roku-037 / roku-042] DISCOVERED BY INVERTING THE TRAILER DOOR TO
    // OPT-OUT. Five of the nine TrackSelection legs executed 'green' (HDR-OK)
    // while aborting mid-body before their trailers — every one routes a
    // String-valued id through TrackStringifyId, whose String arm returns the
    // boxed Object (Utilities.brs:2605); brs enforces the declared type, the
    // device coerces. The four legs that never hand TrackStringifyId a String
    // (the subtitle-unmatched and the three TestSubtitle* legs) execute
    // headless with trailers and stay admitted.
    TrackSelection: {
        TestNodeAudioTrackKeyMatch: "brs gap [S-roku-037 measured]: NodeAudioTrackKey -> TrackStringifyId returns the boxed roString through the 'as String' declaration (Utilities.brs:2605) — brs aborts 'Attempting to return value of type Object, but function TrackStringifyId declares return value of type String' then 'return void value from function NodeAudioTrackKey with non-void return type' (measured: HDR-OK with NO trailer — post-abort convictions vacuous); the device coerces; device runs execute it — @it in tests/rooibos/unit-batch4.spec.bs; boxed-String-return shape pinned by EXCLUSION_CHECKS",
        TestNodeAudioTrackKeyUnmatchedIsNotApplied: "brs gap [S-roku-037 measured]: same TrackStringifyId :2605 boxed-String abort through NodeAudioTrackKey (the String needle is stringified the same way the matched ids are; measured HDR-OK with NO trailer); device runs execute it — @it in tests/rooibos/unit-batch4.spec.bs; pinned by EXCLUSION_CHECKS",
        TestNodeSubtitleTrackNameMatch: "brs gap [S-roku-037 measured]: same TrackStringifyId :2605 boxed-String abort through NodeSubtitleTrackName (measured 'return void value from function NodeSubtitleTrackName' after the :2605 abort; HDR-OK with NO trailer); device runs execute it — @it in tests/rooibos/unit-batch4.spec.bs; pinned by EXCLUSION_CHECKS",
        TestSidecarSubtitleTrackListAdmissibleOnly: "brs gap [S-roku-037 measured]: same TrackStringifyId :2605 boxed-String abort through SidecarSubtitleTrackList (measured 'return void value from function SidecarSubtitleTrackList'; HDR-OK with NO trailer); device runs execute it — @it minted at S-roku-007 in tests/rooibos/unit-batch4.spec.bs (the leg's earlier DISCLOSED no-twin state is what finding roku-043 convicted); abort shape pinned by EXCLUSION_CHECKS so a product cure forces re-admission headless",
        TestNodeSidecarTrackNameMatchesAttachedNames: "brs gap [S-roku-037 measured]: same TrackStringifyId :2605 boxed-String abort through NodeSidecarTrackName (measured 'return void value from function NodeSidecarTrackName'; HDR-OK with NO trailer); device runs execute it — @it minted at S-roku-007 in tests/rooibos/unit-batch4.spec.bs; abort shape pinned by EXCLUSION_CHECKS",
    },
    // [S-roku-037 / roku-042] Same inversion: the boot-theme verdict leg
    // aborts inside DiagnosticText, which returns the boxed roString through
    // its 'as String' declaration (AppContext.brs:423).
    PhlixApp: {
        TestBootThemeAdoptVerdictTable: "brs gap [S-roku-037 measured]: BootThemeAdoptVerdict -> DiagnosticText returns the boxed roString through the 'as String' declaration (AppContext.brs:423) — brs aborts 'Attempting to return value of type Object, but function DiagnosticText declares return value of type String' then 'return void value from function BootThemeAdoptVerdict with non-void return type' (measured: HDR-OK with NO trailer — the verdict-table convictions after the first String-valued diagnostic were vacuous); the device coerces; boxed-String-return shape pinned by EXCLUSION_CHECKS. [S-roku-007 / roku-043 truth-rotation] DOOR-ONLY — NO device @it twin mintable: BootThemeAdoptVerdict is component-scope (components/PhlixApp.brs) and the flat file cannot ride the Rooibos plan (BS1140 at source scope, measured); runs NOWHERE until a device-side door lands; exempted from the roster conviction by DOOR_ONLY_EXCLUSIONS",
    },
};

// [S-roku-007 / finding roku-043] The device-twin conviction register. The
// exclusion law is a two-hander: every EXCLUDED_TESTS entry either names an
// @it case in the Rooibos device plan (the leg runs on device) or stands in
// this map with a MEASURED reason why no device twin is mintable — the
// component-scope wall: the leg's subject lives in components/*.brs and the
// flat file cannot be remapped into bsconfig.rooibos.json at source scope
// (BS1140 'Cannot find function', measured at this step for
// PlayerSceneChapterBelt, EpisodeListTaskSeasonBelt and PhlixApp alike).
// The conviction leg in main() below reddens the run on an entry that is in
// NEITHER; an entry that joins this map while a device twin exists, or a
// stale map key whose exclusion has been re-admitted, reddens too — the
// roster cannot rot silently in either direction. A cure that gives these
// legs a device-side door deletes their line here and forces the @it mint.
const DOOR_ONLY_EXCLUSIONS = {
    "PlayerSceneChapterBelt::TestChapterIndexSkipsBoxedStringRow": "subject GetChapterIndexAtPosition is component-scope (components/PlayerScene.brs); flat file cannot ride the Rooibos plan (BS1140 measured); static custody: CHECK100 P23-ch-getter-gate + EXCLUSION_CHECKS PlayerSceneChapterBelt::LabelRoute",
    "PlayerSceneChapterBelt::TestChapterIndexSkipsInvalidAndMissingRows": "same nextGetChapter: label-route wall and component scope as the boxed-string leg above; EXCLUSION_CHECKS PlayerSceneChapterBelt::LabelRoute",
    "EpisodeListTaskSeasonBelt::TestSeasonRowCaptionBoxedNumberNameFallsToNumber": "subject SeasonRowCaption is component-scope (components/EpisodeListTask.brs); BS1140 wall as above; EXCLUSION_CHECKS EpisodeListTaskSeasonBelt::SeasonCaptionBelt + Utilities::LoadLocaleStringsFunctionObjectState",
    "PhlixApp::TestBootThemeAdoptVerdictTable": "subject BootThemeAdoptVerdict is component-scope (components/PhlixApp.brs); BS1140 wall as above; EXCLUSION_CHECKS AppContext::DiagnosticTextBoxedStringReturn",
};

// Device-plan @it census: every case name the Rooibos plan actually lists
// (the same pair regex family scripts/rooibos-plan-preflight.mjs reads).
function devicePlanItNames() {
    const dir = path.join(REPO, "tests", "rooibos");
    const names = new Set();
    const stack = [dir];
    while (stack.length) {
        const d = stack.pop();
        if (!fs.existsSync(d)) continue;
        for (const ent of fs.readdirSync(d, { withFileTypes: true })) {
            const p = path.join(d, ent.name);
            if (ent.isDirectory()) { stack.push(p); continue; }
            if (!p.endsWith(".spec.bs")) continue;
            for (const m of fs.readFileSync(p, "utf8").matchAll(/@it\("([^"]+)"\)/g)) names.add(m[1]);
        }
    }
    return names;
}

// Per-suite program files OUTSIDE the source/ symbol index (added w12L3-R3
// for the RT-036 render conviction): suites whose subject lives in component
// scope list it here and the harness loads the shipped file verbatim between
// the dependency closure and the suite. brs parses every component file
// cleanly (measured); unresolved runtime refs would crash the test loudly,
// never silently green. Suites WITHOUT an entry keep a byte-identical load
// set — the existing battery cannot shift shape through this door.
const EXTRA_SOURCES = {
    // S-roku-43c: the chain door-drives DetailScene subs with hand-built m
    // state (the DetailSceneYear precedent).
    DetailSceneExtrasChain: ["components/DetailScene.brs"],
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
    // S-roku-013: the album windowing legs drive components/PhotoAlbumScene.brs
    // (AppendPhotoPage/OnPhotoFocused/LoadAlbum/NormalizePhotoRow), same door law.
    PhotoAlbumSceneRoutines: ["components/PhotoAlbumScene.brs"],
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
    // S-roku-36: the SPEC §3 inbound dispatch laws live as top-level functions
    // in the task component (BuildSceneEvent/HandleCommand); the door names
    // components/SyncPlayTask.brs and the symbol index auto-resolves the
    // source/lib/SyncPlayProtocol.brs closure for the delegated builders.
    SyncPlayTaskInboundLaws: ["components/SyncPlayTask.brs"],
    // S-roku-36b door: PlayerScene consumption legs. Sixth PlayerScene entry -
    // one component per suite (brs refuses duplicate global fns across components).
    PlayerSceneSyncPlayInbound: ["components/PlayerScene.brs"],
    // S-roku-36c door: outbound chat/typing arms + builders live as top-level
    // fns in the task component; the symbol index auto-resolves the
    // source/lib/SyncPlayProtocol.brs closure for the delegated builders.
    SyncPlayTaskOutboundLaws: ["components/SyncPlayTask.brs"],
    // S-roku-35 door: the transport-replay seam + coercion-provenance helper
    // are top-level fns in the task component; the symbol index auto-resolves
    // the source/lib/SyncPlayProtocol.brs closure (same door as 36/36c).
    SyncPlayTaskTransportReplay: ["components/SyncPlayTask.brs"],
    // S-roku-022 door: the drained recv pass + batched flush sink are
    // top-level fns in the task component; the symbol index auto-resolves
    // the source/lib/SyncPlayProtocol.brs closure (same door family).
    SyncPlayTaskDrainCustody: ["components/SyncPlayTask.brs"],
    // S-roku-006 door: the ms-SSOT task readers (ReadMsReported/
    // ReadStampReported/ReadLong/ReadLongReported) + the pong + play/pause/
    // seek BuildSceneEvent arms are top-level fns in the task component; the
    // symbol index auto-resolves the source/lib/SyncPlayProtocol.brs closure
    // (same door family). The module-level SSOT itself (NormalizeMsReported/
    // AsLong64) is reached through that closure as real product code.
    SyncPlayMsSsotLaws: ["components/SyncPlayTask.brs"],
    // S-roku-022 twin door: the hub-command drain + MN-14 queue custody are
    // top-level fns in the hub task component; same closure family.
    HubCommandTaskDrainCustody: ["components/HubCommandTask.brs"],
    // S-roku-36c door: composer legs (seventh PlayerScene entry - one component
    // per suite; brs refuses duplicate global fns across components).
    PlayerSceneSyncPlayOutbound: ["components/PlayerScene.brs"],
    // S-roku-40 door: the playlist scene pure laws (request builders +
    // write-action gate) live as top-level fns in the scene component.
    PlaylistSceneRoutines: ["components/PlaylistScene.brs"],
    // S-roku-40b door: the five manage-escape laws are component-scope top-level
    // fns in the scene (the part-1 PlaylistSceneRoutines door precedent).
    DetailScenePlaylistManage: ["components/DetailScene.brs"],
    // S-roku-018 door: the PlayHls refusal-leg guard-clear law is component
    // scope (PlayHls/OnPlayerStateChange); eighth PlayerScene entry, one
    // component per suite (brs refuses duplicate global fns across components).
    PlayerSceneQualitySwitchGuard: ["components/PlayerScene.brs"],
    // S-roku-019 door: the duration guard is component scope (SeekRelative/
    // SetProgressWarning/OnPositionUpdate); ninth PlayerScene entry, one
    // component per suite (brs refuses duplicate global fns across components).
    PlayerSceneDurationGuard: ["components/PlayerScene.brs"],
    // S-roku-023 door: the chapter getter's IsBoxedNumber belt is component
    // scope (GetChapterIndexAtPosition); tenth PlayerScene entry, one
    // component per suite (brs refuses duplicate global fns across components).
    PlayerSceneChapterBelt: ["components/PlayerScene.brs"],
    // S-roku-051 door: the bounded transcode-wait exit is component scope
    // (OnTranscodePollResponse/HandleTranscodePollDegraded/
    // TranscodePollFailureBudget/startTranscodePollTimer); eleventh
    // PlayerScene entry, one component per suite (brs refuses duplicate
    // global fns across components).
    PlayerSceneTranscodePollExit: ["components/PlayerScene.brs"],
    // S-roku-002 door: the stopped-arm Up Next custody guard is component
    // scope (OnPlayerStateChange/OnUpNextCancel); twelfth PlayerScene entry,
    // one component per suite (brs refuses duplicate global fns across
    // components).
    PlayerSceneUpNextStopCustody: ["components/PlayerScene.brs"],
    // S-roku-049 door: the keyless crown picker is component scope
    // (OnSyncCrown* + UpdateSyncCrownChrome + SyncCrownModeOpen); thirteenth
    // PlayerScene entry, one component per suite (brs refuses duplicate global
    // fns across components).
    PlayerSceneCrownPicker: ["components/PlayerScene.brs"],
    // S-roku-058 door: the playback-toggle legs are component scope
    // (TogglePlaybackPrefs/NextPlaybackBitrate/SettingsCopyText/
    // OnApiResponse arms); first SettingsScene entry, one component per
    // suite (brs refuses duplicate global fns across components).
    SettingsScenePlayback: ["components/SettingsScene.brs"],
    // S-roku-001 door: the boxed-roString admission law is component scope
    // (PlayHlsUrlRefused/PlayHls/CaptureVariants/PlayPreferredOrMaster/
    // OnTranscodeNoStreamRetry); fourteenth PlayerScene entry, one
    // component per suite (brs refuses duplicate global fns across
    // components).
    PlayerSceneBoxedMasterUrl: ["components/PlayerScene.brs"],
    // S-roku-003 door: the mini-master law is component scope at the
    // selection point (CaptureVariants/FindVariantUrl/
    // PlayPreferredOrMaster); the parse boundary it drives
    // (ApiClient.parseVariants + DeriveRungMiniMasterUrl) rides the
    // source/ index the walker already chases. Fifteenth PlayerScene
    // entry, one component per suite (brs refuses duplicate global fns
    // across components).
    PlayerSceneRungMiniMaster: ["components/PlayerScene.brs"],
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
    // S-roku-028 door: the start-over ownership + menu-gate laws are component
    // scope (DetailStartOverAnswerOwnsItem/DetailOptionsMenuAllowed); fourth
    // DetailScene entry, one component per suite (brs refuses duplicate global
    // fns across components).
    DetailSceneStartOver: ["components/DetailScene.brs"],
    // S-roku-029 door: the next-up row match + launch-id + arm laws are
    // component scope (DetailNextUpRowForSeries/NextEpisodeLaunchId/
    // ApplyNextUpRow); fifth DetailScene entry, one component per suite.
    DetailSceneNextEpisode: ["components/DetailScene.brs"],
    // S-roku-032 door: the schedule PIN ceremony (wire-resolved active
    // profile, shipped shape law before the verify, ProfileVerifyOutcome
    // after it, playback re-entered through RequestStartTranscode) and
    // the bounded 429 backoff are component scope (PlayerScene.brs);
    // sixteenth PlayerScene entry, one component per suite (brs refuses
    // duplicate global fns across components).
    PlayerSceneAccessUnlock: ["components/PlayerScene.brs"],
    // S-roku-063 door: the seam resolvers are top-level fns in the task
    // component; the symbol index auto-resolves the source/lib Storage/
    // Utilities/SyncPlayProtocol closure (same door family as 36/36c/22/006).
    SyncPlayWsSeamLaws: ["components/SyncPlayTask.brs"],
    // S-roku-005 doors: the caption/normalize belts are component scope
    // (ProgramRowCaption/RecordingRowCaption/ChannelRowCaption;
    // SeasonRowCaption; NormalizeRecommendationRows) — the belt arms the
    // LoadList/OnRecommendationsResponse loops run inline, extracted to
    // pure top-level fns so the headless door convicts them (the node
    // writes themselves stay device venue: brs has no roSGNode AddChild).
    // The symbol index auto-resolves the source/lib Utilities closure.
    ListTaskCaptionBelt: ["components/ListTask.brs"],
    EpisodeListTaskSeasonBelt: ["components/EpisodeListTask.brs"],
    RecommendationsRowsBelt: ["components/RecommendationsScene.brs"],
    // S-roku-020 door: the audiobook fix-laws are component scope
    // (StartPlaybackWithUrl/OnPlayerStateChange/SeekRelative/
    // SeekToChapterStart/OnPositionUpdate/OnKeyEvent). The second entry is
    // the PURE alias map OnKeyEvent consumes at the boundary: brs's symbol
    // index covers source/ only, so components/RemoteKeys.brs must ride the
    // door for NormalizeTransportKeyAlias to resolve (the RemoteKeys suite
    // precedent). No name clash between the two files (measured green).
    AudiobookPlayerLaws: ["components/AudiobookPlayerScene.brs", "components/RemoteKeys.brs"],
    // S-roku-052 door: the proactive re-mint cadence + response arms are
    // component scope (MaybeRefreshSignedStream/OnResignResponse/
    // SignedStreamResignBudget); the three pure leaves ride the source/
    // index (Utilities.brs). Seventeenth PlayerScene entry, one component
    // per suite (brs refuses duplicate global fns across components).
    PlayerSceneSignedResign: ["components/PlayerScene.brs"],
    // S-roku-046 door: the live player's OnKeyEvent dispatcher + its
    // ShowProgramInfo sink are component scope (components/LivePlayerScene.brs);
    // the second entry is the PURE alias map the handler normalizes through
    // before the arms (brs's symbol index covers source/ only — the
    // AudiobookPlayerLaws/RemoteKeys precedent). First LivePlayerScene entry.
    LivePlayerSceneKeys: ["components/LivePlayerScene.brs", "components/RemoteKeys.brs"],
};
// [S-roku-37 r4 fix] Completion sentinel: a sub that aborts mid-body (brs
// silent typed-boundary abort, r5 MAJOR-1) never prints its 'Name passed'
// trailer, so HDR-OK alone can mask a vacuous PASS.
// [S-roku-037 / finding roku-042] The requirement is INVERTED to opt-OUT. It
// used to be an opt-IN list (TRAILER_REQUIRED_SUITES): a suite that omitted
// its trailers stayed green by absence and every new suite defaulted to
// unenforced — the finding's inverted-door defect. Now EVERY executed leg of
// EVERY allowed suite must reach its trailer unless the suite stands in
// TRAILER_EXEMPT_SUITES below with a MEASURED reason (the EXCLUDED_TESTS
// idiom), and the boot census convicts a tests/unit/*.test.brs file that is
// neither ALLOWED nor EXCLUDED, so a new suite cannot dodge the law by not
// being listed. The exemption map itself is guarded at boot: a key outside
// ALLOWED is a stale exemption and a non-string value an undocumented one —
// both abort the run, so the opt-out cannot rot into the old opt-in's hole.
// Measured at this commit: every executed leg of all 56 allowed suites
// prints its completion trailer, so the map ships EMPTY — full estate
// coverage, zero exemptions. The inversion DID convict seven legs that ran
// 'green' under the opt-in door without ever reaching their trailers (the
// boxed-typed-return abort class: Utilities::TestParseTime, five
// TrackSelection legs through TrackStringifyId, PhlixApp::
// TestBootThemeAdoptVerdictTable through DiagnosticText) — measured red at
// this commit, converted to honest EXCLUDED_TESTS absences with executable
// EXCLUSION_CHECKS pins, the S-roku-16 precedent, rather than exempted: a
// suite-level opt-out would have disarmed the law for the 51 healthy legs of
// those three suites too. The former 25-suite opt-in roster and its
// per-suite arming notes live in git history.
const TRAILER_EXEMPT_SUITES = {
    // Shape: SuiteName: "measured reason the legs cannot reach trailers"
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
    // [S-roku-17b] The ChannelInfo wall is CURED at the source — the cache
    // now rides GetGlobalAA().phlixChannelInfoCache (R1.6 carrier idiom), so
    // every construction-chain suite (ApiClient, AuthManager, SyncPlayManager,
    // AppContext client legs) executes headless. This pin is INVERTED against
    // its S-roku-17 predecessor: while the legs stand re-admitted, the carrier
    // shape must stand — restoring a ChannelInfo._cache function-object probe
    // would re-crash the whole chain and aborts the run instead.
    "ApiClient::ChannelInfoGlobalAACarrier": (load) => {
        const body = functionBody(load("ChannelInfo"), "ChannelInfo");
        if (!body) throw new Error("exclusion check: ChannelInfo definition not found");
        if (/ChannelInfo\._cache\s*<>\s*invalid/.test(body)) {
            throw new Error("cure regressed: ChannelInfo caches on the function object again — the re-admitted construction-chain legs would crash headless");
        }
        if (!/GetGlobalAA\(\)/.test(body) || !/phlixChannelInfoCache/.test(body)) {
            throw new Error("cure regressed: ChannelInfo no longer carries its cache on GetGlobalAA().phlixChannelInfoCache — re-measure the construction-chain legs before keeping them admitted");
        }
    },
    // [S-roku-17b] The five freshly-measured exclusions above carry their own
    // product-shape pins: while each leg sits out, the shape that convicts it
    // must still hold; a cure that changes the shape aborts the run and forces
    // re-admission — the same law every S-roku-16/17 pin enforces.
    "ApiClient::DeviceIdFromFirmware": (load) => {
        const src = load("ApiClient");
        if (!/GetChannelClientId/.test(src)) {
            throw new Error("exclusion stale: ApiClient no longer sources its device id from GetChannelClientId — re-admit the device-id leg");
        }
    },
    "ApiClient::DeviceProfileNotBuilt": (load) => {
        const src = load("ApiClient");
        if (/deviceProfile/.test(src)) {
            throw new Error("exclusion stale: ApiClient now builds a deviceProfile — re-aim/re-admit the device-profile leg");
        }
    },
    "ApiClient::WipeDeletesNotStoresInvalid": (load) => {
        const body = functionBody(load("setToken"), "setToken");
        if (!body || !/GetStorage\(\)\.delete/.test(body)) {
            throw new Error("exclusion stale: setToken no longer wipes by deletion — the wipe-verdicts leg's invalid expectation may now hold; re-admit");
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
    // [S-roku-18 / phlix-roku-048] Full-census gate expansion. Before this
    // commit the gate covered only the SyncPlayProtocol framing/timesync
    // family (16 legs), the three ApiClient legs, the two SyncPlayManager
    // legs and AppContext's TestGetServerUrl — 22 of the 50 measured
    // EXCLUDED legs had executable pins; the remaining 28 carried a reason
    // comment but NO executable pin, so a product
    // cure could silently strand them excluded (the finding's "exclusion
    // growth stays green" half, gate-side). Every EXCLUDED_TESTS leg now
    // lives under at least one check below; each check cites the product
    // shape its legs' exclusion reasons measured. Direction law unchanged:
    // a stale pin ABORTS the run to force re-admission — it never itself
    // adds or removes an exclusion.
    //
    // The Translate -> LoadLocaleStrings function-object-state family —
    // the single largest exclusion cluster (measured: 20 legs across
    // TranslateWithParams x3, Utilities x2, WireGuard x2, Utilities2 x5,
    // CaptionsMode x4, SleepTimer x1, SyncPlayErrors x3). While ANY of
    // them stands excluded, the loader must still carry its state on the
    // function object; the GetGlobalAA carrier cure that freed Storage
    // (S-roku-17) and ChannelInfo (S-roku-17b) would re-admit every leg
    // here headless — this pin fires the moment that cure lands.
    "Utilities::LoadLocaleStringsFunctionObjectState": (load) => {
        const body = functionBody(load("LoadLocaleStrings"), "LoadLocaleStrings");
        if (!body) throw new Error("exclusion check: LoadLocaleStrings definition not found");
        if (!/LoadLocaleStrings\._loaded/.test(body)) {
            throw new Error("exclusion stale: LoadLocaleStrings no longer carries _loaded on the function object — re-run the 20 Translate-family legs and re-admit the green ones");
        }
    },
    // The invalid-to-typed-String-formal family (brs refuses invalid for
    // an 'as String' formal; the device coerces it to ""). NormalizeServerUrl
    // and UrlEncode (Utilities2), ClassifyUrlFailure, ExtractServerOrigin
    // and ParseSsdpResponse (Discovery). A widened 'as Dynamic' formal with
    // an in-body guard makes the leg runnable headless again — the pin
    // aborts the run to force that re-measure. (SyncPlayProtocol's two
    // members of this family, HandshakeAccepted and Decode, were already
    // pinned above since S-roku-16.)
    "Utilities2::NormalizeServerUrlTypedFormal": (load) => {
        if (!/function\s+NormalizeServerUrl\s*\([^)]*as\s+String/i.test(load("NormalizeServerUrl"))) {
            throw new Error("exclusion stale: NormalizeServerUrl no longer declares a typed 'as String' formal — re-run the invalid-input leg and re-admit");
        }
    },
    "Utilities2::UrlEncodeTypedFormal": (load) => {
        if (!/function\s+UrlEncode\s*\([^)]*as\s+String/i.test(load("UrlEncode"))) {
            throw new Error("exclusion stale: UrlEncode no longer declares a typed 'as String' formal — re-run the invalid-input leg and re-admit");
        }
    },
    "Discovery::ClassifyUrlFailureTypedFormal": (load) => {
        if (!/function\s+ClassifyUrlFailure\s*\([^)]*as\s+String/i.test(load("ClassifyUrlFailure"))) {
            throw new Error("exclusion stale: ClassifyUrlFailure no longer declares a typed 'as String' formal — re-run the invalid-input leg and re-admit");
        }
    },
    "Discovery::ExtractServerOriginTypedFormal": (load) => {
        if (!/function\s+ExtractServerOrigin\s*\([^)]*as\s+String/i.test(load("ExtractServerOrigin"))) {
            throw new Error("exclusion stale: ExtractServerOrigin no longer declares a typed 'as String' formal — re-run the foreign-scheme leg and re-admit");
        }
    },
    "Discovery::ParseSsdpResponseTypedFormal": (load) => {
        if (!/function\s+ParseSsdpResponse\s*\([^)]*as\s+String/i.test(load("ParseSsdpResponse"))) {
            throw new Error("exclusion stale: ParseSsdpResponse no longer declares a typed 'as String' formal — re-run the garbage-input leg and re-admit");
        }
    },
    // Chr(0)-collapse family (brs: Len(Chr(0))=0 measured). The legs cite
    // product guards that key on a real NUL; the pins keep those guards
    // honest so a shape change forces re-measurement of the legs.
    "RedirectCustody::ResolveRedirectTargetNulGuard": (load) => {
        const body = functionBody(load("ResolveRedirectTarget"), "ResolveRedirectTarget");
        if (!body) throw new Error("exclusion check: ResolveRedirectTarget definition not found");
        if (!/Chr\(0\)/.test(body)) {
            throw new Error("exclusion stale: ResolveRedirectTarget no longer carries the Chr(0) injection guard the leg's crash reason cites — re-run the shapes leg");
        }
    },
    "ContentIdGuard::IsSafeContentIdCharWalk": (load) => {
        const body = functionBody(load("IsSafeContentId"), "IsSafeContentId");
        if (!body) throw new Error("exclusion check: IsSafeContentId definition not found");
        if (!/Asc\(Mid\(/.test(body) || !/return false/.test(body)) {
            throw new Error("exclusion stale: IsSafeContentId no longer rejects through the per-character Asc/Mid whitelist walk its NUL leg cites — re-measure the leg");
        }
    },
    // The second AppContext clean-registry artifact: the leg's empty answer
    // is inherited, so the delegation to GetServerUrl is the shape to pin.
    "AppContext::MediaBaseUrlDelegatesToServerUrl": (load) => {
        const body = functionBody(load("GetMediaBaseUrl"), "GetMediaBaseUrl");
        if (!body) throw new Error("exclusion check: GetMediaBaseUrl definition not found");
        if (!/GetServerUrl\s*\(\s*\)/.test(body)) {
            throw new Error("exclusion stale: GetMediaBaseUrl no longer delegates to GetServerUrl — re-run the clean-registry leg and re-admit");
        }
    },
    // [S-roku-037 / roku-042] The three boxed-typed-return families the
    // opt-out trailer door convicted (7 legs, reasons in EXCLUDED_TESTS
    // above): while those legs stand excluded, the product must still carry
    // the declared return brs cannot cross; a cure that widens or coerces the
    // return re-admits the legs — the pin aborts the run to force the
    // re-measure (the S-roku-16 Float-vs-Double family precedent).
    "Utilities::ParseTimeFloatReturn": (load) => {
        const src = load("ParseTime");
        if (!/function\s+ParseTime\s*\([^)]*\)\s*as\s+Float/i.test(src)) {
            throw new Error("exclusion stale: ParseTime no longer declares an 'as Float' return — re-run TestParseTime (the Integer-through-Float abort may be cured) and re-admit");
        }
    },
    "Utilities::TrackStringifyIdBoxedStringReturn": (load) => {
        const src = load("TrackStringifyId");
        if (!/TrackStringifyId\s*\([^)]*\)\s*as\s+String/i.test(src)) {
            throw new Error("exclusion stale: TrackStringifyId no longer declares an 'as String' return — re-run the five TrackSelection legs and re-admit");
        }
        if (!/return\s+v\s*$/im.test(src)) {
            throw new Error("exclusion stale: TrackStringifyId no longer returns the boxed v through its String arm — re-run the five TrackSelection legs and re-admit");
        }
    },
    "AppContext::DiagnosticTextBoxedStringReturn": (load) => {
        const src = load("DiagnosticText");
        if (!/DiagnosticText\s*\([^)]*\)\s*as\s+String/i.test(src)) {
            throw new Error("exclusion stale: DiagnosticText no longer declares an 'as String' return — re-run TestBootThemeAdoptVerdictTable and re-admit");
        }
        if (!/return\s+value\s*$/im.test(src)) {
            throw new Error("exclusion stale: DiagnosticText no longer returns the boxed value through its String arm — re-run TestBootThemeAdoptVerdictTable and re-admit");
        }
    },
    // [S-roku-023] The chapter-belt label-route exclusions: the legs sit out
    // ONLY while the getter's skip arm routes through a label brs cannot
    // execute, and only while the gate the legs convict is still shipped.
    // If the label route goes (or the belt itself goes), the run aborts and
    // the legs must be re-measured — never left quietly excluded.
    "PlayerSceneChapterBelt::LabelRoute": (load) => {
        const src = fs.readFileSync(path.join(REPO, "components/PlayerScene.brs"), "utf8");
        const body = functionBody(src, "GetChapterIndexAtPosition");
        if (!body) throw new Error("exclusion check: GetChapterIndexAtPosition definition not found");
        if (!/nextGetChapter:/.test(body)) {
            throw new Error("exclusion stale: GetChapterIndexAtPosition no longer routes its skip through the nextGetChapter label — re-run the two skip legs and re-admit");
        }
        if (!/IsBoxedNumber\(ch\.start_seconds\)/.test(body)) {
            throw new Error("exclusion mislabeled: the getter no longer carries the IsBoxedNumber gate the legs cite — re-measure");
        }
    },
    // [S-roku-005] The season arm's admitted-number exclusion: the leg sits
    // out ONLY while SeasonRowCaption's admitted-number arm still routes
    // through TranslateWithParams (the carrier wall is pinned by
    // Utilities::LoadLocaleStringsFunctionObjectState above) AND the belt
    // the leg convicts is still shipped. If the catalog route goes, the leg
    // must be re-run headless; if the gate itself goes, the cure regressed —
    // both abort the run loudly.
    "EpisodeListTaskSeasonBelt::SeasonCaptionBelt": (load) => {
        const src = fs.readFileSync(path.join(REPO, "components/EpisodeListTask.brs"), "utf8");
        const body = functionBody(src, "SeasonRowCaption");
        if (!body) throw new Error("exclusion check: SeasonRowCaption definition not found");
        if (!/IsBoxedNumber\(item\.season_number\)/.test(body)) {
            throw new Error("exclusion mislabeled: SeasonRowCaption no longer carries the IsBoxedNumber gate the leg cites — re-measure");
        }
        if (!/TranslateWithParams\(/.test(body)) {
            throw new Error("exclusion stale: SeasonRowCaption no longer routes the admitted-number arm through TranslateWithParams — re-run the leg and re-admit");
        }
    },
};

// [S-roku-18 / phlix-roku-048] The extractor used to match `sub Test...`
// ONLY, so a leg written as `function Test...` was invisible: never executed,
// never counted, green by absence. Match both declaration keywords (BrightScript
// treats them identically for a no-return sub). Measured at this commit: zero
// function-form legs exist in tests/unit today (grep -cE '^\s*function\s+Test'
// across the suites = 0), so this fix moves no counts — it closes the class.
const testRe = /^\s*(?:sub|function)\s+(Test[A-Za-z0-9_]*)/im;

// --- coverage floor (phlix-roku-048 cure) ------------------------------------
// The harness used to PRINT its totals and assert NONE of them: a suite
// dropped from ALLOWED (with or without its file), a deleted `sub Test...`,
// or an EXCLUDED_TESTS entry added without re-measuring all shifted the
// census silently and the run stayed green. The floor below asserts the
// executed census directly, in FULL-BATTERY mode only (`--suite X` targeted
// runs deliberately skip it — their totals are a subset by construction).
// Values are MEASURED at this commit (baseline run before the floor existed:
// 'HEADLESS-UNIT total=486 failed=0 excluded=50', 41 suite lines, 0 FAIL,
// post-S-16/17/17b/19 settled exclusion set). Direction is deliberately
// asymmetric: executed/suites/checks are MINIMUMS (coverage may only grow
// without touching them), excluded is a MAXIMUM (exclusions may only shrink
// for free). A breach always means coverage silently moved — re-bless the
// floor IN THE SAME commit that legitimately changes the census (measured
// red first), never as a standalone edit; the same rotation law the
// route-manifest pins follow.
const COVERAGE_FLOOR = {
    suites: 41,         // full-battery suites executed (ALLOWED shrink -> red)
    executed: 486,      // legs executed (test disappearance -> red)
    excludedMax: 60,    // legs excluded (silent exclusion growth -> red); re-blessed 50->57 IN THE S-roku-037 commit that inverted the trailer door to opt-OUT — the seven boxed-typed-return legs it convicted as vacuous passes (reasons + pins above) moved executed->excluded, measured red first per the rotation law; re-blessed 57->58 IN THE S-roku-005 commit that admitted EpisodeListTaskSeasonBelt — the Translate-family wall (documented cluster, pin above) moves its admitted-number conviction executed->excluded, measured red first; re-blessed 58->60 IN THE S-roku-005 r1 CURE that added the Utilities.brs hostile-shape legs — the two catalog-copy arms (PhotoAlbumCaption's boxed-date "Undated" answer and FormatExifSummary's admitted-iso "ISO " line) route through the same LoadLocaleStrings function-object wall, measured red first (both FAIL at Utilities.brs:2050 before this entry existed), each pinned by Utilities::LoadLocaleStringsFunctionObjectState and each with a headless sibling that convicts the belt refusal (TestPhotoAlbumCaptionDateArmsSurviveBelt, TestFormatExifSummaryLiftsMalformedShapes)
    checks: 23,         // EXCLUSION_CHECKS entries (gate deletion -> red); re-blessed 24->22 IN THE S-roku-52 commit that retired the two SyncPlayManager exclusion legs with the suite; S-roku-037 adds three pins (23->26) — the MINIMUM stays 23, growth is free
};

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
    // [S-roku-037 / roku-042] Census guards for the opt-out trailer law.
    // (1) Every tests/unit/*.test.brs on disk must be accounted for: a file
    // outside ALLOWED ∪ EXCLUDED never executes, and a suite that never runs
    // cannot convict anything — silent absence was the original sin (see the
    // header). (2) The exemption map may not rot: every entry must name a
    // live allowed suite and carry a non-empty measured reason string.
    const unitDirBoot = path.join(REPO, "tests", "unit");
    for (const f of fs.readdirSync(unitDirBoot).filter((x) => x.endsWith(".test.brs"))) {
        const u = f.slice(0, -".test.brs".length);
        if (!ALLOWED.includes(u) && !EXCLUDED[u]) {
            console.error("SUITE CENSUS: tests/unit/" + f + " is neither ALLOWED nor EXCLUDED — admit it (trailer law is opt-OUT: every executed leg must print its trailer) or exclude it with a measured reason");
            return 1;
        }
    }
    for (const [u, why] of Object.entries(TRAILER_EXEMPT_SUITES)) {
        if (typeof why !== "string" || why.trim() === "") {
            console.error("TRAILER EXEMPTION UNDOCUMENTED [" + u + "]: opt-outs must carry a measured reason string (the EXCLUDED_TESTS idiom)");
            return 1;
        }
        if (!ALLOWED.includes(u)) {
            console.error("TRAILER EXEMPTION STALE [" + u + "]: exempted suite is not in ALLOWED — drop the exemption or re-admit the suite");
            return 1;
        }
    }
    // [S-roku-007 / finding roku-043] ROSTER CONVICTION: every EXCLUDED_TESTS
    // leg must name an @it case that exists in the Rooibos device plan — the
    // "device runs execute it" half of the exclusion promise is checked, not
    // recited — or stand in DOOR_ONLY_EXCLUSIONS with a measured reason. A
    // new exclusion without a device twin (or a door-only line without a
    // reason) reddens here; so does a door-only exemption whose @it was
    // later minted (the exemption must be deleted, not left to rot) or whose
    // exclusion no longer exists. Static grep only — never executes a device.
    {
        const planIts = devicePlanItNames();
        const liveEntries = new Set();
        for (const [s, legs] of Object.entries(EXCLUDED_TESTS)) {
            for (const t of Object.keys(legs)) {
                const key = s + "::" + t;
                liveEntries.add(key);
                const inPlan = planIts.has(t);
                const doorReason = DOOR_ONLY_EXCLUSIONS[key];
                if (inPlan && doorReason !== undefined) {
                    console.error("ROSTER CONVICTION: " + key + " is exempted as door-only but the device plan NOW lists an @it(\"" + t + "\") — delete the DOOR_ONLY_EXCLUSIONS line (the twin exists; the reason is stale)");
                    return 1;
                }
                if (!inPlan && doorReason === undefined) {
                    console.error("ROSTER CONVICTION: EXCLUDED_TESTS entry " + key + " names no @it case in the Rooibos device plan and carries no DOOR_ONLY_EXCLUSIONS reason — the leg runs NOWHERE (finding roku-043: an exclusion that promises a device twin must prove it)");
                    return 1;
                }
                if (doorReason !== undefined && (typeof doorReason !== "string" || doorReason.trim() === "")) {
                    console.error("ROSTER CONVICTION: DOOR_ONLY_EXCLUSIONS[" + key + "] carries no measured reason string");
                    return 1;
                }
            }
        }
        for (const key of Object.keys(DOOR_ONLY_EXCLUSIONS)) {
            if (!liveEntries.has(key)) {
                console.error("ROSTER CONVICTION: DOOR_ONLY_EXCLUSIONS key " + key + " is stale — no matching EXCLUDED_TESTS entry exists (re-admitted or renamed leg; drop the exemption)");
                return 1;
            }
        }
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

    let total = 0, failed = 0, excluded = 0, suitesRun = 0;
    const unitDir = path.join(REPO, "tests", "unit");
    const suites = (only ? [only] : ALLOWED).map((s) => {
        const file = path.join(unitDir, s + ".test.brs");
        if (!fs.existsSync(file)) { console.error("no such suite: " + s + " (" + file + ")"); process.exit(2); }
        return { s, file };
    });

    for (const { s, file } of suites) {
        if (EXCLUDED[s]) { console.log("EXCLUDED " + s + " — " + EXCLUDED[s]); continue; }
        suitesRun += 1;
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
            if (!crashed && TRAILER_EXEMPT_SUITES[s] === undefined && !out.includes(t + " passed")) {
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
    const checks = Object.keys(EXCLUSION_CHECKS).length;
    console.log("HEADLESS-UNIT total=" + total + " failed=" + failed + " excluded=" + excluded + " suites=" + suitesRun + " exclusion-checks=" + checks);
    // [S-roku-18 / phlix-roku-048] Coverage floor — asserted in full-battery
    // mode only (see COVERAGE_FLOOR). A breach means coverage moved silently;
    // the fix is to restore the lost coverage or re-bless the floor IN the
    // commit that legitimately changed the census, never here alone.
    if (only === null) {
        const breaches = [];
        if (suitesRun < COVERAGE_FLOOR.suites) breaches.push("suites " + suitesRun + " < floor " + COVERAGE_FLOOR.suites);
        if (total < COVERAGE_FLOOR.executed) breaches.push("executed " + total + " < floor " + COVERAGE_FLOOR.executed);
        if (excluded > COVERAGE_FLOOR.excludedMax) breaches.push("excluded " + excluded + " > ceiling " + COVERAGE_FLOOR.excludedMax);
        if (checks < COVERAGE_FLOOR.checks) breaches.push("exclusion-checks " + checks + " < floor " + COVERAGE_FLOOR.checks);
        if (breaches.length) {
            console.error("HEADLESS-UNIT COVERAGE FLOOR BREACHED: " + breaches.join("; "));
            console.error("Coverage silently moved (suite/test disappearance, exclusion growth, or a deleted gate). See COVERAGE_FLOOR above; re-bless only from a measured census in the same commit that legitimately changed it.");
            return 1;
        }
    }
    return failed === 0 ? 0 : 1;
}

main().then((rc) => { process.exitCode = rc; }).catch((e) => { console.error(e); process.exitCode = 1; });
