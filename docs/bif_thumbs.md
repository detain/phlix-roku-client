# Trickplay Thumbnail Specification (BIF Format)

**For**: Phlix Media Server Development Team  
**Purpose**: Document the Roku trickplay (BIF scrub-thumbnail) contract: what the format is, what the server ships, and how the client consumes it  
**Last updated**: 2026-12-03 ([S-roku-12c currency sweep](#2026-12-03--s-roku-12c-full-currency-sweep-both-halves-landed) — see [Revision notes](#revision-notes) for the full history; body corrected in place, per this document's own practice)

---

## Overview

Roku's Video node supports **trickplay thumbnails** — a strip of preview images that appear during rewind/fast-forward scrubbing, giving users visual feedback of their position in the video. This is separate from and in addition to the standard seek bar.

Trickplay thumbnails on Roku require the **binary BIF (BIF Image Format)** format — a JPEG archive with a seek index — which is a different artefact from the sprite-sheet + JSON timeline pair the web scrubber uses. The server produces **both** (see [Current state](#current-state)).

---

## Current state (as of 2026-12-03)

| Component       | Status | Detail |
| --------------- | ------ | ------ |
| **Server — producer** | ✅ LIVE | The media-asset worker generates trickplay artefacts per item: the sprite sheet + `timeline.json`, plus the real binary BIF `thumbs.bif`, written best-effort by `BifWriter` after the sprite. Gated on the live `trickplay.enabled` admin setting (read at use-time via `getEffective()`). |
| **Server — byte routes** | ✅ LIVE | `/trickplay/{jobId}/sprite.jpg`, `/trickplay/{jobId}/timeline.json`, `/trickplay/{jobId}/thumbs.bif` — streamed from disk with ETag/`If-None-Match` → 304 support, behind `SignedUrlMiddleware` since S-http-03 (a sprite sheet is a frame-accurate copy of the title; the BIF is a downsampled copy of the whole thing). |
| **Server — advertiser** | ✅ LIVE | `GET /api/v1/media/{id}/trickplay` → `MediaItemController::getTrickplay` returns `{sprite_url, timeline_url, trickplay_bif_url?}` with **every URL individually minted** (`SignedUrl::fromEnv()->mint(...)`, bound to the profile that passed the item's parental cap). `trickplay_bif_url` is present **only when the `.bif` exists on disk and is non-empty** (`TrickplayController::hasBif()`) — absent, never null, when there is no BIF. |
| **Roku client** | ✅ WIRED — REAL FETCH | Since S-roku-12 (`7bf50e5`): `PlayerScene` dispatches the `getTrickplay` op on a dedicated `ApiTask` node at playback start and applies the signed `trickplay_bif_url` to `Video.bifDisplay`; absent key / failed envelope is a tolerated no-op. See [Client integration](#client-integration). |

End-to-end trickplay therefore works whenever the item's `.bif` exists: the server only advertises what it can serve, and the client only applies what the server advertises. The one thing **no server response carries** is `trickplay_bif_url` inside a **playback-info** payload — the read is its own route (see [Client integration](#client-integration) for why that matters).

### What the Server Provides

The metadata call:

```
GET /api/v1/media/{id}/trickplay          → MediaItemController::getTrickplay
Response: {
  "sprite_url": "<signed URL or null>",
  "timeline_url": "<signed URL or null>",
  "trickplay_bif_url": "<signed URL>"      ← present ONLY when thumbs.bif exists
}
```

Notes, all verified against the shipped controller:

- ⚠️ The `/v1`. Every Phlix media route is under `/api/v1`; the tuple this repo's route gate
  pins is `["GET", "/api/v1/media/{id}/trickplay"]`
  (`tests/fixtures/server-route-manifest.json:755`).
- A missing sprite/timeline pair is an **empty success** (`null` fields, not a 404) so the UI
  can handle "not generated yet" without error logging. But when only one of the two DB columns
  is set, both are reported `null` — the pair is resolved together.
- The BIF field is resolved **separately** from the pair: an item can have one without the
  other (the BIF write is best-effort and runs after the sprite).
- 400 on an empty id; 404 on unknown item — and also 404 on an **identified** request over the
  item's effective parental cap (the artefacts are copies of the media, so the refusal is
  byte-identical to `show()`'s; since S-http-03 the route is `AuthMiddleware`-gated, so an
  anonymous request 401s before the handler).

The artefact layout (tuning values are **code constants with one owner each**, deliberately not
config keys — a change must be deliberate and say so in its commit; `FfmpegRunner`'s are private
and cited by name here, which is how they read from outside the class):

- `sprite.jpg` — a **grid** (not a horizontal strip): `TrickplayArtefacts::SPRITE_COUNT` = 60
  thumbnails, `FfmpegRunner::TRICKPLAY_SPRITE_COLUMNS` = 6 columns, tiles 160×90
  (`TRICKPLAY_THUMB_WIDTH`/`TRICKPLAY_THUMB_HEIGHT`, margin 2, padding 1).
- `timeline.json` — maps timestamps to positions in the sprite image.
- `thumbs.bif` — the Roku BIF archive (`BifWriter::FILENAME`; the name is **aliased**, not
  re-spelled, between producer and server, so they cannot drift). One frame per
  `TrickplayArtefacts::BIF_TARGET_INTERVAL_SECONDS` (10 s), frame width
  `BIF_FRAME_WIDTH` (320 px), capped at `BIF_MAX_FRAMES` (600); an unknown runtime falls back
  to the sprite count. A sidecar `thumbs.gen` records the generation.

> **The historical "server disagrees with itself" is resolved.** An earlier draft recorded a
> contradiction between `MediaAssetGenerationJob`'s 60-thumbnail grid and `config/trickplay.php`
> declaring an 8×4 grid with its own interval/thumb keys. The 8×4 figures belonged to the **dead
> older producer** (`TrickplayGenerator` + `TrickplayConfig`); S275 deleted that whole path,
> including the config keys that only described it. `config/trickplay.php` now carries exactly
> two keys — `enabled` (the shipped default the `trickplay.enabled` admin setting resolves
> against) and `base_url` — and `TrickplayConfigDocumentationTest` pins every constant named
> above.

### The historical blocker, closed: the producer is no longer unreachable

This section used to document a 🚨 blocker: the server had **two** trickplay implementations,
and the one the routes implied — `TrickplayGenerator`, reachable only through
`StreamManager::setTrickplay()` — had **no callers**, so the generator never ran and its routes
served files nothing wrote.

Server plan step **S275** (`4c931f34`, 2026-08-08) closed it by **deleting the dead path**:
`StreamManager::generateTrickplay()`/`setTrickplay()`, the generator, and the
`/trickplay/{jobId}/index.xml` + `thumb-{index}.jpg` routes were removed — the deletion is
recorded in the surviving server code's own comments (the `TrickplayController` class docblock,
`MediaAssetGenerationJob::generateTrickplaySprites()`'s "This is the ONLY trickplay
implementation" note, and `TrickplayEnabledGateTest`'s header, which quotes the original
no-callers finding as history). A full media-asset run under pcov never even autoloaded the old
class. The live path — reached from `MediaAssetWorker` — now writes `sprite.jpg`,
`timeline.json` **and** `thumbs.bif`, and the byte routes serve exactly the three files the
worker produces. `trickplay.enabled` became a real toggle (it previously had no reader at all —
an operator had set it to 0 and sprites kept being generated).

### What Roku Requires

Roku's `Video` node has a `bifDisplay` field that accepts a **BIF file URL**. The BIF file is a binary format with a specific header structure.

**Roku expects**: A remote URL (or `pkg://` local path) to a `.bif` file that gets downloaded to the device.

**The `Video` node field**: `m.videoPlayer.bifDisplay = "<signed /trickplay/…/thumbs.bif URL>"` — a **verbatim** use of whatever URL the advertiser minted; the client must not rebuild or re-path a signed URL (the suffix-after-query class breaks both the route regex and the HMAC).

---

## BIF File Format

BIF is a 64-byte header, followed by an **index**, followed by concatenated **JPEG** images. All
integers are little-endian `uint32`.

```
Header (64 bytes)
  [8 bytes]   Magic: 0x89 'B' 'I' 'F' 0x0d 0x0a 0x1a 0x0a
  [4 bytes]   Version
  [4 bytes]   Number of images (N)
  [4 bytes]   Timestamp multiplier — milliseconds per timestamp unit
  [44 bytes]  Reserved (zero)

Index ((N + 1) × 8 bytes)
  [4 bytes]   Timestamp (in multiplier units)
  [4 bytes]   Absolute byte offset of that image from the start of the file
  … one pair per image, then a final terminating entry:
  [4 bytes]   0xFFFFFFFF
  [4 bytes]   End-of-file offset
  (the server's own writer describes this terminator as "last byte of data + 1")

Image data
  JPEG files, concatenated, each at the offset its index entry declares.
```

🔴 **Three things an earlier draft of this document got wrong**, kept here because getting any of
them wrong produces a file Roku *silently ignores* — and per "Client integration" below, a bad BIF
and no BIF look identical on the device:

- The magic is **8 bytes**, not the 4-byte `0x42494600`.
- The header is **64 bytes**, not 32 — and it does **not** carry frame width/height. Dimensions are
  whatever the embedded JPEGs are.
- The frames are **JPEG images**, not raw `width × height × 3` RGB. There is also an **index**
  between the header and the data; without it Roku cannot seek to a frame.

The layout above is what the server's producer emits today: `BifWriter` carries the identical
header/index/terminator diagram in its class docblock and writes 64-byte headers with an
`8 * (N + 1)` index of absolute offsets.

**Total file size**: 64 + 8 × (N + 1) + the sum of the JPEG sizes.

### Example BIF Generation (Python)

The offsets are the whole difficulty: each index entry holds an **absolute** offset, so the index
must be sized before any image is written. Compute the data start as
`64 + 8 × (N + 1)` and accumulate from there.

```python
import struct

BIF_MAGIC = b'\x89BIF\x0d\x0a\x1a\x0a'   # 8 bytes
HEADER_LEN = 64
INDEX_ENTRY = 8

def create_bif(jpeg_blobs, interval_ms, output_path, version=0):
    """
    jpeg_blobs:  list of encoded JPEG byte strings, in playback order.
                 NOT PIL images and NOT raw RGB — BIF embeds JPEG files verbatim.
    interval_ms: milliseconds represented by one timestamp unit.
    """
    n = len(jpeg_blobs)

    # Every offset is absolute, so the index must be laid out before the data.
    data_start = HEADER_LEN + INDEX_ENTRY * (n + 1)

    index, offset = bytearray(), data_start
    for i, blob in enumerate(jpeg_blobs):
        index += struct.pack('<II', i, offset)   # (timestamp unit, absolute offset)
        offset += len(blob)
    # Terminator: sentinel timestamp + end-of-file offset.
    index += struct.pack('<II', 0xFFFFFFFF, offset)

    with open(output_path, 'wb') as f:
        f.write(BIF_MAGIC)
        f.write(struct.pack('<I', version))
        f.write(struct.pack('<I', n))
        f.write(struct.pack('<I', interval_ms))
        f.write(b'\x00' * 44)                    # reserved → 64-byte header
        f.write(index)
        for blob in jpeg_blobs:
            f.write(blob)
```

Timestamps here are index units multiplied by `interval_ms`. If frames are not evenly spaced, write
the real unit value per frame instead of `i`.

Generating the JPEGs with ffmpeg — note these are **separate files**, one per frame, not a grid:

```bash
# One frame every 10s at 320px width — matching the server's BIF tuning
# (TrickplayArtefacts::BIF_TARGET_INTERVAL_SECONDS / BIF_FRAME_WIDTH).
ffmpeg -i input.mkv -vf "fps=1/10,scale=320:-1" -q:v 4 frames/bif_%05d.jpg
# then feed sorted(frames/*.jpg) to create_bif(..., interval_ms=10000)
```

⚠️ This recipe is a **format** illustration — the server's real BIF comes off the media-asset
job's own ffmpeg pass, not this script. If anything reuses the **grid** sprite instead, the tiles
must be cut back out into individual JPEGs first — a grid cannot be embedded as BIF frames.

---

## Server side (as shipped) — the old "Changes Required" list, resolved

The three options this document used to propose (on-demand generation / pre-generate-and-cache /
convert-on-ingest) are history; what actually shipped is the pre-generate-and-cache shape
**without** the proposed endpoint:

- **Generation**: during the media-asset job, beside the sprite — `BifWriter` writes
  `thumbs.bif` under the item's trickplay directory (serving dir derived from
  `config/ffmpeg.php`'s `transcode_dir`, the tree the producer actually writes under).
  The old on-demand option stayed correctly demoted: phlix-server is a resident Workerman
  worker, and an in-request ffmpeg pass would block the event loop.
- **Storage path**: per-item under the trickplay job dir, served as
  `/trickplay/{jobId}/thumbs.bif` — **not** the `/storage/trickplay/{id}/trickplay.bif` shape
  this document once sketched, and **not** `/api/v1/media/{id}/trickplay.bif`: that endpoint
  was proposed here and never existed. The advertised URL is the byte route above, minted
  per-artefact by `getTrickplay`. Clients must read it from the response, never derive it.
- **Serving**: streamed from disk (never buffered into worker memory), ETag (inode+size+mtime+
  ctime hash) + `Last-Modified`, 304 on match, `Cache-Control: public, max-age=86400`.
- **Advertising discipline**: the key ships **only when the artifact is present on disk**
  (`hasBif`: exists, containment-checked, non-empty) — the exact "include it only when present"
  requirement this document used to file against the server, now enforced by the server's own
  comment: "Publishing a URL the server will answer with a 404 is the defect S261 and the MCP
  `available_scopes` list both shipped."

## Client integration

✅ **Fully wired since S-roku-12** (`7bf50e5` + review cure `6c16350`; DetailScene's stale
"server gap" note killed by S-roku-12b `b11c279`). The path, measured in this repo at
`b11c279`:

1. **Dispatch** — `PlayerScene.Init` creates a **dedicated** `ApiTask` node
   (`m.trickplayTask`, observed on `response`, paired `UnObserveField` in the `ClosePlayer`
   teardown). At playback start `Show()` clears `m.videoPlayer.bifDisplay = ""` — so a scene
   instance showing a second item never scrubs against the previous item's strip — then
   `RequestTrickplay()` fires `{ op: "getTrickplay", itemId: m.itemId }` **before**
   `control = "play"`, so the URL is usually in place by the first scrub. Skip-if-busy per the
   CHECK-11 doctrine: scenes never call the `ApiClient` transport directly (task-threading law
   M-ROKU-55); the op goes through the task thread.
2. **Transport** — `ApiClient.getTrickplay(itemId)` → `GET /media/{id}/trickplay` (the
   transport prepends `/api/v1`; `ApiTask` applies the envelope — `ApplyEnvelope`).
3. **Apply** — `OnTrickplayResponse` requires, in order: a valid AA response, `resp.op =
   "getTrickplay"` (belt to the dedicated-node law), `resp.ok`, AA `resp.data`, the literal key
   `trickplay_bif_url` present (`DoesExist`), and a non-empty **String** after `TextOrEmpty`
   (the value crosses a JSON parse and boxes as `roString` — the type-gate kills the boxed-String
   silent-abort class). Only then `m.videoPlayer.bifDisplay = url` — **verbatim**, signed URL
   included.
4. **Tolerance is a law** — 404/400, a failed envelope, a foreign op, a non-String value, and
   above all the **absent key** (no `.bif` on disk — the server omits, never nulls) are all
   silent no-ops: scrubbing runs without thumbnails, no crash, no error. Keep this permanently:
   a freshly-added item has no BIF until its asset job has run, so absence is a normal steady
   state, not a transitional one.

All of the above is pinned by the `PlayerSceneTrickplay` suite
(`tests/unit/PlayerSceneTrickplay.test.brs`, 8 legs — dispatch shape, apply byte-exact,
hostile non-String refusal, and the remaining no-op arms), registered via the PlayerScene door in
`tests/scripts/run-headless-unit.mjs`, whose completion-trailer law is opt-OUT
(S-roku-037 / finding roku-042): every executed leg of every allowed suite must
reach its `Name passed` sentinel unless its suite carries a documented
exemption, so this suite's 8 trailers are enforced by default.

> **Why a separate route and not the playback-info payload?** The old wiring read
> `m.playbackInfo.trickplay_bif_url` — a key **no** playback-info response ever carried, so the
> block was theater that could never fire on any device. The server answer lives on its own
> route; the client fetches the route. Do not "restore" a playback-info read.

⚠️ **`bsc` will not catch a misspelled `bifDisplay`.** Per this repo's own quality-gates note
(CLAUDE.md "Automated Quality Gates" preamble: bsc validates syntax, XML/component pairing and
declared type signatures — but **not** whether a field exists on the declared node type), a typo
produces silence — indistinguishable
from a missing BIF *and* from a malformed one. Verify on a device.

### Historical note (the superseded `grep` list)

The pre-S-roku-12 revision of this section carried a `grep`-measured re-add list ("request
trickplay data during playback initialisation — **half-done**", "no server response ever carries
the key"). Every item on it has since shipped — the request is the `getTrickplay` dispatch, the
assignment is `OnTrickplayResponse`, and tolerance was re-pinned as law. Its "4 matches" `grep`
figure and its `fb296b7` R6.10-block description describe the pre-S-roku-12 tree and are kept
only in [Revision notes](#revision-notes) as dated history. `PlayerScene.brs` still carries the
P2-S5-era comment block (around the `Show()` args region) describing the *original removal* of
the write-only `m.trickplay` plumbing; that is accurate history, not a stale claim — the
write-only plumbing stayed removed, and the wiring above is the real thing that replaced the
theater around it.

---

## Device verification

**Could not verify here: visual scrubbing on a device.** The end-to-end behavior — thumbnails
actually painting during rewind/fast-forward on a physical Roku — is the device-only leg (cert
trickplay rows move from theater-grade to verified only by a device pass). What this repo can and
does prove without hardware is the **contract**: the dispatched request tuple against the vendored
route manifest, the response-handling decision table, and every no-op arm.

---

## Timeline

Both halves have landed:

1. **Server** — S275 (2026-08-08) deleted the dead producer and shipped the real BIF writer;
   S-http-03 signed and gated the byte routes; `getTrickplay` advertises `trickplay_bif_url`
   against the file system, minted per artefact.
2. **Roku client (this repo)** — S-roku-12/12b wired the real fetch and killed the stale
   playback-info theater and the stale "server gap" comment.

Trickplay thumbnails appear on device for any item whose `thumbs.bif` exists. The remaining
verification is device-side, not code-side.

---

## References

- [Roku Developer Documentation — Trickplay Thumbnails](https://developer.roku.com/dev/docs/media-playback-nodes)
- [Roku BIF Format Specification](https://developer.roku.com/dev/docs/mjpeg-bif)

---

## Revision notes

**2026-08-07 — revised after a server-side review** against `phlix-server` (`0ce70c02`+) and this repo
(`aaf7cfc`), carried out while filing the server work as plan step **S275**. The request and its intent
were right; five factual claims were not, and have been corrected **in place** above rather than
annotated at the end:

| # | Was | Now |
|---|---|---|
| 1 | BIF = 4-byte magic `0x42494600`, 32-byte header, raw RGB frames | 8-byte magic, 64-byte header, `(timestamp, offset)` index terminated by `0xFFFFFFFF`, **JPEG** images. The old spec would produce a file Roku silently ignores — and the doc contradicted itself, since its own ffmpeg line piped `-c:v mjpeg`. |
| 2 | "Client integration (Already Done)"; "no client code changes needed" | **Not wired.** `bifDisplay` has zero matches in this repo; P2-S5 deliberately *removed* the plumbing. Client work is required and is tracked here. |
| 3 | `GET /api/media/{id}/trickplay` | `GET /api/v1/media/{id}/trickplay` |
| 4 | `sprite.jpg` is a horizontally-stitched strip | It is a **grid** — and the server disagrees with itself about its size (`10×6 = 60` in code vs `8×4 = 32` in `config/trickplay.php`). |
| 5 | Current state = sprite + timeline only | Also an entire `src/Media/Streaming/Trickplay/` subsystem and three registered routes, one called "BIF index XML" in-code. |

Plus one finding not visible from this repo: **`StreamManager::setTrickplay()` has no callers**
(`TrickplayEnabledGateTest.php:29`), so the generator never runs and those routes serve files nothing
writes. That is the actual blocker, and it is why "Server Changes Required" now opens with step 0.

Option A (on-demand generation) was demoted from "recommended" because phlix-server is a resident
Workerman worker and an in-request ffmpeg pass would block the event loop.

**2026-11-09 — client-half supersession (RT-012, w08L3).** The 2026-08-07 row-2 correction ("Not
wired") was true on its date and is kept verbatim as history, but the R6.10 wave (commit `fb296b7`)
has since landed the client half: `bifDisplay` now has real uses in the R6.10 block of `PlayerScene.brs`, not
zero matches. The status table, the integration section, and the timeline above were re-derived from
`grep` at `b6c20b2`. End-to-end trickplay remains invisible on the device for a single reason: the
server producer is still dead (step 0) and no response carries `trickplay_bif_url`.

**2026-12-03 — S-roku-12c full currency sweep; both halves landed (body corrected in place).**
Part 3/3 of split step S-roku-12 (phlix-roku-013). What moved since the 2026-11-09 note, and what
that note got wrong:

- **Client**: the R6.10 `playbackInfo.trickplay_bif_url` block was itself theater — a key no
  playback-info response ever carried. S-roku-12 (`7bf50e5`, cure `6c16350`) replaced it with the
  real `getTrickplay` ApiTask dispatch against `GET /media/{id}/trickplay`, applying the signed
  `trickplay_bif_url` verbatim; S-roku-12b (`b11c279`) killed DetailScene's stale "server gap"
  note. The integration section was re-derived from the shipped code at `b11c279`.
- **Server**: the note's "server producer is still dead" was **false-to-code on its own date** —
  it carried the 2026-08-07 state, but S275 had closed the producer on **2026-08-08**
  (`4c931f34`, before the re-sweep): the dead path was deleted, `BifWriter` writes real
  `thumbs.bif` from the live worker path, and `getTrickplay` advertises `trickplay_bif_url`
  (absent-unless-on-disk, minted per-artefact behind signed-URL gating since S-http-03). The
  2026-11-09 re-sweep re-derived the client-side greps but never re-checked the server-side
  claims it restated — the exact stale-prose class this doc family exists to kill. Verified
  today against `phlix-server` `b509dd7a` and this repo's vendored route manifest.
- **In place**: header purpose/stamp, the current-state table, the artefact-layout facts
  (grid columns, BIF interval/width/cap as owner-pinned constants; the config self-disagreement
  resolved by S275's key deletion), the proposed-but-never-shipped `/api/v1/media/{id}/trickplay.bif`
  retired with an explicit "never existed" note, and a device-verification section recording the
  one leg this repo cannot prove. CHECK-69's canonical citations
  (`media-playback-nodes`, `mjpeg-bif`) are untouched. Earlier revision entries stay verbatim —
  dated history, per the house rule.
