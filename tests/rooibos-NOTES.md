# Rooibos device-plan harness — ledger and contract (S-roku-03 keystone, phlix-roku-003)

## Why this exists

Before S-roku-03 the device test arm was theater: the Makefile dispatched
`rooibos --group unit` with no project config and zero annotations, so Rooibos
discovered an empty plan and the "device pass" exited 0 without ever running a
suite. The finding's guessed annotation grammar (`@R`/`RDescribe`/`RIt`) does
not exist in Rooibos 5.17.0 — the real grammar is `@suite` / `@describe` /
`@it` on BrighterScript classes. Part 1 is the foundation leg: the framework is
vendored, the annotation plan is armed and pinned by offline convictions, and
`make device-test-arm` fails loud on an empty plan (the old vacuous-pass shape
is extinct by construction). Parts 2-4 built the tranche plan (22 suites /
306 cases at their landing); the [S-roku-14] SkipButton re-aim brought it to
21 / 300, and part 3/4 (S-roku-03c) found and cured a device-registration
defect that made the whole plan invisible to the device main thread, while
converting the last remaining device-safe flat (QuickConnectPairing, +11).
Live plan since S-roku-03c: 22 suites / 311 @it cases. Part 4/4
(S-roku-03d) armed ProfileSwitchLaws — the pure-law flat [S-roku-10] landed
after that ledger closed (+11) — taking the live plan to 23 suites /
322 @it cases; the door-bound deferred set is UNCHANGED by that tranche.

## Batch 1 (landed, 59 @it cases)

| Suite (adapter class) | Flat file | Cases |
|---|---|---|
| PhlixRooibosUtilitiesSuite | tests/unit/Utilities.test.brs | 16 (11 at landing; +1 bare-locale-index leg TestBuildBareLocaleIndexParity [ROK-S25 origin, adapter via S-roku-14c]; +4 [S-roku-53] SSDP first-line status legs re-armed 2026-12-04 [S-roku-03b drift re-arm]) |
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

## Batches 2-4 (landed, parts 2-4 = S-roku-03b/c/d; 247 more @it cases)

| Suite (adapter class) | Flat file | Cases | Spec file |
|---|---|---|---|
| PhlixRooibosUtilities2Suite | tests/unit/Utilities2.test.brs | 87 (77 at landing; +7 [S-roku-26] absolutize/resolveStreamFormat legs + 3 [S-roku-53] URL-encode-builder legs re-armed 2026-12-04 [S-roku-03b drift re-arm]) | unit-batch2.spec.bs |
| PhlixRooibosSkipButtonSuite | tests/unit/SkipButton.test.brs | 22 | unit-batch2.spec.bs (left the plan 2026-12-03 [S-roku-14] — re-aimed onto the component door, see deferred ledger) |
| PhlixRooibosSleepTimerSuite | tests/unit/SleepTimer.test.brs | 22 (21 at landing; +1 expiry-pin leg TestSleepTimerTickExpiryFiresAndRestores [S-roku-14 r1]) | unit-batch2.spec.bs |
| PhlixRooibosSyncPlayErrorsSuite | tests/unit/SyncPlayErrors.test.brs | 19 | unit-batch2.spec.bs |
| PhlixRooibosDiscoverySuite | tests/unit/Discovery.test.brs | 18 | unit-batch2.spec.bs |
| PhlixRooibosSyncPlayManagerSuite | tests/unit/SyncPlayManager.test.brs | 17 | unit-batch3.spec.bs |
| PhlixRooibosAppContextSuite | tests/unit/AppContext.test.brs | 11 | unit-batch3.spec.bs |
| PhlixRooibosRedirectCustodySuite | tests/unit/RedirectCustody.test.brs | 9 | unit-batch3.spec.bs |
| PhlixRooibosAuthManagerSuite | tests/unit/AuthManager.test.brs | 9 | unit-batch3.spec.bs |
| PhlixRooibosApiClientSuite | tests/unit/ApiClient.test.brs | 9 | unit-batch3.spec.bs |
| PhlixRooibosCaptionsModeSuite | tests/unit/CaptionsMode.test.brs | 7 | unit-batch3.spec.bs |
| PhlixRooibosApiEnvelopeSuite | tests/unit/ApiEnvelope.test.brs | 6 | unit-batch4.spec.bs |
| PhlixRooibosSyncPlayWsTlsSuite | tests/unit/SyncPlayWsTls.test.brs | 5 | unit-batch4.spec.bs |
| PhlixRooibosTrackSelectionSuite | tests/unit/TrackSelection.test.brs | 4 | unit-batch4.spec.bs |
| PhlixRooibosSyncPlayJoinCodeSuite | tests/unit/SyncPlayJoinCode.test.brs | 4 | unit-batch4.spec.bs |
| PhlixRooibosStorageSuite | tests/unit/Storage.test.brs | 4 | unit-batch4.spec.bs |
| PhlixRooibosPanelStackSuite | tests/unit/PanelStack.test.brs | 4 | unit-batch4.spec.bs |
| PhlixRooibosHubRelayOriginLawSuite | tests/unit/HubRelayOriginLaw.test.brs | 1 | unit-batch4.spec.bs |

