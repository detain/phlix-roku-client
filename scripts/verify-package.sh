#!/usr/bin/env bash
# scripts/verify-package.sh — Sideload artifact layout gate (C08; review
# evidence roku__crossfe C1 + roku__devops C1).
#
# The law: `make package` must produce an archive Roku's Development
# Application Installer can actually install. Roku requires the channel
# manifest at the ARCHIVE ROOT ("The root level of all Roku apps must contain
# a `manifest` file" — developer.roku.com/dev/docs/channel-manifest; the
# failure symptom is documented across forum threads 198/3225/9582/10222:
# "Install Failure: No manifest. Invalid package.").
#
# WHY THIS EXISTS: since 88f5865 (R8.8 version-single-sourcing) the recipe
# zipped `$(MANIFEST_OUT)` = build/manifest with `zip -r`, storing the
# manifest NESTED under build/ with no root entry — every packaged channel
# was structurally uninstallable, and no gate ever opened the zip: the CI
# packaging job asserted only file EXISTENCE (if-no-files-found), never
# layout. Local devs never noticed because `make install` posts a separate
# raw `-F manifest=@manifest` field that papers over the broken archive.
#
# What this script asserts (each leg is the counter-leg of a real past defect;
# zero-inspection vacuous pass is forbidden — validate-xml 1678b40 doctrine):
#   1. the zip exists and opens at all;
#   2. its member listing is NON-EMPTY (a structurally empty archive proves
#      nothing yet would "pass" a naive grep);
#   3. EXACTLY ONE root-level `manifest` entry (positive law — and ambiguity
#      is also red);
#   4. ZERO `build/` entries (the negative leg — the exact OLD defect shape;
#      build output must never ship);
#   5. every required source tree — source/ components/ images/ locale/ —
#      carries at least one FILE entry at root position (dropping a tree,
#      e.g. locale/, ships a channel with no catalogs: same structural
#      class as the missing manifest);
#   6. the shipped root manifest parses as a manifest: title= is present and
#      the three R8.8 version keys major_version= minor_version= build_version=
#      carry NUMERIC stamps (RT-007: guards both a stray empty/garbage file
#      at root and an empty $(shell) derivation that left the keys bare).
#   7. the shipped manifest carries the rsg_version pin and every images/
#      path it references exists as an archive member (M-ROKU-14).
#   8. the shipped (major, minor, build) triple is STRICTLY GREATER than the
#      last-submitted triple recorded in scripts/last-submitted.json — the
#      store-bump law made executable (S-roku-50; review phlix-roku-046).
#      A same-version re-submit goes red HERE, not at the portal.
#   9. the artifact's OWN bytes fit the 4,194,304 B (4 MiB) submission
#      ceiling (S-roku-30; review phlix-roku-032). The gate measures the zip
#      file that would actually be uploaded — not the sum of its members —
#      which is the number the store side weighs: today's package lands at
#      3,285,428 B (78.3%; splash-fhd.png alone carries 1,441,342 B of it),
#      so the headroom is real but finite. The guard fails LOUD with the
#      measured bytes and percent, before the submission-window surprise.
#
# Usage: bash scripts/verify-package.sh [PKG_ZIP]
#   PKG_ZIP defaults to <repo>/phlix.zip resolved from this script's own
#   location — layout-independent, the same idiom as validate-xml.sh.
# Exit: 0 green; 1 red with every failed leg named.
#
# LEG 8 RECORD: the last-submitted triple lives in-repo at
# scripts/last-submitted.json (state/major/minor/build/asset); the sentinel
# 0.0.0 means "no store submission accepted yet", so early builds compare
# green. scripts/derive-version.sh --last-submitted is the single sanctioned
# parse. Record an acceptance by rotating the file in the bookkeeping commit
# that also bumps package.json (docs/publishing.md, 'Version discipline').
#
# LEG 9 MEASUREMENT: the 3,285,428 B figure is the measured phlix.zip file
# size at the S-roku-30 base (make package, 148 members); the sabotage proof
# is a planted INCOMPRESSIBLE member (uncompressible junk — a zero-filled
# file compresses away and proves nothing) pushing the archive past the
# ceiling: the leg convicts by name and the green-path size echo goes silent.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$SCRIPT_DIR")"
PKG="${1:-$REPO/phlix.zip}"

