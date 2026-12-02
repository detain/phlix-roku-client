# Rooibos device-plan harness — ledger and contract (S-roku-03 keystone, phlix-roku-003)

## Why this exists

Before S-roku-03 the device test arm was theater: the Makefile dispatched
`rooibos --group unit` with no project config and zero annotations, so Rooibos
discovered an empty plan and the "device pass" exited 0 without ever running a
suite. The finding's guessed annotation grammar (`@R`/`RDescribe`/`RIt`) does
not exist in Rooibos 5.17.0 — the real grammar is `@suite` / `@describe` /
`@it` on BrighterScript classes. This harness is the foundation leg (1 of 4):
the framework is vendored, the annotation plan is armed and pinned by
offline convictions, and `make device-test-arm` fails loud on an empty plan
(the old vacuous-pass shape is extinct by construction).

## Batch 1 (landed, 59 @it cases)

| Suite (adapter class) | Flat file | Cases |
|---|---|---|
| PhlixRooibosUtilitiesSuite | tests/unit/Utilities.test.brs | 11 |
| PhlixRooibosWireGuardSuite | tests/unit/WireGuard.test.brs | 8 |
| PhlixRooibosTranslateWithParamsSuite | tests/unit/TranslateWithParams.test.brs | 11 |
| PhlixRooibosSyncPlayProtocolSuite | tests/unit/SyncPlayProtocol.test.brs | 29 |

Utilities/WireGuard/TranslateWithParams are exactly the suites whose headless
exclusion notes claimed "device runs execute it" — the claim is now TRUE (the
whole file is in the device plan, including the per-test headless exclusions,
which exist only because the pure-brs interpreter defects do not reproduce on
a real device). SyncPlayProtocol joins it because all 13 of its headless
exclusions are the same brs-gap family and the file is device-safe (only
`CreateObject("roByteArray")`, zero scene/interface state).

## Offline conviction chain (`make device-test-arm`)

1. `node scripts/rooibos-plan-preflight.mjs` — static: suites/describes/@it all
   > 0, every `@it("<Name>")` matches `^sub <Name>` in a flat file, method names
   never equal the flat name (recursion bait), every remapped flat file is
   FULLY covered by @it cases (batch drift fails loud).
2. `npx bsc --project bsconfig.rooibos.json` — the real compiler offline: zero
   diagnostics, plugin adds the framework, rewrites the scene, injects the
   class map, and stages the app.
3. grep the staged `source/rooibos/RuntimeConfig.brs` for `"PhlixRooibos`
   (non-empty device plan) and staged `source/main.brs` for
   `Rooibos_init("RooibosScene")` (the sideload actually boots the runner).

A scratch copy with the @it lines deleted fails step 1 loudly
("empty rooibos plan: 0 @it cases ... would pass vacuously") — the conviction
was executed and recorded in the keystone commit body.

## Contract for converting one more flat file (parts 2-4: S-roku-03b/c/d)

1. Device-safety precheck: the flat must not need scene/component state
   (`m.top`, `GetInterface`, task wiring). `CreateObject` of plain device nodes
   is fine. Suites that fail this precheck (Theme — see S-roku-19) need the
   EXTRA_SOURCES/scene story first, not a blind remap.
2. `bsconfig.rooibos.json` files: add
   `{"src": "tests/unit/<File>.test.brs", "dest": "source/phlix_tests/unit/<File>.test.brs"}`
   (FULL-FILE dest — bsc 0.73.8 treats `dest` as the whole package path, and it
   registers the program file under the DEST pkgPath; directory-form dest
   writes a file literally named `source/phlix_tests`).
3. `tests/rooibos/unit-batch.spec.bs` (or a new `*.spec.bs`): add
   `import "pkg:/source/phlix_tests/unit/<File>.test.brs"` and a
   `PhlixRooibos<File>Suite` class (@suite, name="<File>", one
   @describe("flat unit"), one `t_<Name>` method with @it("<Name>") per flat
   sub; the method body just calls `<Name>()`). beforeEach/afterEach reset and
   then fail on the shim's `__brsHdrCount()` so headless-style assert failures
   attribute to the right case.
