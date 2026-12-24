# Channel Art Image Generation Guide

**For**: Art Team / Brand Team  
**Purpose**: Provide correct specifications for all Roku channel art assets  
**Last updated**: 2026-12-23 (S-roku-045 self-contradiction adjudication — see "Correction entries" at the foot)

---

## ⚠️ R6.2 — Required for Roku Store Certification

The manifest-declared images in this guide (`icon-focus-hd`, `icon-focus-fhd`, `icon-side-hd`, `splash-sd/hd/fhd`) are **required for Roku Store certification**; `icon-focus-sd.png` is retired and `placeholder.png` is a runtime fallback, not a store requirement. Incorrect dimensions are a **submission blocker** — the Roku Developer Relations team will reject the channel package if any art asset is off by even 1 pixel.

> **MN-21 correction (per the shipped `manifest` note):** the `*_sd` icon family is **retired** —
> `mm_icon_focus_sd` is a CHECK-87-banned legacy key and the manifest declares no `*_sd` icon
> (focus_sd was retired rather than side_sd minted, so the declared icon family stays symmetric
> under the hd-only design plane). `icon-focus-sd.png` therefore appears below as a **legacy**
> asset, not a certification requirement (the file still ships inside `images/` as dead weight
> until pruned). The remaining required-key gap was **`mm_icon_focus_fhd`** (540×405); it was
> **CLOSED 2026-12-03 by S-roku-11** — the key is declared in the manifest and the generated
> asset ships (`docs/certification.md` rows 1.5/3.6). The declared icon set today is therefore
> `mm_icon_focus_hd` + `mm_icon_focus_fhd` + `mm_icon_side_hd` — this block's original
> "declares only `mm_icon_focus_hd` and `mm_icon_side_hd`" wording was true when MN-21 was
> annotated (2026-11-09, `1623850`) and went stale the day S-roku-11 minted the FHD key; it is
> corrected in place here, and the forward-correction entry at the foot names the rotation.

Current status — **all assets regenerated 2026-08-07, every dimension now matches spec; `mm_icon_focus_fhd` gap closed 2026-12-03 (S-roku-11)**:
- ✅ `icon-focus-hd.png` — 290×218 px — **CORRECT** (was 540×405)
- ✅ `icon-focus-fhd.png` — 540×405 px — **SHIPPED** (S-roku-11): the required `mm_icon_focus_fhd` asset, same lockup as the HD icon
- ⚪ `icon-focus-sd.png` — 246×140 px — **RETIRED** (MN-21): dimensions were corrected (was 214×144), but the manifest no longer declares any `*_sd` icon — legacy asset only
- ✅ `icon-side-hd.png` — 176×110 px — **CORRECT** (was 175×29)
- ✅ `splash-sd.png` — 720×480 px — **CORRECT** (was 960×540)
- ✅ `splash-hd.png` — 1280×720 px — **CORRECT**
- ✅ `splash-fhd.png` — 1920×1080 px — **CORRECT** (added to manifest 2026-08-07)
- ✅ `placeholder.png` — 280×380 px — **CORRECT**

No *dimension* blockers remain for Roku Store submission, and the one structural cert item that
survived the regeneration — the missing `mm_icon_focus_fhd` key — closed with S-roku-11
(`docs/certification.md` §1.5 is now PASS). The residual cert risk is designer-commissioned
art quality, not manifest structure.

> ⚠️ **Worth a second look before submitting:** the *previous* `icon-focus-hd.png` was
> 540×405, which is exactly Roku's **Channel Poster (HD)** size. If 540×405 was in fact the
> intended asset and this guide's 290×218 is the legacy `mm_icon_focus_hd` figure, confirm
> against current Roku Developer docs before submission — this repo now follows the numbers
> written in this guide. **Resolved (S-roku-11, 2026-12-03):** the live channel-manifest docs
> confirm 540×405 as `mm_icon_focus_fhd` — a separate required asset, not a correction to the
> HD one — so 290×218 stands for `mm_icon_focus_hd` and the FHD focus icon now ships beside it.

---


## Overview