Every file above is source-scope pure logic: no scene/component state, and the
one device-specific dependency — SyncPlayErrors' `ReadAsciiFile` of
`pkg:/tests/fixtures/error-codes.json` — is satisfied by a matching full-file
fixture remap in bsconfig.rooibos.json, so the contracts-registry cross-pin
parses real bytes on device instead of passing vacuously on an absent file
(the sub is written to fail loud, never silently, when the file is missing).
Device-safety census for the whole set: `m.` member reads appear only inside
inline mock-AA methods (AA dot-call binding, identical semantics in both
venues) or comments; the dangerous pattern scan (scene interface, roURLTransfer,
roRegistry, task wiring) hits only comments/mocks. `Storage.test.brs` needed a
local-variable rename (`storage` → `fixture`, 4 spots): a local named like the
`Storage()` global is a BS1104 compiler ERROR once the file joins the program,
and renaming the local is behavior-neutral in both venues.

## Batch drift re-arm (S-roku-03b, 2026-12-04)

Preflight's whole-file rule (contract item 4) is what keeps late `^sub`
additions to a remapped flat from silently leaving the device plan. After the
parts landed, three later lanes grew the flats: [S-roku-14c] brought the
bare-locale-index leg to Utilities, [S-roku-26] brought the absolutize/
resolveStreamFormat legs and [S-roku-53] the SSDP first-line status family and
the URL-encode-builder matrix. Preflight failed loud on the drift (as
designed); the 14 missing `@it`/`t_` adapters are now landed in
unit-batch.spec.bs / unit-batch2.spec.bs — all device-safe (pure string/AA
logic, zero `pkg:/` reads, zero scene state). Live plan after the [S-roku-14]
SkipButton retirement, the boundary legs and this re-arm: 21 suites / 300 @it
cases (16 + 8 + 11 + 29 / 87 + 22 + 19 + 18 / 62 / 28).

## Device-registration cure and the QuickConnectPairing tranche (S-roku-03c, 2026-12-04)

**Defect (found by staging-tree inspection; every prior offline conviction was
blind to it).** The spec adapters shipped through the
`tests/rooibos/**/*.spec.bs` glob, so their compiled suite classes staged at
`pkg:/tests/rooibos/*.spec.brs`. A real Roku loads NO thread from
`pkg:/tests/` — only `source/**` auto-registers on the main thread, which is
where `rooibos_init` evaluates the injected
`getTestSuiteClassMap()`'s bare constructor references. The armed plan would
have faulted (or run empty) on hardware while `make device-test-arm` passed:
the `"PhlixRooibos` grep never inspected WHERE the classes were staged, and bsc
emits zero diagnostics for the glob shape (probe B: a re-globbed build compiles
rc=0). Device sideload was never executed (venue law), so the class never
convicted itself.

**Cure.** `bsconfig.rooibos.json` drops the spec glob; each
`tests/rooibos/unit-batch*.spec.bs` now carries an explicit full-file remap
to `source/phlix_tests/rooibos/unit-batch*.spec.brs` — the same dest
legislation the flat remaps already obeyed (the assert shim has sat under
that directory since batch 1). After this leg nothing compiled sits at
`pkg:/tests/` at all; the only staged `tests/` artifact is the deliberate
`tests/fixtures/error-codes.json` data remap (SyncPlayErrors reads exactly
that pkg path).

**Registration law, enforced in three places, each convicted by probe:**

1. preflight contract item 5 (static): every spec file on disk must have an
   explicit remap with dest under `source/`, and no glob or plain entry may
   stage `.spec.bs`. Probe A flipped one dest to `tests/rooibos/` — FAIL loud;
   probe C re-added the glob — FAIL loud.
2. `make device-test-arm` (post-build): FAIL if `find
   build/rooibos-staging -name '*.spec.brs' ! -path '*/source/*'` is
   non-empty. Probe B's legacy-shape staging convicted (an earlier loose
   `*tests*` predicate false-positive caught `phlix_tests` itself — the
   predicate is the strict one shipped).