fail() {
	echo "ERROR: verify-package: $1" >&2
	exit 1
}

command -v unzip >/dev/null 2>&1 || fail "'unzip' is required to open the artifact — refusing to verify nothing."
[ -f "$PKG" ] || fail "artifact '$PKG' does not exist — refusing to verify nothing (build it with 'make package')."

# One member name per line (zinfo listing). Directory entries appear as "dir/".
if ! listing="$(unzip -Z1 "$PKG" 2>/dev/null)"; then
	fail "artifact '$PKG' is not a readable zip — refusing to verify nothing."
fi

problems=0
note() {
	echo "  FAIL: $1" >&2
	problems=$((problems + 1))
}

total_entries="$(printf '%s\n' "$listing" | awk 'NF{c++} END{print c+0}')"
if [ "$total_entries" -eq 0 ]; then
	fail "artifact '$PKG' contains ZERO entries — an empty archive is a vacuous pass, not a package."
fi

# (3) root manifest — exactly one.
root_manifest="$(printf '%s\n' "$listing" | awk '$0=="manifest"{c++} END{print c+0}')"
if [ "$root_manifest" -eq 0 ]; then
	note "no root-level 'manifest' entry in $PKG — Roku rejects packages without one (\"Install Failure: No manifest. Invalid package\")."
elif [ "$root_manifest" -gt 1 ]; then
	note "$root_manifest root-level 'manifest' entries in $PKG — exactly one is required."
fi

# (4) negative leg: the OLD defect shape must never return.
build_entries="$(printf '%s\n' "$listing" | awk '$0 ~ /^build\//{c++} END{print c+0}')"
if [ "$build_entries" -ne 0 ]; then
	note "$build_entries 'build/' entries in $PKG — build output must never ship (this is the exact layout class that made every R8.8-era package uninstallable)."
fi

# (5) required trees, each with at least one file.
for tree in source components images locale; do
	tree_files="$(printf '%s\n' "$listing" | awk -v t="$tree/" 'index($0, t) == 1 && $0 !~ /\/$/{c++} END{print c+0}')"
	if [ "$tree_files" -eq 0 ]; then
		note "required tree '$tree/' carries zero files in $PKG — the channel would ship without it."
	fi
done