The Phlix Roku channel requires correctly-sized artwork in 3 categories (app icons, splash screens, placeholder). All images must be PNG format with no alpha transparency issues on any background.

---

## Required Images

### 1. App Icons (Focus/Hover State)

These icons appear when the user navigates to the channel on the Roku home screen and hovers over it.

| File                  | Required Dimensions | Notes                                |
| --------------------- | ------------------- | ------------------------------------ |
| `icon-focus-hd.png`  | **290 × 218 px**    | HDTV (1280×720) home screen icon     |
| `icon-focus-fhd.png` | **540 × 405 px**    | Required FHD (1920×1080) home screen icon (`mm_icon_focus_fhd`) — shipped by S-roku-11 |
| `icon-focus-sd.png`  | 246 × 140 px        | **RETIRED** (MN-21) — not declared in the manifest; legacy SDTV icon, kept for reference only |
| `icon-side-hd.png`   | **176 × 110 px**    | Side panel / Leanback player icon    |

**Design notes**:
- Must be readable at small sizes
- Opaque background (Roku applies rounded corners + drop shadow automatically)
- Leave ~10px padding inside the bounds
- Use the channel's primary color scheme and logo

---

### 2. Splash Screens (Launch Screens)

These appear during channel startup while the app initializes.

| File                  | Required Dimensions | Notes                                      |
| --------------------- | ------------------- | ------------------------------------------ |
| `splash-sd.png`       | **720 × 480 px**    | SD launch screen                           |
| `splash-hd.png`       | **1280 × 720 px**   | HD launch screen                           |
| `splash-fhd.png`      | **1920 × 1080 px**  | Full HD launch screen (declared in manifest)     |

**Design notes**:
- Solid or gradient background (`#1a1a2e` dark blue-black recommended as brand color)
- Centered logo or app name
- Must NOT contain animated elements
- `splash_min_time=2000` in manifest means display for at least 2 seconds
- Keep text minimal — users stare at this during load

---

### 3. Placeholder / Missing Art

Used when real artwork hasn't loaded or isn't available.

| File               | Required Dimensions | Notes                                 |
| ------------------ | ------------------- | ------------------------------------- |
| `placeholder.png`  | Any reasonable size | Currently: 280 × 380 px (5:7 portrait ratio) |

**Design notes**:
- Simple branded placeholder with channel logo or icon
- Should look intentional, not broken

---

## Current State (as of 2026-12-03: 2026-08-07 regeneration + S-roku-11 `mm_icon_focus_fhd` closure)

Every asset was regenerated on 2026-08-07 from a single design system, so the icon set and
the splash set now share one lockup:

| File                  | Size           | Status |
| --------------------- | -------------- | ------ |
| `icon-focus-hd.png`   | 290 × 218 px   | ✅ OK  |
| `icon-focus-fhd.png`  | 540 × 405 px   | ✅ OK — added 2026-12-03 (S-roku-11), required by `mm_icon_focus_fhd` |
| `icon-focus-sd.png`   | 246 × 140 px   | ⚪ Retired (MN-21) — not declared |
| `icon-side-hd.png`    | 176 × 110 px   | ✅ OK  |
| `splash-sd.png`       | 720 × 480 px   | ✅ OK  |
| `splash-hd.png`       | 1280 × 720 px  | ✅ OK  |
| `splash-fhd.png`      | 1920 × 1080 px | ✅ OK  |
| `placeholder.png`     | 280 × 380 px   | ✅ OK  |

`splash-hd.png`, `splash-fhd.png`, and `placeholder.png` already had correct dimensions but
were regenerated anyway: the previous files were featureless noise with no logo, so leaving
them would have shipped a splash set that changed appearance between resolutions.

---

## The brand lockup

There was no logo asset in the repo, so the mark is derived from the colors already used in
`components/*.xml`:

- **Mark** — a disc with a `#ff6b35 → #ffd700` diagonal gradient and a white rounded-corner
  play triangle, optically centered (nudged right of true center).
- **Wordmark** — "PHLIX" in Lato Black, white, ~9% letterspacing.
- **Lockup** — mark above wordmark, centered. The same lockup scales across all seven assets.
- **Ground** — `#1a1a2e → #0d0d1a`, with a warm radial glow behind the mark and a light grain
  pass that prevents gradient banding on 8-bit TV panels.

