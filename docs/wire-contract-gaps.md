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
     JSON `{status, ok, data, error}` envelope (CHECK 26,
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