4. Preflight enforces full-file coverage of every remapped flat — add all of a
   file's subs in one commit or don't remap it yet.
5. Keep headless green: never move a flat into `source/` or `components/`
   (the headless harness loads `source/**/*.brs` into the shared interpreter —
   that is why the harness lives under `tests/rooibos/` and reaches device
   source scope only through the `dest` remap).

## Assert shim deviations (`tests/rooibos/assert-shim.brs`)

Mirrors the headless PRELUDE byte-for-byte for `__brsHdrFail`, assertTrue,
assertFalse, assertEqual, assertNotEqual plus `__brsHdrReset`/`__brsHdrCount`
for the adapter hooks. Documented deviations, each `[DEV]`-commented in the
file: (a) no `Right()` shadow — the headless brs interpreter's defective
`Right` is a harness bug, a device gets it right; (b) `__brsHdrFail`
self-initializes `hdr_fails` via doesExist (device has no headless
`__Dispatch` bootstrapping it); (c) container compare-text renders with
hand-rolled `__phlixCompareDump`/`__phlixLeaf` because `EncodeJSON`/`ToStr`
resolve differently under bsc 0.73.8 bare .brs — the rendered text is
message-only; the assertEqual comparison itself is the identical raw `<>`.

## Why `scripts/rooibos-needs-transpile.js` exists

brighterscript 0.73.8's `BrsFile.transpile()` emits cached original text for a
plain .brs file that was never marked `needsTranspiled`, so the launch hook
Rooibos injects into `main` via the shared AstEditor silently vanished from
staged output (the .bs class map survived because .bs always transpiles from
the AST). The plugin flips `needsTranspiled` on `source/main.brs` at
`beforeProgramTranspile` — registered ONLY in the test project config.

## Vacuity history (what the old dispatch actually did)

- `--group unit` is not a Rooibos 5.17 CLI flag (yargs non-strict: ignored).
- No `--project` pointed at a rooibos-enabled bsconfig, so annotation discovery
  had zero input and the run passed on an empty plan.
- The `npx --yes rooibos-roku` fallback was itself broken — that package's bin
  is `rooibos`, so npm could not resolve `rooibos-roku` as an executable.
All three shapes are replaced by the armed dispatch above.

## Remaining ledger (parts 2-4 = S-roku-03b/c/d; 31 files, 358 subs)

Utilities2 77, SkipButton 22, ContentIdGuard 22, SleepTimer 21,
SyncPlayErrors 19, PhlixApp 19, Discovery 18, SyncPlayManager 17,
LibrarySceneRoutines 12, AppContext 11, RedirectCustody 9, AuthManager 9,
ApiClient 9, AdminScanRoutines 8, Theme 7, SearchSceneRoutines 7,
RemoteKeys 7, PlayerSceneSessionClassification 7, PlayerSceneProgressBaseline 7,
CaptionsMode 7, ApiEnvelope 6, SyncPlayWsTls 5, HomeSceneRoutines 5,
TrackSelection 4, SyncPlayJoinCode 4, Storage 4, PanelStack 4,
DetailSceneYear 4, FavoritesSceneRoutines 3, CollectionSceneRoutines 3,
HubRelayOriginLaw 1.

Component-state families (Theme, scene/Player/Storage/ApiClient/AppContext
cohorts) additionally need the source-remap question resolved per the
precheck above; pure-function families convert directly.

## Known consumers of this shape

- S-roku-16: WebSocket framing tests + `roByteArray` PRELUDE shim (headless side).
- S-roku-19: Theme suite re-aim (the harness concedes it never ran anywhere).
- S-roku-20: integration group — arms the currently-refusing
  `_run_rooibos_integration` leg honestly.
- S-roku-59: Makefile serial sibling. S-roku-60: device runbook docs.

## Offline-only disclosure

This keystone ran every leg EXCEPT the device itself. No Roku device or
emulator was used or available in this environment; the `ROKU_HOST` sideload +
telnet verdict leg is the 'Could not verify' class by venue law. The offline
convictions (preflight census, zero-diagnostic bsc build, staged class map,
staged launch hook, empty-plan fail-loud) are what can be proven without
hardware, and all five are green.
