# Device Test Runbook (rooibos)

The BrightScript suites have two execution venues (Makefile, post-S-roku-03 /
S-roku-20 landing truth — the pre-03 device arm was vacuous, phlix-roku-003):

| Venue | Engine (`make test` banner) | What runs | Where |
|-------|------------------------------|-----------|-------|
| Device | `Engine: rooibos` | the ARMED rooibos annotation plan (unit plan: `bsconfig.rooibos.json`; integration plan: `bsconfig.rooibos.integration.json`) | a real Roku device/emulator |
| Headless | `Engine: headless-brs` | `node tests/scripts/run-headless-unit.mjs` — the brs interpreter executing every pure-logic suite, non-zero exit on any failure | CI / workstations, no device |

Both engines ride the SAME target name — `make test` — which decides between
them once and prints its choice (`Engine: …`, S-roku-066 / roku-075) before
the suite runs; the legacy `command -v rokuunit` fallback arm prints
`Engine: rokuunit`.

`make test-unit` dispatches: host configured → `make _run_rooibos_unit`;
otherwise → the headless gate. `make test-integration` is device-only and
fails loud with no host (`phlix-roku-093`). `make test` additionally keeps a
legacy `command -v rokuunit` fallback branch — nothing in this repo installs a
`rokuunit` binary, so the real second arm is the headless gate (the old README
claim that `ROKU_HOST` "switches to rokuunit" named a framework the repo never
wired — phlix-roku-051, retired here).

## Credentials — exactly what each layer reads

The rooibos CLI (`node_modules/.bin/rooibos`, the `rooibos-roku` devDependency)
resolves its target and password from **CLI flags or the environment only**:

* `--host <addr>`, else env `ROKU_HOST`
* `--password <pw>`, else env `ROKU_PASSWORD`
* Both also load from a repo-root `.env` (`KEY=value`; real environment wins —
  note `.env` is NOT git-ignored today, so never commit one).

Gotchas, all verified against the shipped Makefile + CLI:

1. **`ROKU_TEST_HOST` is a Makefile-side arm alias only.** Setting it picks the
   device branch of the recipe, but the CLI itself only reads `ROKU_HOST`, so a
   run armed by the alias alone dies at target resolution ("You must provide a
   target device"). Export `ROKU_HOST` for any leg that must actually run.
2. **The Makefile defaults never reach the CLI.** `ROKU_IP`/`ROKU_DEV` are
   make variables expanded into the curl recipes for `install`/`launch`/`stop`;
   `ROKU_PASSWORD` has had NO Makefile default since S-roku-068 (roku-077) —
   the three device legs refuse before any network call when it is unset. The
   Makefile exports nothing, so the child rooibos process only sees what YOUR
   shell environment provides.
3. **Install ≠ test.** The device unit leg sideloads its own test package via
   rooibos/roku-deploy (`make install` is not a prerequisite); the curl-based
   `make install` path authenticates HTTP digest against port 80's
   `/plugin_install` with the same developer-mode password.

The password is the one you set while enabling developer mode — README
"Installation §1" carries the full device-side sequence (Home×3, Up×2,
Right/Left/Right, Left, Right; enable the Development Application Installer,
accept the license, set the password). `docs/device-verification.md` §1 is the
same flow, and it is right about the ports: telnet debug output on the debug
console at port 8080 — the dev channel's payload surface, where BrightScript
`print` streams — is what carries the verdicts back. The "console moved off
8080" story that briefly lived in this paragraph was a fabricated port
fiction, retracted by the `docs/BLOCKED_R0.1.md` adjudication (review
M-ROKU-21): Roku's debug console has always been 8080. Port 8060 is ECP only
(launch/keypress/query) — it is not a console. CHECK-118 pins these port
literals across `docs/`.

## Running the suite on a device

```bash
# one-time: npm ci   (installs the pinned rooibos-roku devDependency)
export ROKU_HOST=192.168.1.100
export ROKU_PASSWORD=<the developer-mode password>

make test-unit            # arms offline, sideloads the test pkg, streams verdicts
make test-integration     # device-only; ALSO needs a reachable Phlix server
                          # and a signed-in device app (phlix-roku-093)
```

The device legs report through rooibos' telnet adapter; a suite failure is a
non-zero make exit.

## Proving the plan without a device

```bash
make device-test-arm            # UNIT plan, offline convictions only
make _arm_rooibos_integration   # INTEGRATION plan, offline convictions only
```

`device-test-arm` runs three fail-loud layers (phlix-roku-003 legislated the
old vacuous green out of existence): (1) `scripts/rooibos-plan-preflight.mjs` —
every annotation source declares ≥1 suite/@it and every `@it("Name")` binds to
a real `sub Name`; (2) `npx bsc --project bsconfig.rooibos.json` — the SAME
compiler invocation the device CLI uses (the `scripts/rooibos-needs-transpile.js`
plugin exists because cached pure-.brs text silently dropped the
`Rooibos_init` launch-hook edit); (3) staged-output greps — the compiled
`getTestSuiteClassMap` carries the Phlix suite keys, the staged launch hook is
present, no spec staged outside `source/`, and every mapped class has its
constructor. Neither arm contacts hardware; **what they cannot prove is the
device leg itself** — sideload acceptance and on-device execution stay the
"Could not verify" class by venue law (ledger: `tests/rooibos-NOTES.md`).

## What is pinned where

* The suite inventory (Test Structure) in README.md is pinned by CHECK-62
  (`scripts/verify-runtime.sh`) as set-equality of the `*.test.brs` basenames
  plus the stated suite-count prose — CHECK-62 does not inspect the fixtures
  rows. The vendored fixtures rows have their own pins:
  `tests/fixtures/error-codes.json` (contracts registry snapshot, read
  on-device by the SyncPlayErrors suite) by CHECK-99's byte-pin, and
  `tests/fixtures/server-route-manifest.json` by the route gate
  (`tests/scripts/verify-route-manifest.mjs`).
* The live annotation plan (suite/case counts) is the ledger
  `tests/rooibos-NOTES.md`, guarded by the preflight's fail-loud censuses.
* Device-only idioms stay honest: suites excluded from the headless gate carry
  per-test reasons in that script's EXCLUDED maps. When the device plan later
  executes a suite that is currently headless-excluded, its "device runs it"
  claim becomes provable.