3. `make device-test-arm` (post-build): every quoted `"PhlixRooibos*"`
   class-map key must have a staged `^function <cls>(` definition under
   `source/phlix_tests/rooibos/` — non-vacuity of the map on the thread that
   evaluates it. Probe D renamed the staged QuickConnectPairing constructor —
   FAIL loud.

**Tranche.** `tests/unit/QuickConnectPairing.test.brs` (S-roku-09 [phlix-roku-011],
11 legs) was the last non-door, non-fiction uncovered flat: every leg drives
pure functions in `source/lib/QuickConnectLaws.brs` (on the device program via
the source/ ship glob already), the shim asserts, `Left/Len/Mid` builtins and
`doesExist` member calls — zero `CreateObject`, zero scene/interface state,
zero `pkg:/` reads, zero catalog path (the flat header pins the Translate
crash-class avoidance). Top-level name census: `QCPairingSecret` plus the 11
`TestQuickConnect*` subs collide with nothing in source/, components/ or the
remapped flats. Adapter `PhlixRooibosQuickConnectPairingSuite` lands in new
`tests/rooibos/unit-batch5.spec.bs` with the full-file flat remap. Live plan:
22 suites / 311 @it cases. Headless census is UNCHANGED by design
(total=389 failed=0): the flat already ran headless and stays
TRAILER_REQUIRED; conversion only adds the device executor.

## The ProfileSwitchLaws tranche (S-roku-03d, 2026-12-05)

`tests/unit/ProfileSwitchLaws.test.brs` (S-roku-10 [phlix-roku-010], 11 legs)
arrived at 7780e48 — after the S-roku-03c close, so it was not on that
tranche's ledger. It is the non-door, non-fiction shape the contract expects:
every leg drives `source/lib/ProfileSwitchLaws.brs` (auto-loaded on the device
main thread via the source/ ship glob — the same idiom as QuickConnectLaws),
plus the shim's bare asserts, Roku builtins, and `type()`; zero CreateObject,
zero scene/interface state, zero pkg:/ reads, no Translate() on any path
(flat header pins "copy lives in the scene, LAW lives here"). Top-level name
census executed before arming: the 11 TestProfile* subs collide with nothing
in source/, components/, or any other remapped flat (dup=0 x11). Adapter
`PhlixRooibosProfileSwitchLawsSuite` lands in new `tests/rooibos/
unit-batch6.spec.bs` with the full-file flat remap and its own spec remap
([S-roku-03c] contract item 5: the spec stages under
`source/phlix_tests/rooibos/`, never glob-staged at `pkg:/tests/`). Live plan:
23 suites / 322 @it cases. Headless census is UNCHANGED by this tranche
(total=400 failed=0 at the S-roku-03d close — the +11 over the 389 recorded
at the S-roku-03c close arrived WITH [S-roku-10]'s flat itself, already
TRAILER_REQUIRED; conversion only adds the device executor).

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
4. [S-roku-03c] grep the staged TREE: no compiled `*.spec.brs` outside
   `source/` (location law — main-thread registration), and every class-map
   key resolves to a staged `^function <cls>(` definition under
   `source/phlix_tests/rooibos/` (constructor law — the map is non-vacuous on
   the thread that evaluates it). Preflight contract 5 statically demands the
   same shape, so a missing spec remap dies before the build.

A scratch copy with the @it lines deleted fails step 1 loudly
("empty rooibos plan: 0 @it cases ... would pass vacuously") — the conviction
was executed and recorded in the keystone commit body.

## Contract for converting one more flat file (parts 2-4: S-roku-03b/c/d)

1. Device-safety precheck: the flat must not need scene/component state
   (`m.top`, `GetInterface`, task wiring). `CreateObject` of plain device nodes
   is fine. Suites that fail this precheck (Theme — see S-roku-19) need the
   EXTRA_SOURCES/scene story first, not a blind remap.
1b. Global-name census: on device every remapped flat, the whole `source/`
   tree and the component tree share one global function table. Before adding
   a remap, scan its top-level `sub`/`function` names against every already
   remapped file and `source/` (dupes fail the bsc build or shadow at
   runtime), and check for locals that shadow any scoped function name —
   BS1104 is an ERROR in the program build (Storage.test.brs lesson above).
   Also grep the file for `pkg:/` reads: anything the suite reads must ship
   in the device zip (fixture remap), or the file is not device-safe yet.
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

## Deferred ledger (unconverted as of S-roku-03c: 16 door-bound files / 160 subs, plus Theme fiction; UNCHANGED at the S-roku-03d close — the 03d tranche armed the post-03c joiner ProfileSwitchLaws, not a door file)

