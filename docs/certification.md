# Roku Channel Certification Checklist

**Source:** Roku Channel Certification Requirements (developer.roku.com); manifest law re-verified against the live [channel-manifest page](https://developer.roku.com/dev/docs/channel-manifest) on 2026-10-29 (M-ROKU-07)
**Date Retrieved:** August 2026 (rsg_version/required-attrs rows re-checked 2026-10-29)
**Channel:** Phlix (com.phlix)
**Version:** 1.0.1

---

## 1. General Certification Requirements

| # | Requirement | Status | Notes |
|---|-------------|--------|-------|
| 1.1 | Application launches without crashing | UNVERIFIED — needs device | |
| 1.2 | Application responds to user input within 2 seconds | UNVERIFIED — needs device | |
| 1.3 | No ANR (Application Not Responding) dialogs | UNVERIFIED — needs device | |
| 1.4 | Memory usage acceptable (< 512MB typical) | UNVERIFIED — needs device | |
| 1.5 | All required manifest keys present | PASS — audited set only (NOT a key-completeness verdict on Roku's live spec) | Rotated by S-roku-025 (finding roku-027) from the unqualified PASS: the row recited wider coverage than any gate actually convicts, and a gate must never claim coverage it lacks (ceiling-silence law). WHAT THIS PASS MEANS — the AUDITED SET, presence gate-pinned key by key: `title`/`major_version`/`minor_version`/`build_version` (`make validate-manifest`), `rsg_version=1.3` (CHECK-39), `ui_resolutions=hd` (CHECK-38's exact-token law plus CHECK-87 R2's REQUIRED tuple), and CHECK-87 R2 REQUIRED's remaining members `mm_icon_focus_hd`/`mm_icon_side_hd`/`splash_color`/`splash_min_time`/`screensaver_title`/`minimum_firmware_version` — deleting any of these lines reddens the gate; the companion absence laws (`splash_width`/`splash_height`/`screensaver_private`/`mm_icon_focus_sd` BANNED by CHECK-87 R2) hold the retired keys off the manifest. OUTSIDE THE AUDIT, ON DISK: `mm_icon_focus_fhd` (live docs: "The app will not appear on devices … without this attribute", 540x405) is declared and the generated 540x405 asset ships (`images/icon-focus-fhd.png`, 148,730 B; measured in docs/device-verification.md Asset State) — the required-key gap CLOSED by S-roku-11 (2026-12-03) — but no gate's REQUIRED tuple carries the key (measured: zero fhd references in `scripts/verify-runtime.sh`), so deleting the manifest line reddens nothing today: the closure is a disk fact, not a conviction. OUTSIDE THE AUDIT, UNRESOLVED: `subtitle=` and `description=` ship in neither the manifest nor any REQUIRED tuple, and whether Roku's live channel-manifest spec REQUIRES them could not be verified off-device (no web on the build box) — the owner live-spec check stands OPEN ahead of submission, and until it lands this row claims the audited set only. History kept: this row was once a false PASS — R6.1 "fixed" the manifest but shipped `rsg_version=7.0`, not a legal value (see §1a, M-ROKU-07); now 1.3, pinned by CHECK-39. `mm_icon_focus_sd` stays retired and CHECK-87-banned; `mm_icon_side_hd`, which R6.1 counted as a fix, remains a LEGACY (deprecated) attribute per the same docs — present but no longer cert-relevant |
| 1.6 | Version numbers consistent (manifest, package.json, Makefile) | PASS | All 1.0.1 per R6.1 |
| 1.7 | Package size within the submission ceiling | PASS — guarded | S-roku-30 (review phlix-roku-032): `scripts/verify-package.sh` leg 9 convicts when the artifact's OWN bytes (the zip that gets uploaded) exceed the 4,194,304 B (4 MiB) submission ceiling. Measured at this lane's base: `phlix.zip` = 3,285,428 B = 78.3% of the ceiling (splash-fhd.png alone carries 1,441,342 B, §3.7) — headroom is real but finite, so the guard fails loud at build time instead of at the submission window. The leg runs inside `make package` and names itself in the package.yml verify step (`Verify sideload zip layout + size ceiling`) so the gate stands between any artifact and the upload/publish paths |
| 1.8 | Minimum firmware floor declared and pinned | PASS | S-roku-55 (phlix-roku-057) declared `minimum_firmware_version=9.3.0` in the manifest; S-roku-055 (finding phlix-roku-063) pins its PRESENCE in CHECK-87 R2's REQUIRED set — deleting the line now reddens `make verify-runtime` (mutation-proven by plant-WW in `tests/scripts/verify-runtime-portable.sh`), so the floor can no longer survive by convention alone. The floor is load-bearing for the shipped API assumptions it carries: (a) the row-3.1 transport-key posture — the shipped `OnKeyEvent` arms depend on the CURRENT RSG transport-key dispatch (play/pause/rewind/fastforward/replay), with `components/RemoteKeys.brs` normalizing the legacy SDK-era alias spellings ("rev"/"fwd"/"instantreplay"/"playpause") onto the current arm names for every sender inside the declared range; (b) the `rsg_version=1.3` observer-callback posture (§1a) names Roku OS 9.3 as its reference generation (the entry defaults to 1.2 as of 9.3); (c) the whole media surface is https-only modern OS. Below the floor the store refuses the install — that is the declaration's job. The exact sub-floor legacy-remote mapping cannot be verified from the host build box (real hardware required — this row's Could-not-verify clause), which is precisely why the floor is declared rather than assumed |

### 1a. Manifest value-space truth (M-ROKU-07, re-verified 2026-10-29)

`rsg_version` is a real manifest key and it does **not** take a SceneGraph
component-library release number. Per the live channel-manifest docs
(retrieved 2026-10-29), it "Sets the SceneGraph observer callback model", with
documented values **1.0** (deprecated as of Roku OS 8), **1.2** (what the entry
"defaults to … as of Roku OS 9.3 if it's not specified") and **1.3** named on
the page itself. **1.1** is NOT named there — its authority inside the accepted
set {1.0, 1.1, 1.2, 1.3} is brighterscript's vendored `RSG_VERSIONS` map
(`dist/RokuConstants.js`: 1.1 `introducedAt` 7.5.0, `removedAt` 14.5.0),
re-verified byte-for-byte by the M-ROKU-07 review (m2 attribution tightening).
The shipped `rsg_version=7.0` conflated this key with RSG's package
version — devices silently ignore unknown values, so for the channel's whole
life the line was a false-comfort knob that ran on the firmware default, and
no vendored tool could catch it (brighterscript treats unknown-but-semver
values as valid by design).

Certification posture: the same page states — verbatim — "You must set this
parameter to `rsg_version=1.3` by October 1, 2026, to continue passing
certification testing." That deadline has passed, so **1.3 is now the shipped
value** (`manifest`, with its rationale comment block; CHECK-39 in
`scripts/verify-runtime.sh` pins the value space, the 1.3 cert posture, the
comment's presence, and Roku's companion rule that "Eval() cannot be used with
`rsg_version=1.2`" — shipped code calls Eval zero times, keeping the
declaration honest). Feature-usage note, per the observer-model semantics: the
channel's `ObserveField` sites and `roSGNodeEvent` task loops are core
SceneGraph at every rsg version — nothing in the codebase relies on a >=1.1
exclusive behavior; 1.3 is declared for certification, not capability. The
site count is deliberately not recited here: a number in prose rots with every
wave (the repo's own drift law — name > number), so when a figure is needed
re-measure it live with
`grep -roE '\bObserveField\(' --include='*.brs' source components | wc -l`.
The static-check register that belts these postures lives in
`docs/static-checks.md`; its header states the CHECK count as the single
source, cited here and never restated.

---

## 2. Deep Linking & Content Discovery

| # | Requirement | Status | Notes |
|---|-------------|--------|-------|
| 2.1 | Cold-launch deep linking (contentId + mediaType) | PASS | Implemented R6.3: main.brs reads args, validates, routes |
| 2.2 | Warm deep linking (roInput) | PASS | Corrected S-roku-02 (phlix-roku-002): rides the declared observed-field interface — main.brs writes warmDeepLinkParams + bumps alwaysNotify warmDeepLinkSeq; PhlixApp Init observes warmDeepLinkSeq → OnWarmDeepLinkNotice dispatches HandleWarmDeepLink on the render thread. The prior R6.4 claim covered a bare task-thread scene.HandleWarmDeepLink dot-call, which is not a legal SceneGraph cross-thread contract. Device leg unverified this lane (offline gates + headless suite green) |
| 2.3 | supports_input_launch in manifest | PASS | Added in R6.4 |
| 2.4 | Deep link works when not authenticated | PASS | Deep link stashed to Storage, resumed after login |
| 2.5 | Content-not-found handled gracefully | PASS | ShowContentNotFoundDialog (R3.1) |

---

## 3. User Interface & UX

| # | Requirement | Status | Notes |
|---|-------------|--------|-------|
| 3.1 | All remote keys handled (including replay, info) | PASS | R6.9: the replay + info arms implemented; intervals corrected — the arm keys are the current RSG set handled by PlayerScene.onKeyEvent (options, up, down, back, OK, play, pause, rewind, fastforward, left, right, replay, info); "instantreplay" is the legacy SDK-era key string, retired from the docs so this row and the shipped handler read as one story (RT-043) |
| 3.2 | Transport key intervals follow convention | PASS | R6.9: rewind/fastforward=30s, left/right=10s |
| 3.3 | Back button exits channel from root | PASS | M-ROKU-01: OnKeyEvent consumes back at empty stack and raises exitChannel; main() returns (CHECK-31). M-ROKU-16: the bootstrap screens (Connect/Login/ServerPicker) no longer eat Back — their handlers never consume it, so the press bubbles to that exit arm (CHECK-47 R1); a bootstrap screen that disabled Back would re-trap a signed-out user |
| 3.4 | Focus does not steal from user | PASS | R5.10: HomeScene.SetFocus only on first load |
| 3.5 | Trickplay thumbnails on scrub | PASS | S-roku-12 (carrier `7bf50e5` + r1 `6c163504`) — the old R6.10 FAIL row described the PRE-fix era honestly for its day, and that day has passed: both halves of the binary-BIF chain now ship. Server (docs/bif_thumbs.md, Current state): `BifWriter` produces the real `thumbs.bif` beside the sprite sheet, `GET /api/v1/media/{id}/trickplay` advertises it (`trickplay_bif_url` present ONLY when the file exists on disk and is non-empty — absent, never null), and the byte route serves it behind `SignedUrlMiddleware` with ETag/304. Client: `PlayerScene` dispatches the read on a dedicated `ApiTask` node at playback start (`ApiClient.getTrickplay`, skip-if-busy guard per the CHECK-11 doctrine) and `OnTrickplayResponse` applies the signed URL to `Video.bifDisplay`; an absent key or failed envelope is a tolerated no-op. The R6.10-era defect was theater, not a format gap: the block read a phantom `m.playbackInfo.trickplay_bif_url` key no server playback-info response ever carried. Route shape pinned by the headless suite `tests/unit/PlayerSceneTrickplay.test.brs` (run-headless-unit.mjs registration); the row↔code honesty belt is CHECK-116. On-device scrub rendering remains unconfirmed (no hardware — the §1 device rows carry that scope); the mechanism itself is unit-proven end-to-end |
| 3.6 | Channel icon appears correctly in Roku UI | PARTIAL | Placeholders replaced by generated art at exact spec dimensions (see Asset State; `mm_icon_focus_hd` 51,879 B, `mm_icon_side_hd` 20,433 B, `mm_icon_focus_fhd` 148,730 B — the focus_fhd key+asset gap closed by S-roku-11). Open: art is machine-generated not designer-commissioned, and no on-device confirmation (BLOCKED, no hardware) |
| 3.7 | Splash screen displays correctly | PARTIAL | Placeholders replaced: measured splash-sd 276,935 B, splash-hd 682,827 B, splash-fhd 1,441,342 B at exact spec dimensions (docs/device-verification.md Asset State). Open: brand-commissioned art + on-device confirmation (BLOCKED) |

---

## 4. Video Playback

| # | Requirement | Status | Notes |
|---|-------------|--------|-------|
| 4.1 | Video plays without stuttering | UNVERIFIED — needs device | |
| 4.2 | Audio track switching works | PASS | R6.7: audioTrack field used (was false claim it didn't work) |
| 4.3 | Subtitle track selection works | PASS | R6.6: currentSubtitleTrack (string TrackName) |
| 4.4 | Global caption mode respected | PASS | R6.5: roDeviceInfo.GetCaptionsMode observed |
| 4.5 | Caption toggle in overlay | PASS | R6.5: On/Off/Instant replay/When mute |
| 4.6 | Playback progress reported | PASS | R4.11: progress buffered until API session ready |
| 4.7 | Playback completion reported | PASS | R4.4: completeSession implemented |
| 4.8 | Transcode handled when needed | PASS | R1.5: transcode flow exists; R6.8: CanDecodeVideo gating |

---

## 5. Network & Performance

| # | Requirement | Status | Notes |
|---|-------------|--------|-------|
| 5.1 | Network calls off render thread | PASS | R1.1-R1.3: ApiTask pattern |
| 5.2 | Login does not block render thread | PASS | R1.2: async login |
| 5.3 | Paging implemented for large lists | PASS | R5.1-R5.4: LibraryScene, SearchScene, SeriesScene, SeasonScene, FavoritesScene |
| 5.4 | HTTP response caching | PASS | R5.9: LRU cache, 50 entries, 60s TTL |
| 5.5 | Device capability detection | PASS | R6.8: CanDecodeVideo, GetVideoMode, GetModel, memory tier |
| 5.6 | No 1Hz no-op timer | PASS | R5.5: removed dead timer |
| 5.7 | Exponential backoff on polling | PASS | R5.6: transcode poll 1s→1.5x→10s cap, 120s budget |

---

## 6. Error Handling

| # | Requirement | Status | Notes |
|---|-------------|--------|-------|
| 6.1 | User-visible error dialogs | PASS | R3.1: ShowErrorDialog, ShowContentNotFoundDialog |
| 6.2 | Network errors handled gracefully | PASS | R3.2-R3.5: various error handlers |
| 6.3 | Playback errors shown to user | PASS | R3.1: SetProgressWarning, ShowProgressAuthError |

---

## 7. SyncPlay / Watch Together

| # | Requirement | Status | Notes |
|---|-------------|--------|-------|
| 7.1 | SyncPlay session can be joined | PASS | R4.0-R4.2: SyncPlay contracts, REST, field casing |
| 7.2 | Progress buffered until session exists | PASS | R4.11: m.apiSessionReady tracking |
| 7.3 | Heartbeat not sent when not joined | PASS | R4.12: m.yourId check in SendTimePing |
| 7.4 | SyncPlay task lifecycle managed | PASS | R5.10 + MJ-7: the leave/close frame is flushed before the thread dies — control="stop" runs ONLY from StopSyncTaskNow, driven by the task's own "closed" event with a bounded 2s fallback Timer guarded on syncUserStopped (CHECK-79 pins the single custody sink; the era immediate stop was the ghost-member defect) |
| 7.5 | Joiner adopts the group anchor on first group_state | PASS | MJ-9: SPEC §4 playback_position (ms, unstamped - §10.2 join-catch-up stays an OPEN decision and the reference law forbids inventing drift adjustment) applied exactly once per (re)join for followers only, type-gated, negatives dropped, clamped to current_media_duration, a definite different-title match silently suppresses adoption (notice copy is owner-gated), echoes wrapped in m.applyingRemote (CHECK-80 pins the custody and parsing families; the era at-zero joiner awaited the first host playback frame) |
| 7.6 | WS key/mask entropy is re-seeded on every dial | PASS | MJ-17: SeedWebSocketEntropy folds the per-install channel client id, the device model and the millisecond wall clock through SHA-1 and seeds the Rnd stream via the brighterscript-declared Rnd(-n) seeding verb at the head of NewWebSocketKey, so the Sec-WebSocket-Key and every frame mask drawn behind it ride a per-dial stream; the factory's seconds-granularity Rnd(0) clock seed can no longer be enumerated from a coarse boot-time window to forge the R-ROKU-05 accept proof (roEVPDigest absence degrades to a time-only - still per-dial - seed); CHECK-81 |
| 7.7 | Signed media URLs cross the TLS boundary only upward | PASS | MJ-19: IsStreamUrlAdmissible gates every stream.url consumption site (direct play, audiobook, tuner 302 Location) - https origins refuse http:// media targets (the browser mixed-content rule the repo's own M-ROKU-14 doctrine already calls the exploitable class), fabricated schemes and malformed hosts are refused via OriginOfUrl, root-relative paths ride the origin and stay admissible, and refusals degrade into the sites' existing localized no-stream chrome (refusal-reason copy is an owner decision - disclosed, not minted); CHECK-82 |
| 7.8 | A 302 Location is absolutized before playback and scheme-less survivors die at the node boundary | PASS | MN-24: resolveLocation runs ResolveRedirectTarget(url, Location) - the same absolutization sendRaw obeys - before returning, and all three playback surfaces (video, audiobook, live tuner) refuse any non-http(s) candidate through their existing no-stream dialog; the root-relative class MJ-19 doctrine admits can no longer reach a content node unfetched; CHECK-83 |
| 7.9 | The SyncPlay party leg survives a transient drop | PASS | MJ-8: both sockets reconnect on the SHARED 5-rung ladder (SyncPlayProtocol owns the table once), re-joining the server-learned group behind each fresh handshake; OS keepalive armed, a 3-tick pong watchdog drops black-holed routes into the ladder, and "closed" reaches the scene only at true exhaustion. MN-11: every socket write binds its count - a short write is treated as death. CHECK-88 |
| 7.10 | Cleartext origins meet the consent gate at boot too | PASS | MN-23: ShowLogin re-gates a pre-consent-law persisted server_url through ServerUrlUsesCleartextToRemoteHost → ShowConnect BEFORE any credential screen spawns; Connect() stays the loud explicit-consent chokepoint (LAN/loopback http stays silent by law). CHECK-92 |

---

## 8. Certification Items from the client-gap audit (`client_missing.md` §3.10 — archived in the phlix-docs repo under `docs/old/`)

| # | Issue | Fix Phase | Status |
|---|-------|-----------|--------|
| 8.1 | No deep linking | R6.3, R6.4 | PASS |
| 8.2 | No trick-play UI / pause indicator | R2.1, R2.2, R6.10, S-roku-12 | PASS — the pause half shipped in the R2.1/R2.2 era and was hardened by the C20 cure (a `paused` state transition reveals the transport controls and re-titles the focused play/pause button; PlayerScene state handler); the trick-play half shipped end-to-end with S-roku-12 (`7bf50e5` + r1 `6c163504`): the "server BIF gap" named in this row's old FAIL grade closed server-side (BifWriter producer + `/media/{id}/trickplay` advertiser + signed byte route — docs/bif_thumbs.md) and client-side (real `ApiTask` fetch applying `Video.bifDisplay`, pinned by `tests/unit/PlayerSceneTrickplay.test.brs`); see row 3.5, and CHECK-116 belts both rows against the shipped code |
| 8.3 | No user-visible error dialogs | R3.1 | PASS |
| 8.4 | Global caption setting ignored | R6.5 | PASS |
| 8.5 | Missing mm_icon_focus_sd, placeholder art, wrong splash dims | R6.1, R6.2 | FAIL (art not commissioned) |
| 8.6 | Back never exits the channel | R0.3 | PASS |
| 8.7 | Blocking network on the render thread at login | R1.2 | PASS |

---

## 9. Accepted-Risk Register (governance rows)

Four security findings are NOT cert failures but standing risk acceptances under owner
rulings or documented platform behavior; they are recorded here so the certification
submission carries an explicit risk-acceptance line for each (phlix-roku-031,
phlix-roku-033, phlix-roku-062, phlix-roku-063). No code change is demanded for any of
them while the cited owner law or ruling stands.

| # | Risk | Accepted basis | Shipped posture that bounds it |
|---|------|----------------|--------------------------------|
| 9.1 | The SyncPlay party leg carries the full-scope account JWT over cleartext `ws://` (phlix-roku-031, medium) | **Owner law M-ROKU-22** governs the tradeoff: `SyncPlayTask` rides `roStreamSocket` — plaintext TCP, no TLS — so this build ships no `wss://` path. That is a BUILD limitation, not a platform one: Roku's TLS client socket `roSecureSocket` exists and the `wss` migration is the ruling's own DEFERRED arm (docs/static-checks.md CHECK-46 scope note). | Custody rests on refusal law, not on transport inability: `SyncPlayWsRefusedForOrigin` (M-ROKU-14) refuses an `https://` server origin BEFORE the credential is read, so a TLS-established JWT is never offered on a cleartext handshake; the surviving `ws://` dial targets a Roku-reachable plaintext `:8097` whose REST lane is already cleartext (no new exposure class; off-LAN `http://` cannot be persisted without the M-ROKU-15 consent gate). The JWT rides the two-entry `Sec-WebSocket-Protocol: bearer, <jwt>` carrier, built client-side by `BearerSubprotocolOffer` in `source/lib/SyncPlayProtocol.brs` (cited by function name, never by line — repo drift law: name > number; grep `BearerSubprotocolOffer`) and never a `?token=` query (server law since phlix-server `424c14d0`), and the accepted 101 must additionally match the RFC6455 `Sec-WebSocket-Accept` hash — fail-closed (`VerifyHandshakeAccept`; CHECK-46, composition censused by CHECK-54). |
| 9.2 | ECP warm deep-linking is an unauthenticated LAN trigger (phlix-roku-062, low) | **Documented platform behavior.** Any LAN peer that can drive the Roku ECP (`POST :8060/input`) can inject a warm deep-link into the running channel — ECP is Roku's second-screen control API and offers no per-channel authentication a client could check; refusing it would break the platform's own remote/Companion-app launch path. Recorded here as the certification doc's explicit acceptance sentence; no code change. | Injected params are not trusted blindly: the warm path shares the cold-launch R6.3 validation/routing (`ExtractDeepLinkParams` refuses invalid shapes before any route is taken; cert rows 2.1–2.4 PASS), and the deep link can only steer navigation inside this channel under the user's existing session — it mints no credential and, unauthenticated, lands behind the same login gate (row 2.4: stashed to Storage, resumed after login). |
| 9.3 | Auth tokens are stored plaintext in the app's `roRegistrySection` (phlix-roku-063, low) | **Owner ruling D6c** (estate cookie-auth design, COOKIE-DESIGN §2.1/§4.6, 2026-11-05, restated in `source/lib/Storage.brs` header): device-class bearer custody in the registry is BY DESIGN, not a deferral — a Roku channel has no cookie jar and Roku exposes no user-scoped secure-storage API; the registry is per-channel app-sandboxed, not readable by other channels. | The bearer-token keys (`auth_token`, `refresh_token`, `session_id`) share the sandboxed section with non-secret settings (`server_url`, `username`, quality/track prefs, `pending_deep_link`, the hub-mode keys); logout clears all six custody keys (`auth_token`, `refresh_token`, `session_id`, `connection_kind`, `active_server_id`, `active_server_name`) synchronously on the render thread before any async server call (R1.3, so a rapid re-login cannot observe stale session data), and the 16 KB per-channel registry budget is tracked with a 12 KB warning threshold. |
| 9.4 | Remote-control and screen-mirroring pairing consent proceed over cleartext with no persistent on-screen indicator and no https probe before consent — the screen-mirroring PIN exposure window (phlix-roku-033, medium) | **Documented platform behavior — disk re-grounded by the S-roku-31 lane, honest outcome doc-only.** The remote-consent prompt, the pairing PIN the TV displays, and screen-mirroring activation are rendered and held by RokuOS itself, OUTSIDE the channel sandbox: ECP is the OS's cleartext HTTP control surface on `:8060` (docs/debugging.md "ECP router (port 8060)"; the `:80` dev installer is likewise cleartext with HTTP digest — Makefile install comment, README). The package's whole surface to that machinery is as a TARGET: cold-launch args, warm `roInput` events (the row-9.2 lane), and key codes reaching the scenes' `OnKeyEvent` handlers both from the paired physical remote and via the unauthenticated ECP `:8060/keypress`/`/input` path the row-9.2 lane already registers as accepted (docs/debugging.md) — in every case the channel merely RECEIVES the dispatched keys; it never renders, gates, or observes the OS pairing dialog. A census of source/ and components/ finds zero OS remote-consent, pairing, or PIN surfaces the channel owns, and BrightScript exposes no API for a channel to observe OS consent state, draw a persistent indicator over an OS dialog, or move ECP behind TLS — the indicator/probe arm is NOT app-controllable from this build, and no code change was fabricated to pretend otherwise. | Every consent surface the channel DOES own is loud, default-deny, and gate-pinned: `Connect()` will not persist a cleartext `http://` origin outside the LAN/loopback/link-local class without the explicit cataloged consent dialog (`ServerUrlUsesCleartextToRemoteHost`; `connect_cleartext_title`/`_message`/`_continue` — M-ROKU-15; cert row 7.10; CHECK-48, with the CHECK-92 boot re-gate for origins persisted before the law), and a candidate origin is `/health`-probed before any persist. Credentials never ride to a different host or DOWN to cleartext (redirect custody, docs/static-checks.md CHECK-48); a TLS-issued account JWT is never offered on a cleartext SyncPlay dial (M-ROKU-14, row 9.1); and even the app-typed `sp_*` join secret crosses only as its SHA-256 digest (`syncplay_group_join.password_hash`, SPEC §4) — the plaintext never touches the socket. The residual is the OS pairing window itself, bounded by the same home-LAN trust plane every cleartext ECP route and the `:80` developer installer share on a dev-mode device — the host-side entry points into both are the Makefile's real device legs (`make install`, `make launch`, `make stop`); repo quality gates run through `make lint` and `make verify-runtime` (the tree ships no `dev` target). The PIN-exposure duration is explicitly device-unverifiable from the host (a real LAN pair of devices is required — the step's own "Could not verify" clause), recorded here for certification visibility. |

---

## FAIL Items Requiring Attention

1. **Trickplay (3.5):** Server provides sprite sheet format; Roku requires BIF binary format. Server-side gap: getTrickplay endpoint does not expose a BIF URL.
2. **Channel icon (3.6):** PARTIAL. Placeholder sizes (166B-6917B) are gone; generated art ships at spec dimensions, and the `mm_icon_focus_fhd` required-key gap closed with S-roku-11 (key declared + 540x405 asset shipped, 148,730 B). Designer-commissioned brand art is still an open action item (R6.2).
3. **Splash screen (3.7):** PARTIAL. Measured splash set is 276,935 / 682,827 / 1,441,342 B (SD/HD/FHD), generated at spec dimensions; designer-commissioned branded assets remain an open action item.

## UNVERIFIED Items Needing Device

- Application launches without crashing (1.1)
- Application responds to user input within 2 seconds (1.2)
- No ANR dialogs (1.3)
- Memory usage acceptable (1.4)
- Video plays without stuttering (4.1)
- All playback quality checks

## Required for Submission

1. Commission proper channel art (basis: `images/` holds 8 files = 6 manifest-declared spec slots [focus_hd, focus_fhd, side_hd, splash sd/hd/fhd] + 1 retired legacy `icon-focus-sd.png` + the runtime poster fallback `placeholder.png`) — the `mm_icon_focus_fhd` residual (540x405, a REQUIRED manifest attribute per the live channel-manifest docs; M-ROKU-07 residual note, reviewer M3's icon clause) is CLOSED by S-roku-11: the key is declared and the generated asset ships. Commissioning designer brand art across all six required slots remains the open action
2. Server-side: expose BIF URL in getTrickplay endpoint, OR implement sprite-based preview in R2.1 overlay