# (6) shipped root manifest parses as a manifest.
if [ "$root_manifest" -eq 1 ]; then
	tmp="$(mktemp)"
	trap 'rm -f "$tmp"' EXIT
	if ! unzip -p "$PKG" manifest >"$tmp" 2>/dev/null; then
		note "root 'manifest' exists in $PKG but cannot be extracted."
	else
		for key in major_version minor_version build_version; do
			if ! grep -qE "^${key}=[0-9]+$" "$tmp"; then
				note "shipped root manifest lacks a numeric '${key}=' stamp (an empty or garbage stamp is as uninstallable as a missing one; RT-007 closes the empty-derivation hole)."
			fi
		done
		if ! grep -q "^title=" "$tmp"; then
			note "shipped root manifest lacks required key 'title=' (R8.8 derivation must ride the artifact)."
		fi
		# (7) [W-min93 M-ROKU-14, review roku__crossfe m6] the rsg_version
		# callback-model pin must ride the ARTIFACT (CHECK-39 pins the source
		# manifest; this closes it at the shipped-bytes surface), and every
		# images/ path the shipped manifest references must EXIST as a member
		# — a package whose declared icon/splash is missing installs into a
		# broken chrome (same uninstallable-adjacent class as legs 3-5).
		if ! grep -q '^rsg_version=' "$tmp"; then
			note "shipped root manifest lacks rsg_version= (SceneGraph callback-model pin must ride the artifact)."
		fi
		while IFS= read -r ref; do
			[ -n "$ref" ] || continue
			if ! printf '%s\n' "$listing" | grep -qxF "$ref"; then
				note "shipped manifest references '$ref' but the archive carries no such member."
			fi
		done < <(grep -oE 'images/[A-Za-z0-9._/-]+' "$tmp" | sort -u)

		# (8) [S-roku-50; review phlix-roku-046] store-bump tripwire — the
		# docs/publishing.md law "every submission must carry a strictly
		# greater (major, minor, build) triple than the last accepted one"
		# was prose-only; this leg compares the SHIPPED manifest bytes against
		# scripts/last-submitted.json via its single parse point
		# (scripts/derive-version.sh --last-submitted; sentinel 0.0.0 =
		# nothing accepted yet). A same-version re-submit — the exact class
		# Roku rejects at the portal — convicts HERE. When leg 6 already
		# convicted a non-numeric stamp the comparison is skipped: garbage
		# cannot be ranked and the run is already red (leg 6 owns that
		# failure; no double-note, no silent-green path). A missing or
		# malformed record fails loud — a tripwire that shrugs at its own
		# ledger verifies nothing.
		art_major="$(awk -F= '$1=="major_version" && $2 ~ /^[0-9]+$/ && !seen++ {print $2}' "$tmp")"
		art_minor="$(awk -F= '$1=="minor_version" && $2 ~ /^[0-9]+$/ && !seen++ {print $2}' "$tmp")"
		art_build="$(awk -F= '$1=="build_version" && $2 ~ /^[0-9]+$/ && !seen++ {print $2}' "$tmp")"
		if [ -n "$art_major" ] && [ -n "$art_minor" ] && [ -n "$art_build" ]; then
			if ! record="$(bash "$SCRIPT_DIR/derive-version.sh" --last-submitted 2>&1)"; then
				fail "cannot read the last-submitted record — the store-bump law is unverifiable: $record"
			fi
			IFS=. read -r rec_major rec_minor rec_build <<<"$record"
			if [ "$art_major" -lt "$rec_major" ] ||
				{ [ "$art_major" -eq "$rec_major" ] && [ "$art_minor" -lt "$rec_minor" ]; } ||
				{ [ "$art_major" -eq "$rec_major" ] && [ "$art_minor" -eq "$rec_minor" ] && [ "$art_build" -le "$rec_build" ]; }; then
				note "shipped manifest carries ${art_major}.${art_minor}.${art_build}, which is NOT strictly greater than the last-submitted ${record} — Roku rejects a re-submit of an unchanged (or older) build_number: bump package.json \"version\" in its own commit and rebuild (docs/publishing.md, 'Version discipline')."
			fi
		fi
	fi
fi

# (9) [S-roku-30; review phlix-roku-032] package-size ceiling. The store side
# weighs the ARCHIVE's own bytes — the very file that gets uploaded — and the
# submission budget is 4,194,304 B (4 MiB). Measured at the base of this lane
# the package lands at 78.3% of the ceiling, so the guard is headroom, not
# history: it convicts when the art set grows past the budget, loudly and with
# the number, before the rejection arrives at the submission window instead.
CEILING=4194304
pkg_bytes="$(wc -c <"$PKG" | tr -d '[:space:]')"
pkg_pct="$(awk -v b="$pkg_bytes" -v c="$CEILING" 'BEGIN{printf "%.1f", 100 * b / c}')"
if [ "$pkg_bytes" -gt "$CEILING" ]; then
	note "artifact is ${pkg_bytes} B — ${pkg_pct}% of the ${CEILING} B package-size ceiling (S-roku-30): trim the shipped bytes (unzip -lv '$PKG' sorted by member size names the offenders) before anything uploads this build."
fi

if [ "$problems" -ne 0 ]; then
	echo "ERROR: verify-package: $problems layout problem(s) in $PKG — the sideload artifact is NOT installable as shipped." >&2
	exit 1
fi

echo "verify-package: $PKG layout OK — root manifest present (title/version keys intact), zero build/ entries, source/components/images/locale all ship files ($total_entries members)."
echo "verify-package: size ceiling green — ${pkg_bytes} B = ${pkg_pct}% of the ${CEILING} B submission budget (S-roku-30)."
if [ -n "${record:-}" ]; then
	echo "verify-package: store-bump law green — shipped ${art_major}.${art_minor}.${art_build} is strictly greater than the last-submitted ${record} (scripts/last-submitted.json)."
fi