Landed at the S-roku-03c close: 22 files / 311 @it cases (59 + 247 at parts
2-4, −22 SkipButton re-aimed onto the door by [S-roku-14], +11
QuickConnectPairing [S-roku-03c] — the last non-door, non-fiction flat; every
remaining file below fails a precheck, none is an omission; the one post-03c
non-door joiner, ProfileSwitchLaws [S-roku-10], was armed by [S-roku-03d] and
is therefore NOT part of this deferred set). Deferred,
with the blocking reason — each line is the precheck that fails, not an
omission:

Component-scope door files (16 suites, 160 subs as of S-roku-03c: the 13
suites / 126 subs since [S-roku-14] re-aimed SkipButton onto the door, 26 legs
after the r1 boundary restoration; 12 suites, 104 subs at parts 2-4 landing;
plus late joiners DetailSceneCollectionPicker 15, PlayerSceneFinalizeOrder 6
and PlayerSceneTrickplay 8, which arrived after that census and are door-bound
like their siblings — PlayerSceneSessionClassification also grew 7→8 legs via
[S-roku-57]) — their subject lives
in a component script (`components/*.brs`), loaded by the headless harness
through the EXTRA_SOURCES door only. A blind remap cannot work on device: the
RooibosScene runner never instantiates those components, so the suites' bare
calls resolve only if the component scripts are also globalized — and
importing a component-owned .brs from spec scope double-declares it against
its XML attachment. Converting these needs its own design leg (scene harness
or runner-instantiates-component story), tracked by the same S-roku-03b/c/d
ledger:

DetailSceneYear 4 (DetailScene), PhlixApp 19 (PhlixApp),
AdminScanRoutines 8 (LibraryAdminActionsScene), LibrarySceneRoutines 12
(LibraryScene), SearchSceneRoutines 7 (SearchScene), HomeSceneRoutines 5
(HomeScene), FavoritesSceneRoutines 3 (FavoritesScene),
CollectionSceneRoutines 3 (CollectionScene), DetailSceneCollectionPicker 15
(DetailScene), ContentIdGuard 22 (ApiTask),
PlayerSceneFinalizeOrder 6 (PlayerScene), PlayerSceneProgressBaseline 7 (PlayerScene), PlayerSceneTrickplay 8 (PlayerScene), PlayerSceneSessionClassification
8 (PlayerScene), RemoteKeys 7 (RemoteKeys.brs), SkipButton 26 (SkipButton.brs,
joined 2026-12-03 by RE-AIM, not by initial deferral: the orphan headless
factory `source/player/SkipButton.brs` was retired and the suite's legs (22 at
landing, 26 since the r1 boundary restoration) now
drive the live component, which makes it door-bound — its batch-2 adapter
class, spec imports, and `bsconfig.rooibos.json` remap pair were removed in
the same commit, because importing a component-owned .brs from spec scope is
exactly the double-declaration this paragraph forbids; the headless battery is
the sole executor and the suite is opted into TRAILER_REQUIRED_SUITES).

Theme 7 (13th file) — grep-verified rooibos-era fiction: the suite drives
`Theme()`/theme constants that exist nowhere in source/ or components/; the
tests never ran anywhere, device included. Delete-or-rebuild is S-roku-19
follow-up, deliberately NOT blind-remapped into the device plan — and when it
is rebuilt, [S-roku-03c] contract item 5 demands its spec ship remapped under
`source/phlix_tests/rooibos/`, never glob-staged at `pkg:/tests/`.

(The earlier per-file census line: Utilities2 77, SkipButton 22,
ContentIdGuard 22, SleepTimer 21, SyncPlayErrors 19, PhlixApp 19, Discovery
18, SyncPlayManager 17, LibrarySceneRoutines 12, AppContext 11,
RedirectCustody 9, AuthManager 9, ApiClient 9, AdminScanRoutines 8, Theme 7,
SearchSceneRoutines 7, RemoteKeys 7, PlayerSceneSessionClassification 7,
PlayerSceneProgressBaseline 7, CaptionsMode 7, ApiEnvelope 6, SyncPlayWsTls 5,
HomeSceneRoutines 5, TrackSelection 4, SyncPlayJoinCode 4, Storage 4,
PanelStack 4, DetailSceneYear 4, FavoritesSceneRoutines 3,
CollectionSceneRoutines 3, HubRelayOriginLaw 1.)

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
convictions (preflight census, spec registration law incl. probes A/C,
zero-diagnostic bsc build, staged class map, staged launch hook, staged-tree
location + constructor convictions incl. probes B/D, empty-plan fail-loud) are
what can be proven without hardware, and all of them are green. What this
class of defect teaches: a grep on generated config proves the PLAN exists, not
that the DEVICE CAN LOAD IT — location and resolvability of the staged classes
are now themselves convictions.
