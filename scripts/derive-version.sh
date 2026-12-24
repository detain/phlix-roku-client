#!/usr/bin/env bash
# scripts/derive-version.sh — Single source of truth for version information
# Reads version from package.json and derives all other version fields.
#
# Usage:
#   derive-version.sh                  — full version from package.json (alias of --pkg-version)
#   derive-version.sh --major          — major_version only (first component)
#   derive-version.sh --minor          — minor_version only (second component)
#   derive-version.sh --build          — build_version only (third component; see
#                                        docs/publishing.md "Version discipline")
#   derive-version.sh --pkg-version    — full version from package.json
#   derive-version.sh --last-submitted — last-submitted store triple as
#                                        MAJOR.MINOR.BUILD, read from
#                                        scripts/last-submitted.json (the
#                                        store-bump tripwire record consumed
#                                        by verify-package.sh leg 8)
#
# Unknown flags fail loud (exit 2): the pre-fix `*)` arm silently answered ANY
# flag with the pkg version, so a caller reaching for the CI-build machinery
# deleted under M-ROKU-09 (below) would have baked a WRONG build_version with
# no error. verify-runtime.sh CHECK-40 pins this usage block, the dispatch arms
# and the fail-loud behavior against drift.
#
# M-ROKU-09 (review roku__devops M2): this script once carried a designed but
# dead CI-build-number machinery — get_git_count() and get_ci_build_version()
# honoring CI_BUILD_NUMBER/GITHUB_RUN_NUMBER. No main() case dispatched it, no
# caller in the repo referenced it, and no CI step consumed a CI-derived
# build_version. The dead design is DELETED (fail-loud-or-delete doctrine,
# precedent windows WIN-05). Re-admitting CI-derived versions must arrive in
# the same change as its consumer AND the docs rotation it implies — the
# publication-vehicle question (versioned releases + rollback) is an open owner
# decision tracked in docs/publishing.md "Release Vehicles and Rollback".
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$SCRIPT_DIR")"

# Read version from package.json
get_pkg_version() {
	python3 -c "import json; print(json.load(open('$REPO/package.json'))['version'])"
}

# Get major version (first part)
get_major_version() {
	python3 -c "import json; print(json.load(open('$REPO/package.json'))['version'].split('.')[0])"
}

# Get minor version (second part)
get_minor_version() {
	python3 -c "import json; print(json.load(open('$REPO/package.json'))['version'].split('.')[1])"
}

# Get build version (third part - patch number)
get_build_version() {
	python3 -c "import json; print(json.load(open('$REPO/package.json'))['version'].split('.')[2])"
}

# Last-submitted store triple (S-roku-50; review phlix-roku-046): the
# docs/publishing.md bump law ("every submission must carry a strictly greater
# (major, minor, build) triple than the last accepted one") was prose-only;
# scripts/last-submitted.json is its machine-readable record and this flag is
# its SINGLE parse point. Parse-don't-validate at the boundary: the record must
# carry three non-negative integer components, and what leaves this script is
# exactly "MAJOR.MINOR.BUILD" — verify-package.sh leg 8 compares every
# artifact's shipped manifest triple against that shape. The sentinel 0.0.0
# records "no store submission accepted yet", so every positive build remains
# a legal first candidate. A missing or malformed record fails loud (exit 2,
# nothing printed): silently defaulting the ledger would neuter the very
# tripwire this reads.
get_last_submitted() {
	python3 - "$REPO/scripts/last-submitted.json" <<'PYEOF'
import json, sys

path = sys.argv[1]
try:
    data = json.load(open(path, encoding="utf-8"))
except (OSError, ValueError) as e:
    print(f"derive-version.sh: cannot read the last-submitted record '{path}': {e}", file=sys.stderr)
    raise SystemExit(2)
parts = []
for key in ("major", "minor", "build"):
    value = data.get(key)
    if isinstance(value, bool) or not isinstance(value, int) or value < 0:
        print(
            f"derive-version.sh: last-submitted record '{path}' lacks a non-negative integer '{key}'"
            " — set it to the accepted submission's triple (docs/publishing.md, 'Version discipline')",
            file=sys.stderr,
        )
        raise SystemExit(2)
    parts.append(str(value))
print(".".join(parts))
PYEOF
}

main() {
	# "${1:-}" (not "$1"): the pre-fix bare "$1" died under `set -u` when the
	# documented no-arg usage was run (CHECK-40 R3 probes exactly this).
	case "${1:-}" in
	--major)
		get_major_version
		;;
	--minor)
		get_minor_version
		;;
	--build)
		get_build_version
		;;
	--last-submitted)
		get_last_submitted
		;;
	--pkg-version | "")
		get_pkg_version
		;;
	*)
		echo "derive-version.sh: unknown option '$1' (supported: --major, --minor, --build, --last-submitted, --pkg-version)" >&2
		exit 2
		;;
	esac
}

main "$@"