### Icon backgrounds are opaque, not transparent

The live law is one narrative: icons ship **opaque**. The app-icons "Design notes" above read
"Opaque background (Roku applies rounded corners + drop shadow automatically)" — the bullet
originally called for a transparent background and this section existed to override it; ROK-S21
(`346babe`, 2026-11-12) rotated the bullet to match the shipped art, so the override no longer
points at a dead referent. The reason stands: Roku composites home-screen icons as solid tiles — a
transparent icon shows the user's wallpaper through it, and the guide's own Overview asks for
"no alpha transparency issues on any background". Opaque also satisfies "must work on both
light and dark Roku themes" without a second art pass. Rounded corners and drop shadows are
**not** baked in, per the design notes — Roku still applies those.

---

## Regeneration

All eight assets are produced by one script, checked in at `tools/gen_channel_art.py`:

```sh
python3 tools/gen_channel_art.py     # requires Pillow + numpy; writes to images/
```

**Output location**: `/home/sites/phlix/phlix-roku-client/images/`

**After regeneration**: verify with `file images/*.png` that dimensions match the table above.

---

## Notes for Designers

- Roku automatically applies rounded corners and a subtle drop shadow to icons — do NOT include these in the artwork
- All icons should work on both light and dark Roku themes
- The Phlix brand color is `#1a1a2e` (dark blue-black) for backgrounds
- PNG-24 preferred for icons with gradients or complex shading
- PNG-8 acceptable for simple solid-color splash screens

---

## Correction entries

Dated history — entries stay verbatim once written; a later entry corrects forward, it never
rewrites an earlier one.

**2026-12-23 — S-roku-045 self-contradiction adjudication (finding roku-052).** This doc carried
two mutually exclusive claims about the same artifacts; git history adjudicates both.

- **The live MN block is MN-21, and its retirement law stands.** MN-21 (review roku__crossfe,
  annotated into this doc at `1623850` on 2026-11-09, shipped in the `manifest` comment block)
  retired the `*_sd` icon family: `mm_icon_focus_sd` is a CHECK-87-banned key (`BANNED` tuple in
  `scripts/verify-runtime.sh`) and re-shipping it reddens the gate. The contradiction was not the
  retirement — it was this block's stale scope clause "the manifest declares **only**
  `mm_icon_focus_hd` and `mm_icon_side_hd`", true at annotation and falsified by S-roku-11
  (`e90d16f`, 2026-12-03), which declared `mm_icon_focus_fhd` beside them while explicitly
  leaving the `*_sd` family retired. The MN-21 block now states the declared icon set as
  focus_hd + focus_fhd + side_hd and names its own stale wording; the same block's "MN-21 stays
  history" is the manifest's own ruling (its S-roku-11 comment). No second MN block competes:
  the other MN numbers in this repo's docs (MN-24, MN-26, …) are unrelated findings.
- **The "Design notes" transparent-icon referent is dead; opaque is the single narrative.** The
  "Icon backgrounds are opaque, not transparent" section opened by pointing **below** at
  "Design notes" that "call for transparent icon backgrounds" (written at `326eb0d`, 2026-08-07,
  when the app-icons bullet did read "Transparent background"). ROK-S21 (`346babe`, 2026-11-12)
  rotated that bullet to "Opaque background" but left the override pointing at the pre-rotation
  wording — so the doc asserted both that the notes demand transparency and that they never did.
  The section now recites the live bullet and keeps the rotation as dated history; every
  transparency reason (solid-tile compositing, wallpaper bleed, the Overview's alpha clause,
  light/dark theme parity) survives verbatim inside it.
- **Not touched:** the shipped `images/icon-focus-sd.png` (32,586 B, still on disk as MN-21's
  "dead weight until pruned" — pruning it is a separate owner call, not a doc cure), the
  CHECK-87 manifest law, and `tools/gen_channel_art.py` (still mints the legacy SD asset, which
  is consistent with the file shipping as reference-only).
