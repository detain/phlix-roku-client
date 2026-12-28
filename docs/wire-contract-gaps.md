# Wire-contract gaps (client-side ledger)

Gaps where the Roku client needs a server/contract field that does not exist
yet. The client renders only what the wire carries; it never fabricates state.

## WC-1 (ROK-24 / ROK-S23): per-user watched/progress on children lists — CLOSED 2026-11-13

- **Need:** season and episode lists (`SeriesScene`, `SeasonScene`, loaded by
  `components/EpisodeListTask.brs` via `GET /api/v1/libraries/{id}/items`
  with `parentId`) should show a watched mark and a progress indicator.
- **Finding at dispatch (phlix-server tip):** `WebPortalRouter::getLibraryItems`
  returns `MediaItemShaper`-shaped rows with NO `user_data` block. The
  add-only `user_data` block (`favorite`, `rating`, `like_level`, `watched`)
  exists only on the item-detail response and the favorites list
  (`MediaUserDataController`). No per-item resume position is on the list rows.
- **Decision:** per the plan's risk gate, the client does not render watched
  or progress marks blind. The per-user state source it already uses is the
  detail fetch (`DetailScene.brs`, `m.userData.watched`) plus the
  continue-watching rows for resume offsets; per-row N+1 detail fetches for a
  list are rejected (memory/latency on 512 MB devices).
- **Ticket (to phlix-server / phlix-contracts):** add an ADD-ONLY
  `user_data: { watched: bool, position_ticks?: int }` to rows of
  `GET /api/v1/libraries/{id}/items` (at minimum when `parentId` is set),
  mirroring the detail endpoint's shape. Once present, the client adds the
  mark in `EpisodeListTask.brs` where the ContentNode is built.

- **Resolution (2026-11-13, owner ruling: build end to end):** phlix-server
  `553e56f` adds the add-only per-row `user_data`
  (`{watched, position_ticks, duration_ticks, progress_percent}`) to
  `GET /api/v1/media?parentId=` rows (the endpoint `getLibraryItems` actually
  calls in drill-down mode), and `@phlix/contracts` `2d87e75` types it. The
  client renders it in `EpisodeListTask.brs` via `WatchStateCaption`
  (`source/lib/Utilities.brs`): the localized `common.watched` word for a watched
  row, a whole-percent string for a started row, nothing when the block is
  absent (older server). Both grids set `caption1NumLines`/`caption2NumLines`
  so the second description line renders.

## WC-2 (phlix-roku-079 / GAP R-012 [MJ-1]): per-item resume position on the detail page — TRACKED-BLOCKED (awaiting the server capability)

- **Need:** `DetailScene` should start playback at the active profile's saved
  position for the item being opened. The server computes that number
  internally (`WatchHistory::getResumePosition` in phlix-server
  `src/Auth/WatchHistory.php`) but exposes no per-item resume HTTP surface:
  the `GET /api/v1/media/{id}` detail response's `user_data` block carries
  `{favorite, rating, like_level, watched}` only, and
  `GET /api/v1/media/{id}/playback-info` carries no position either. WC-1's
  per-row `position_ticks` landed on `GET /api/v1/media?parentId=` drill-down
  rows — it does not answer an arbitrary item's detail fetch.
- **Client behavior (shipped, deferral stated in code):** the resume offset is
  recovered by a heuristic scan — one `GET /me/continue-watching` lookup per
  detail load, matched on `media_item_id` with `position_ticks` in 100ns
  units (`LoadResumePosition` / `ApplyResumeFromContinueWatching` in
  `components/DetailScene.brs`; ApiTask's GET cache usually serves it from the
  rail fetch that just happened, so the common path costs no extra network).
  That feed is a bounded window (server default limit 10, most-recently
  started items), so an item outside the window loses the resume point and
  Play restarts from 0 — degraded silently and on purpose: resume is an
  enhancement and must never block, error or double-fire the Play button.
  The `[MJ-1]` comments at the scan say exactly this; this row is the ledger
  copy of the same admission, so the deferral stays honest in both places.
- **Decision:** tracked-blocked, not a client defect. Per the plan's risk gate
  the client renders only what the wire carries and does not fabricate
  state; the cure is upstream. No client-side widening of the scan was
  shipped (same traffic/memory reasoning WC-1 used to reject per-row N+1
  detail fetches on 512 MB devices).
- **Ticket (to phlix-server / phlix-contracts):** add an ADD-ONLY resume
  position to the item-detail response — e.g. extend its existing `user_data`
  block with `position_ticks` (+ `duration_ticks`) on `GET /api/v1/media/{id}`,
  sourced from `WatchHistory::getResumePosition` for the session's active
  profile (mirroring WC-1's row shape). Once present, the client replaces the
  continue-watching scan in `DetailScene.brs` with the direct read.

## WC-3 (phlix-roku-073): server-side rendition selection for multi-audio items — DEVICE-INHERENT, no ticket

- **Need:** a multi-audio item's `GET /api/v1/media/{id}/playback-info`
  carries a richer audio shape than the TV can act on.
  `StreamTrackShaper::audioTracks()` (phlix-server
  `src/Media/Library/StreamTrackShaper.php`) emits
  `{id, codec, language, channels, bitrate, title, index, stream_index,
  default}` per track, and the rendition ladder
  (`src/Media/Streaming/Rendition.php`, `toArray()`) carries
  `{id, label, width, height, bitrate, codecs, url, is_original, is_copy,
  video_bitrate}`. The parity question this answers: why the client cannot
  select a rendition server-side and receive its audio with it.
- **Platform law (why it cannot — the device-inherent half):** Roku gives a
  channel no rendition surface to bind a server id to. Per the live Video
  node reference — https://developer.roku.com/dev/docs/video, the "Audio
  fields" table and the "Automatic audio track selection" section, retrieved
  2026-12-24 — `availableAudioTracks` is READ_ONLY and each entry carries
  only `{Language, Name, Track, HasAccessibilityDescription,
  HasAccessibilityEAI}`: no server track id, no codec, no bitrate, no
  variant handle. The single writable audio control is `audioTrack`, a
  string set to the device's own `Track` value, and even that is advisory:
  `currentAudioTrack` is READ_ONLY and "may be different than the track
  being selected (for example, when the Roku media player cannot play a
  certain format)". The same page states the OS picks the track itself from
  device-level settings (preferred language, country code and descriptive
  flag, then bitrate/format quality) and recommends that apps "use the audio
  track selection logic provided by the Roku OS instead of implementing
  their own"; switching without a gap needs `seamlessAudioTrackSelection`
  (Roku OS 13.0+), is HLS-only, must be set before any command reaches the
  node and "may not be changed during video playback". No wire field widens
  any of that, so this row files no ticket against phlix-server or
  `@phlix/contracts`: the divergence is the platform, not a missing server
  capability.
- **Client behavior (shipped, and the legitimate shape Roku carves out):**
  `PlayerScene` does run a user-controlled track menu —
  `OpenAudioTrackList()` builds the rows from `playbackInfo.audio_tracks`
  and `OnAudioTrackSelected()` writes the node's `audioTrack`, with the
  node's own list authoritative: the pure `NodeAudioTrackKey` leaf
  (`source/lib/Utilities.brs`) answers `""` for any id the node does not
  list, so an unmatched pick is neither applied nor persisted (the
  persist-only-if-applied law, ROK-S2). An accepted choice is stored under
  `preferred_audio_track` and re-applied on the first `playing` state. The
  `audioTrack` note above permits exactly this — an app-side write "unless
  they are implementing their own track selection menu that users control" —
  so the menu is platform-sanctioned, not a parity defect.
- **Disclosed residual (client-side, not a wire gap, not cured here):** the
  join in `NodeAudioTrackKey` matches on an `id` key read off each
  `availableAudioTracks` entry — and `id` is not among the keys the page
  above documents for those entries. Either firmware adds that key
  undocumented (the switch works, and the docs are incomplete), or it does
  not (every server pick answers `""`, is never applied nor persisted, and
  the UI reports `player_err_track_unavailable`). Which arm is live is
  device-unverifiable off-hardware, exactly the class this file's
  device-inherent rows exist to record rather than guess past. The headless
  suite cannot settle it either way: `tests/unit/TrackSelection.test.brs`
  hand-builds node entries carrying `id`, a shape the platform docs do not
  promise, so its green is a matcher-shape pin, not device evidence. The
  follow-up is client-only — measure on hardware, then join on the
  documented `Language`/`Name` keys (or drop the `id` leg) behind a
  red-first leg whose fixture matches the documented entry shape — and no
  server or contracts change substitutes for it. It stays outside this row
  (the ledger, not the code) so the next auditor reads the whole divergence
  at once: the rendition half is device-inherent and closed here; the
  matcher half is a named client card, not a wire gap.

## Design note DN-1 (ROK-51 / ROK-S36): profile switch, PIN-guarded switch vs QR pairing — DEFERRED, no code

- **Question:** how a household member switches the active profile on the
  TV. Two shapes were weighed: a PIN-guarded in-channel switch (pick a
  profile on the device, enter its PIN with the remote when it is protected)
  versus a QR pairing hand-off (the channel shows a code, the person confirms
  on a phone or browser that already holds a session).
- **Decision for this wave:** design only; no client code ships. Typing a
  PIN with a D-pad is slow but needs no second device and fits the existing
  PIN-guarded profile surface; QR pairing avoids on-TV typing but needs a
  pairing endpoint that the server does not register, so under the S280 route
  gate it cannot be called until the server adds it first.
- **Next step:** if the owner picks QR pairing, file the endpoint ask against
  phlix-server / phlix-contracts here as a WC-n entry; if the PIN-guarded
  switch is picked, no wire gap exists and the work is client-only.

## Design note DN-2 (phlix-roku-078): Books/OPDS on TV — DECIDED NO-GO, no code

- **Question:** the server ships an ebook surface and this client exposes none
  of it. Server-side it is two families (coords: phlix-server
  `src/Server/Http/Router.php` `books()`/`opds()`, `BookController.php`): the
  JSON `/api/v1/books*` set (list / detail / cover / read / download /
  progress) and the OPDS v1.2 catalogs (`/opds/v1.2...`, served as
  `application/atom+xml; profile=opds-catalog`, acquisition entries resolving
  to `application/epub+zip` files the server explicitly leaves to
  "client-side EPUB rendering"). The parity audit asks why the TV has no book
  grid and no reader.
- **Decision for this wave:** deliberate no-build, recorded here so the
  parity ledger is complete. Three grounds:
  1. *Ergometrics, not wire.* Long-form reading wants reflowed text at
     reading distance with fast, fluid paging. A TV seat plus a D-pad gives
     neither; paging an EPUB with discrete keypresses (no pointer, no touch,
     no text entry) is hostile UX on any server build, at any version.
  2. *The listening arm already ships.* Audio is the 10-foot-native form of
     the same content, and this client built that arm: `AudiobookScene` +
     `AudiobookPlayerScene` drive `/api/v1/audiobooks*` (grid, chapters,
     progress write-back). Library access for books-on-TV is satisfied
     through it; a page-form reader would compete with it for no user gain.
  3. *OPDS is outside the envelope law.* Every fetch in this client rides the
     JSON `{status, ok, data, error}` envelope (CHECK-26,
     `docs/api-envelope.md`). OPDS catalogs are Atom XML and acquisitions are
     EPUB containers, so adoption means a second, parallel XML+ZIP transport
     plus an on-device EPUB renderer — a reader app inside a video channel on
     512 MB devices.
- **Not a ticket:** unlike WC-1/WC-2 there is no missing server field to ask
  for — the server surface exists and is honestly unused by product choice.
  If the owner ever reverses the call (an image-first/comics reader would
  soften ground 1), the arm to wire is the JSON `/api/v1/books*` family, NOT
  OPDS; it already rides the standard envelope, is already carried by the
  vendored S280 route manifest, and the work is a client-only scene + ApiTask
  ops — no server or contracts change.

## Design note DN-3 (phlix-roku-076(b)): recommendation dismiss — server DELETE leg exists, TV ships no surface — DECIDED NO-GO, no code

- **Question:** the server registers `DELETE /api/v1/me/recommendations/{mediaItemId}` (vendored route manifest entry `"DELETE", "/api/v1/me/recommendations/{mediaItemId}"`) so a member can drop a single personalized recommendation for that item. This client carries only the GET leg (`ApiClient.getRecommendations` -> `/me/recommendations?limit=`, ApiTask op `getRecommendations`, rendered by `RecommendationsScene`); no TV surface calls the DELETE. The finding asks whether that is a TV parity divergence.
- **Decision for this wave:** deliberate no-build, recorded here so the parity ledger ends TRUE. First, a disk-verified correction to the finding's premise: the DELETE is not estate-orphaned — the console client (`phlix-console-client`) ships a dismiss (`RecommendationsScreen` -> `ApiClient::dismissRecommendation`), so the wire surface has a live consumer. The Roku omission is then a TV-ergonomics call, not a gap: a TV row is a single-action LabelList item (it opens the detail; there is no per-row side affordance to hang a removal on), and an accidental, user-visible-irreversible delete entered from the 10-foot remote is the worst possible failure mode for a personalized list the viewer cannot re-summon at will. Curation belongs on the typed/rich surfaces that already have it.
- **Not a ticket:** there is no missing server field, route or capability here — both legs exist and the GET is fully consumed. If the owner ever reverses the call, the arm to wire is a per-item action menu on `RecommendationsScene` rows plus one ApiTask op mirroring the GET-leg shape; no server or contracts change. Until then, phlix-roku-076(b) is bookkeeping: the TV's non-adoption is chosen, documented, and the ledger is honest.

## Design note DN-4 (phlix-roku-034): the music queue ships; background audio does not — DIVERGENCE, Roku focus law, no ticket

- **Question:** finding roku-034 asked for album play-through, append and
  shuffle — and noted that "playback stops the screen's audio when left",
  which the estate's other clients (ui/console queues, mobile background
  audio) do not suffer. The queue half is now shipped client-side
  (`source/lib/MusicQueue.brs` + the MusicScene/MusicAlbumScene wiring,
  S-roku-030): the tapped album seeds the sequence, the natural end
  ("finished" on the child player's `videoPlayer`) advances it, a MusicScene
  track tap appends into a live sequence, and Options (*) shuffles the
  not-yet-played tail. The audio-through half is NOT shipped and cannot be.
- **The platform law:** RokuOS tears down media focus with the scene — a
  `Video`/`Audio` node's output stops when its scene is removed or the
  channel loses foreground (home button, another app, the screensaver).
  Continuous background playback is reserved for the platform's audio-app
  posture (the `roAudioPlayer` + media-player surface), which this channel
  is not: Phlix is one SceneGraph video channel whose whole UI is scenes on
  the render thread, and `manifest` declares no audio-app posture (nor does
  the certification intent, docs/certification.md, contemplate one). There
  is no client-side trick that keeps a removed scene's `Video` node audible;
  the finding's own NOTE says so — audio-through is device-inherent.
- **What the queue does at the seam (the honest shape):** BACK on the
  player is a PAUSE, not a stop of the sequence — the queue (thread
  singleton, render thread only) survives the child scene's removal, and
  the next tap on a row the sequence carries resumes the tail from that
  row; a tap from outside it (or a spent sequence) seeds fresh. Leaving the
  channel kills the audio with it and the queue survives only as long as
  the thread — no persistence is claimed. The divergence users feel vs the
  estate is exactly this: the sequence is durable across scenes but not
  across focus loss, so "keep listening while browsing" works inside the
  music screens and nowhere else.
- **Not a ticket:** no server field, route or capability is missing —
  playback rides the existing item-playback law (`getItem` ->
  `getItemPlaybackInfo` -> PlayerScene) per row. Closing the gap for real
  would be a product-shape change (an audio-channel build or a companion
  audio surface), not a wire change; if the owner ever wants it, that build
  is the card, and this row is where the ledger says why the TV queue stops
  when the screen does.

## Design note DN-5 (phlix-roku-059 / S-roku-052): proactive re-sign of media URLs during long playback — CONFIRMED TTL, direct-play leg SHIPPED, HLS-lane residual DISCLOSED

- **Finding (Low):** URL re-sign existed only reactively (Video error ->
  transcode-fallback). A multi-hour item whose signed URL expires
  mid-playback stalled until that error leg recovered. The seat's NOTE
  gated the work on confirming the minted signed-URL TTL bound first
  ("unverifiable off-device"); the confirmation came from the SERVER side
  of the estate instead, which is verifiable on disk: phlix-server
  `src/Auth/SignedUrl.php` mints every media URL BOUNDED —
  `DEFAULT_TTL = 21600` s (6 h), `PHLIX_SIGNED_URL_TTL` env override —
  and the bound rides the wire itself as `?exp=<unix-seconds>`. The
  client therefore never hardcodes a guess: it reads the `exp` its own
  answer carries (`SignedUrlExpiry`, `source/lib/Utilities.brs`) and
  re-mints inside `SignedStreamRefreshMargin` (a quarter of the observed
  TTL, clamped [60, 900] s) of the bound.
- **Shipped (direct-play lane):** `PlayerScene` stamps the expiry at the
  content build, checks it on the position cadence (`MaybeRefreshSigned-
  Stream` — numeric early-outs, the clock consulted at most every 30 s,
  never at all when the wire carries no bound), and on due re-fetches
  `GET /media/{id}` (`MediaItemController` re-mints `stream_url` on every
  detail read) through a DEDICATED `resignTask` node (the conjoining law
  the transcodePollTask comment records). The swap rides the proven
  quality-switch machinery: `switchingQuality` guard armed before the
  content reassignment (S-roku-018), resume-seed + progress-baseline
  re-base (S-roku-27), the same MJ-19/MN-24/RT-092 admission gates the
  original build passed, and the S-roku-42 sidecar subtitle re-attach.
  A same-or-earlier `exp` (cached answer, server clock oddity) is NOT
  swapped — an extension must be an actual extension. Three consecutive
  degraded/uneconomic answers retire the leg silently for the item
  (`SignedStreamResignBudget`); the reactive error arm still owns
  recovery, so the pre-step law remains the floor, never worse.
- **Disclosed residual (HLS/transcode lane, not cured here):** the
  transcode lane's `master_url`/variant `playlist_url`s are signed per
  job (phlix-server `TranscodeController::signVariantUrls`), but the
  MEDIA PLAYLISTS are files on disk whose child segment/variant URIs are
  baked at generation time with their own expiries — a client re-fetch
  of the master cannot re-sign the children inside it. Curing that lane
  is server-side (playlist regeneration or segment-URI window signing),
  so the client files no blind workaround: the leg deliberately returns
  early once `m.transcodeAttempted` burns the lane flag, and the
  multi-hour-HLS case keeps the reactive recovery it always had. If the
  owner ever wants the HLS lane closed, the card is server-side and
  lands as an ADD-ONLY contract fact (a TTL/refresh hint on the
  playback-info response) this row can cite.
- **Device-unverifiable honesty (the NOTE's other half):** the cadence,
  the swap seam and the retirement budget ship headless-pinned
  (`tests/unit/PlayerSceneSignedResign.test.brs`, component door) and
  bsc-gated, but whether a given firmware re-opens a direct-play mp4
  gaplessly at the swapped URL is a hardware arm — the same class the
  quality-switch docs already declare. The worst case off the happy
  path is one re-buffer at the swap, minutes before a bound that would
  otherwise have stalled the item outright.

## Design note DN-6 (phlix-roku-069 / S-roku-060): Roku voice / Deep Leaps integration posture — ADOPTED 2026-12-28 (owner `go`); the launch leg already ships, the title-resolution leg is a named follow-up

- **Question:** finding phlix-roku-069 (Low) reported the platform's
  remote-first affordances unused — no `DeepLeaps` reference anywhere in
  `manifest`, `components/` or `source/` — so a viewer saying "Find Phlix…
  play <title>" on a Roku voice remote has nothing in this channel to land on.
  The seat framed it as an owner product decision on the GAP reel: adopt Deep
  Leaps / voice intents, or record the deferral with reasons.
- **Owner ruling (the dated basis for this row):** `go`, recorded 2026-12-28
  against `phlix-roku-client::S-roku-060` (owner note n22 of 2026-12-27: bulk
  go per the launcher recommendation, build-out preference). The posture is
  therefore ADOPTED, not deferred: voice / Deep Leaps is in scope for this
  channel.
- **Premise correction (disk-verified at this landing):** the finding's
  `grep DeepLeaps|voice = zero` is half stale. `DeepLeaps` is still nowhere on
  disk, but the voice-remote arms are already named in the code this lane
  read: the deep-link/voice/ECP reuse guard in `components/DetailScene.brs`
  (the `[S-roku-37 r3 fix]` comment above the live-scene `LoadItem` re-entry),
  and the play-on-OK path in `components/DetailScene.brs` (the
  `[S-roku-01 phlix-roku-001]` arm) that exists precisely because current
  voice remotes have no Play key — with the same admission in
  `components/PlayerScene.xml` / `PlayerScene.brs` that Streamliner-era voice
  remotes ship no crown keys, which is why S-roku-049 added a visible panel
  picker. What is genuinely absent is the platform registration
  and a TITLE-shaped intent, not the voice surface as a whole.
- **What already ships (why the funded work is smaller than the finding
  assumed):** the channel already speaks the deep-link parameter shape a
  voice/search launch arrives as. `manifest` declares
  `supports_input_launch=1` (its own comment carries the platform
  deep-linking reference), `source/main.brs` gates every inbound id through
  `ValidateDeepLinkContentId`, and `components/PhlixApp.brs` runs three lanes
  over that intake: the cold lane (params captured in `Init`,
  `ProcessDeepLink()` routing `action` `play` / `series` / `season` off the
  fetched item's media type), the warm lane (`warmDeepLinkSeq` →
  `OnWarmDeepLinkNotice` → `HandleWarmDeepLink`), and the unauthenticated
  consent-stash lane (S-roku-033). A launch that arrives WITH a `contentId`
  already routes to playback; no new handler is needed for it.
- **What the funded work is:** two halves, and only one of them is repo
  state. (1) *Client:* resolve an intent that arrives with a title instead of
  an id. The seam exists and is proven — `ApiClient.search()` →
  `GET /media?search=<q>` behind the ApiTask `search` op, which is what
  `SearchScene` already drives. (2) *Platform:* the Roku-side registration
  that lets voice and Roku Search offer this channel's content at all, plus
  whatever content metadata Roku asks for there. That is Developer Portal /
  store-listing state (see `docs/publishing.md`, `docs/certification.md`),
  unverifiable from any checkout, and no manifest key stands in for it.
- **Decision for this wave (S-roku-060, est 0):** posture only, docs only.
  This step ships zero code and zero manifest keys, exactly as its acceptance
  splits the work — a dated posture row here, and "if funded, deep-link
  handlers for 'play <title>' land as their own follow-up step". The ruling
  funds it, so the handlers go to that follow-up instead of riding in on a
  decision row. Shipping a `[DeepLeaps]`-shaped knob now would be the
  false-comfort manifest class CHECK 39 exists to convict, and CHECK 87 pins
  the manifest to documented keys: an unregistered knob reads as integration
  on a device and does nothing.
- **Follow-up card (to file, client half):** *voice 'play <title>'
  resolution.* Read the title-shaped params a voice/search launch delivers
  through the same cold/warm intake the id-shaped links use; resolve them via
  the existing `search` op; hand a single unambiguous hit to
  `ProcessDeepLink`'s `play` route; send a no-hit or multi-hit answer to the
  surfaces that already exist (`SearchScene` pre-filled with the spoken
  title, `ShowDeepLinkError()` when nothing usable came back) rather than
  guessing at an item. The S-roku-033 consent law carries over unchanged — an
  unauthenticated title intent parks for consent before it can touch
  playback, never auto-routes under a just-acquired session. The portal-side
  registration above gates the whole card: until Roku offers the channel, no
  client handler is reachable.
- **Not a ticket:** no server field, route or capability is missing. The
  search leg and the item-fetch leg the deep-link rail rides are already
  registered and consumed; phlix-roku-069 is a platform-registration gap plus
  one named client arm, and this row is where the ledger says which is which
  and when the call was made.
