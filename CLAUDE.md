# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A native Roku (BrightScript + SceneGraph XML) client for the Phlix Media Server. There is no on-device compiler; the channel code only executes when packaged and sideloaded onto a Roku device. The host side is real code too: Node gate scripts (`scripts/*.mjs`, `tests/scripts/*.mjs`) and a headless BrightScript runner (`tests/scripts/run-headless-unit.mjs`). Treat the packaging toolchain as a thin wrapper around `zip` + curl: install goes to the dev installer on port 80 (`/plugin_install`, HTTP digest), while port 8060 is the Roku ECP API only (launch/keypress/query).

## Commands

The `Makefile` is the canonical workflow surface. `package.json` aliases only a subset of it for `npm`-aware tooling: `test`/`test-unit`/`test-integration`/`lint-fix`/`validate`/`validate-manifest`/`check`/`package` shell out to `make`, while `npm run lint` runs `bsc` directly (not `make lint`) and `audit`/`audit-self-test`/`test-audit-gate` run the audit-gate scripts directly. Gates with no npm alias at all — `make bslint`, `make validate-routes`, `make validate-xml`, `make verify-runtime`, `make check-strict`, `make package-signed`, and the device targets (`install`/`launch`/`stop`) — must be invoked via `make`. There is no Node code in the channel itself, but Node host scripts (gates, headless runner) do exist and are real code.

| Command | What it actually does |
|---|---|
| `make package` | Runs `_update-manifest` first (`scripts/derive-version.sh` rewrites `major_version`/`minor_version`/`build_version` into `build/manifest`), then stages `source components images locale` + that version-injected manifest under `build/pkg-stage/` and zips it C-sorted via `zip -X` so builds are reproducible — the archive root is `manifest` + the four trees (`locale/` omission convicts CHECK 61 R3). That zip is the entire build artifact. ⚠️ **Omitting `components` ships a UI-less channel** — the entire SceneGraph UI lives in `components/`, so a zip without it produces a black screen on the device. |
| `make package-signed` | Runs `scripts/package-signed.sh` to build a signed store-submission package — see `docs/publishing.md`. |
| `make install ROKU_IP=… ROKU_DEV=… ROKU_PASSWORD=…` | Packages, then POSTs the zip to the device's dev-mode installer — `http://$ROKU_IP/plugin_install` (port 80, HTTP digest; the request rides `curl --config -` on stdin, never argv). `:8060` is ECP only (launch/keypress/query) [review CR-3]. |
| `make launch` / `make stop` | ECP keypress/launch calls — also need `ROKU_IP` etc. |
| `make lint` | Runs `npx bsc --project bsconfig.json` (brighterscript type-check). This IS a hard gate — it exits non‑zero on any diagnostic (type error, missing field, malformed XML/component pairing). The old grep-script description is stale. |
| `make bslint` | Runs `npx bslint --project bsconfig.json` (brighterscript style linter). A separate hard gate from `make lint` — exits non-zero on any error or warning. |
| `make test` / `make test-unit` / `make test-integration` | With `ROKU_HOST` (or `ROKU_TEST_HOST`) set, drive `rooibos` (`npx rooibos-roku`) on the device. Without one, `make test` / `make test-unit` run the device-free headless BrightScript gate (`node tests/scripts/run-headless-unit.mjs`) — a real test runner where red exits red, not a lint-substitute (M-ROKU-18). `make test-integration` needs hardware: without a host it prints the reason and **exits 2** — the leg's own shell exits 1, but GNU Make reports any failed recipe with its own status 2, and the `npm run test-integration` alias propagates that 2. Proof recital (measured at 2c1b592, GNU Make 4.3, no `ROKU_HOST`/`ROKU_TEST_HOST`): make prints `make: *** [Makefile:304: test-integration] Error 1` (the leg's own `exit 1`, wrapped), and both `make test-integration` and `npm run test-integration` return rc=2. Code against 2, not 1: the leg cannot be normalized to exit 1, because make's failure status is fixed at 2 — so this sentence is the pinned truth. |
| `make validate-routes` | S280 route gate — `node tests/scripts/verify-route-manifest.mjs` scans every URL the client can issue and compares it **tuple-exact** against the vendored `tests/fixtures/server-route-manifest.json`, then re-runs with `--self-test` to prove it can still go red. |
| `make validate-manifest` / `make validate-xml` | Greps `manifest` for required keys; `scripts/validate-xml.sh` checks every `components/*.xml` contains `<?xml` + `</component>` and **fails loudly if it discovers zero files** (no vacuous green). Both `exit 1` on failure. |

Running a single test: there is no host runner — `rooibos --group unit` / `--group integration` still need `ROKU_HOST`. Otherwise sideload the package and invoke the test from the device (via the developer portal or telnet console on port 8080).

### CI caveat

`lint.yml` runs `bsc`, `bslint`, `validate-xml`, and `verify-runtime` as hard gates — no `|| true`. `test.yml` runs the headless unit gate (`node tests/scripts/run-headless-unit.mjs`, unconditional — it needs no device), then `make lint`, `make validate-routes`, `make validate-manifest`, and `make check-strict`. (`check-strict` is the gate: plain `make check` only prints prerequisite WARNINGs and exits 0 — never red. `check-strict` re-runs `check` and fails on any WARNING.) The on-device rooibos run is the maintainer's manual path, not a CI step. Don't trust CI alone — verify by sideloading.

## Automated Quality Gates

> ⚠️  `bsc` green does not mean the code runs. It validates syntax, XML/component pairing, and type signatures — NOT:
> 1. Whether node field names actually exist on the declared node type
> 2. Whether the code path is reachable on the render thread vs Task thread
> 3. Whether runtime errors like &hEC (dot operator on non-object) or &hF4 (member function not found) will occur
> 4. Whether an observer callback name actually resolves in the component's scope

These commands are run in CI and must pass before merging:

- `npx bsc --project bsconfig.json` — brighterscript type-check (zero diagnostics required)
- `make verify-runtime` — the runtime-defect check suite, one leg per registered CHECK (`scripts/verify-runtime.sh`; CHECK 26 pins the API-envelope unwrap choke — see `docs/api-envelope.md`); hard CI gate in lint.yml and package.yml
- `make validate-routes` — S280 route gate: every issued URL is tuple-exact against `tests/fixtures/server-route-manifest.json`; hard CI gate in test.yml
- `make validate-manifest` — manifest has required fields
- `make validate-xml` — all XML files are valid SceneGraph documents (`scripts/validate-xml.sh`; a zero-file discovery is a hard fail, never a vacuous pass — red-leg in `tests/scripts/verify-runtime-portable.sh` leg 13)
- `make lint` — runs bsc, the actual hard gate
- `make bslint` — runs bslint, a separate hard style gate (zero errors/warnings required)

## Architecture

### Layering

```
source/main.brs            → boots an roSGScreen, instantiates the PhlixApp scene, runs the message loop
components/*.{brs,xml}      → SceneGraph scenes + Task nodes (PhlixApp, Connect, Login, ServerPicker, Home, Library, Detail, Player, Recommendations, ApiTask, SyncPlayTask, HubCommandTask, ToastScene, …)
source/lib/*.brs           → pure BrightScript modules, all using the factory-object pattern (15 live files, incl. SyncPlayProtocol, ToastManager, MusicQueue; removals live in the historical notes below, not in this inventory)
locale/en_US/strings.json  → base-locale user-facing strings (see docs/i18n.md)
```

> The old `source/hub/` (`HubAuth.brs`, `HubConfig.brs`), `source/views/HubSettings.brs`, and
> `source/player/HlsPlayer.brs` were **deleted in F12b** — they were dead code targeting a wrong,
> never-wired hub contract (a `/api/v1/relay/{id}` path that does not exist). Hub support now lives
> in `AppContext.brs` + `ServerPickerScene` (see "Boot / connection gate" below). Don't resurrect
> those files or their guessed envelope shapes.

Each scene is an XML file declaring nodes + interface fields, paired with a `.brs` file implementing `Init`, `OnKeyEvent`, and field observers. Two navigation patterns coexist:

- **Bootstrap scenes** (Connect, Login, ServerPicker, Home) are managed by `Show*` methods
  and `On*` handlers. They are direct children of `m.top` added via `CreateObject` + `m.top.Append`
  and removed via explicit `RemoveChild` in transition handlers.
- **Pushed screens** (Library, Detail, Player, Search, etc.) use the screen stack:
  `PushScreen(nodeType, params)` creates/registers/pushes, `PopScreen()` removes/top pops,
  and the **`requestClose` contract** (see `PhlixApp.brs` and `docs/navigation.md`).

### Factory pattern for lib modules

Every file in `source/lib/` exposes a single `PascalCase` factory function that returns an object literal containing both state and methods (closing over `m`). Example: `ApiClient(baseUrl)` returns `{ baseUrl, token, sessionId, setToken: function(...), … }`. There are no classes. To add functionality, extend the returned object literal, not a prototype.

`ApiClient` is the single chokepoint for all HTTP to the Phlix server — every endpoint goes through its internal request transport, which builds `url = m.baseUrl + "/api/v1" + path` (so `baseUrl` is the bare origin, **without** the `/api/v1` prefix). It also reaches into `Storage` (the registry-backed key/value module) to persist `auth_token`, `refresh_token`, and `session_id`. The one exception is `probeHealth()`, which hits `{baseUrl}/health` directly (NOT `/api/v1/health`) — it is used by the first-run Connect flow to verify a candidate URL is reachable before persisting it.

**Storage per-thread cache coherence law (roku-081):** the `Storage` singleton rides `GetGlobalAA()` and is therefore **per-thread** — a writer flushes then re-reads through its own instance, and any reader that must observe another thread's writes invalidates first (`ResetCachedStorage(false)` at Task entry, `invalidate()` per key); there is no push coherence across threads, so a fresh cross-thread read is guaranteed only after the writer's `Flush` *and* the reader's invalidation (full law in the `GetStorage` docblock, `source/lib/Storage.brs`).

In **hub mode** the media `ApiClient`'s `baseUrl` is the relay base `{hub}/api/v1/servers/{id}/proxy` (from `GetMediaBaseUrl()`), so the same transport produces `{hub}/api/v1/servers/{id}/proxy/api/v1{path}` — the hub captures the trailing `api/v1{path}`, re-anchors it as `/api/v1{path}`, and tunnels it to the server. The existing Bearer-send is correct as-is (the hub token *is* the relay auth); no transport change was needed for relay routing. `getMyServers()` (`GET /me/servers`) was added for hub detection / the server picker.

The manager layer is thin and partially retired: `SessionManager`, `LibraryManager`, and `TaskManager` were deleted in R7.5 and are gone; what remains is `AuthManager` (wraps auth token state over `ApiClient`). Historical note: the `SyncPlayManager` line was **DEAD PATH — not wired into the shipped UI** — it and its never-instantiated `components/SyncPlayScene.brs` were removed in S-roku-52, so no `SyncPlayManager.brs` ships under `source/lib/`; the live co-watch flow is PlayerScene's overlay driving `components/SyncPlayTask`. The live law (M-ROKU-55): **scenes dispatch through `ApiTask` ops** (`task.request = { op: ..., ... }` off the render thread), **`AuthManager` wraps auth token state**, and **`AppContext` (`source/lib/AppContext.brs`) owns connection state** (server URL, connection kind, relay base). Do not let scenes call `ApiClient` transport methods directly — that bypasses the task threading model; `PhlixApp` keeps the shared `m.api`/`m.auth` handles for the auth ceremony and rebuilds, not as a scene-facing path.

### Boot / connection gate

`main.brs` boots the `PhlixApp` scene. `PhlixApp.Init` builds the shared `m.api = GetApiClient()` + `m.auth = AuthManager(m.api)` pair (hub mode also builds `m.hubApi`/`m.hubAuth` at connect detection), then gates on whether a server has been chosen: `if not IsServerConnected()` → `ShowConnect()`, else it branches on **connection kind**. `IsServerConnected()` (in `source/lib/AppContext.brs`) just checks that the persisted `server_url` is set and non-empty.

On first run that path is `ShowConnect()` → the user picks a server on `ConnectScene` → on success `OnConnected()` removes the Connect scene, rebuilds `m.api`/`m.auth` (the shared `ApiClient` + `AuthManager` pair — the retired `m.session`/`m.library` handles have no successors) against the now-connected `server_url`, then fires `StartAuthCheck()` (same async pattern as the boot flow below).

#### Async boot auth (R1.1)

When a server is already connected, `PhlixApp.Init` immediately shows a loading
label (`bootLoadingLabel`) and fires session validation on an `ApiTask` (off the
render thread) with a **20-second scene-level timeout**:

- **Direct mode** → `StartAuthCheck()` → `ApiTask` `checkAuth` op → `GetApiClient().restoreSession()` + `GET /auth/me`.
- **Hub mode** → `StartHubAuthCheck()` → `ApiTask` `checkAuthHub` op → `GetHubApiClient().restoreSession()` + `GET /auth/me` (bare hub URL, **not** the relay, because the relay's `/auth/me` is the server's perspective on the hub user and is unreliable).

Four distinct outcomes per mode:
1. Authenticated → `ShowHome()`
2. Not authenticated / server error → `ShowLogin()`
3. Hub mode only: authenticated + no `active_server_id` → `ShowServerPicker()`
4. Timeout already fired → response ignored; the error UI is already shown.

On timeout, `OnAuthTimeout()` shows the `bootErrorGroup` (error label + retry button)
and increments a retry counter. After ≤ 3 retries the message is "Can't reach the
server"; after > 3 it is "Unable to connect after multiple attempts". The retry
button re-fires `StartAuthCheck()`.

The boot UI nodes (`bootLoadingLabel`, `bootErrorGroup`, `bootErrorLabel`,
`bootRetryButton`) are declared as children in `PhlixApp.xml` and referenced by
`FindNode` in `Init`. The `bootRetryButton` observer is registered lazily on first
display of the error group so that timeout-triggered and manually-triggered error
states both wire the same handler.

#### Async login flow (R1.2)

`LoginScene.OnLoginPressed` mirrors the async boot-auth pattern:
1. **Render-thread feedback first** — button disabled, status label set before any I/O.
2. **Task dispatch** — `ApiTask` with `login` op, observed on `response` field.
3. **`OnLoginResponse`** — `ok: true` chains `getMyServers`; `ok: false` shows error + `ReEnableButton()`.
4. **`ReEnableButton()`** is the mandatory teardown on every failure branch — no exceptions.

#### Hub vs direct (F12b)

The connect URL may be a **direct Phlix server** or a **Phlix Hub** — both expose `/health` and `POST /api/v1/auth/login`, so connect + login are identical. `AppContext.brs` persists `connection_kind` (`"hub"`/`"direct"`; absent/unrecognized → `"direct"`) and, in hub mode, `active_server_id` + `active_server_name`.

- **Detection** happens **after login**: `LoginScene` calls `GET /api/v1/me/servers`; a `{servers:[…]}` array → hub (sets `connection_kind="hub"`, fires `hubDetected`); 404 / no array → direct (`connection_kind="direct"`, fires `loginSucceeded`).
- **Server picker.** On `hubDetected`, `PhlixApp` shows `ServerPickerScene` (one-shot `getMyServers` via `ApiTask`). Picking persists `active_server_id`/`active_server_name`, fires `serverPicked`, and `PhlixApp.OnServerPicked` **rebuilds `m.api`/`m.auth`** so they bind to the relay base.
- **Relay-base `GetApiClient`.** `GetApiClient()` binds to `GetMediaBaseUrl()` (was `GetServerUrl()`). `GetMediaBaseUrl()` returns `{hubUrl}/api/v1/servers/{activeServerId}/proxy` **only** when `connection_kind="hub"` AND `active_server_id` is non-empty; otherwise it falls back to the bare `GetServerUrl()`. So in hub mode every scene/`ApiTask` transparently routes through the hub relay (the **hub** Bearer is the relay auth — the hub strips client auth, verifies ownership, injects `X-Phlix-Relay-User`), and **direct mode is byte-unchanged**. The fallback is what lets login and the `/me/servers` probe hit the bare hub URL before a server is picked.
- **Hub-scoped calls use `GetHubApiClient()`** (bare hub URL + restored token), NOT `GetApiClient()`. Boot session-validation in hub mode runs `GetHubApiClient()` + `AuthManager.checkAuth()` (so `/auth/me` hits the hub, not the relay where it is unreliable): valid + server picked → `ShowHome()`; valid + no server → `ShowServerPicker()`; else `ShowLogin()`.
- **Logout** clears `connection_kind`/`active_server_id`/`active_server_name` but **keeps** `server_url`.
- **Logout order guarantee (R1.3):** `OnLogout` clears all six registry keys
  (`auth_token`, `refresh_token`, `session_id`, `connection_kind`, `active_server_id`,
  `active_server_name`) synchronously on the render thread **first**, then navigates to
  `ShowLogin()`, then fires the `ApiTask` `logout` op off-thread. This order ensures local
  state is committed before the async server call fires, so a rapid re-login on the same
  device cannot observe stale session data.

### SyncPlay / Watch Together (F13)

SyncPlay is a hand-rolled RFC6455 WebSocket client built **to the shipped phlix-server `:8097`
SyncPlay worker contract** (server `src/Server/WebSocket/Workers/SyncPlayWorker.php`, live on
`origin/master`; the two-entry `bearer, <jwt>` dual-carrier law landed in phlix-server `424c14d0`
and this client flipped to it in `07eef68` via `BearerSubprotocolOffer` at
`BearerSubprotocolOffer` in `source/lib/SyncPlayProtocol.brs` (`:309` at that commit; the live file is cited by function name only — repo drift law: name > number, grep `BearerSubprotocolOffer`) — see the two hard facts below), and it is
**device-unverifiable** (bsc + review only). Two new files plus an additive overlay:

- `source/lib/SyncPlayProtocol.brs` — a **pure** factory (no I/O, no UI): RFC6455 framing
  (`BuildClientFrame`/`BuildTextFrame`/`ParseFrames` with masked client frames + buffered decode;
  BrightScript has no infix `xor`, so masking uses a composed `XorByte` helper), the WebSocket
  handshake helpers (we send a valid random `Sec-WebSocket-Key` and the handshake is **fail-closed**: the
  `101` is accepted only when `Sec-WebSocket-Accept` matches the expected hash, any missing/mismatched
  value tears the socket down — see `VerifyHandshakeAccept` in `SyncPlayProtocol.brs`), the **FLAT** `syncplay_*` codec (`Encode`/`Decode`;
  payload fields at the top level, `protocol_version:1`, ms `timestamp`), and the NTP TimeSync
  (weighted-mean offset, variance-<50 stability, drift EMA clamped `[0.99,1.01]`). Module-level
  `NowMs() as LongInteger` uses a `1000&` literal to avoid 32-bit overflow on `seconds*1000`.
- `components/SyncPlayTask.{xml,brs}` — a long-lived `Task` (`functionName="RunSocket"`) that owns
  the `roStreamSocket`. Socket I/O **must** be off the render thread: one shared `roMessagePort`
  receives both `roSocketEvent` and the scene→task `command` `roSGNodeEvent`; a `wait(4000,port)`
  returning `invalid` is the tick that sends a `time_ping`. Only assocarray/string/number cross the
  Task↔scene boundary — the Task reads `config`/`command` and writes `event`/`connectionState`, never
  touching UI nodes. Because component scope does not auto-include `pkg:/source`, its XML carries the
  full `<script>` closure (Storage, Utilities, SyncPlayProtocol, own `.brs`; AppContext/ApiClient are deliberately excluded per `SyncPlayTask.xml`).
- `components/PlayerScene.{xml,brs}` — the **only** place playback control lives, so SyncPlay is an
  additive "Watch Together" overlay there (LabelList of groups + Create/Leave + status). It is opened
  by the Options (`*`) key and **lazily** creates the `SyncPlayTask` + group-list `ApiTask` on first
  open, so the default playback path is byte-unchanged when the overlay is never opened. Inbound host
  play/pause/seek are applied to the local `Video` node drift-corrected (ms→s) and echo-suppressed by
  `your_id`; when this device is the host, local play/pause/seek (at the user-input layer only — not
  from `OnPlayerStateChange`, to avoid feedback loops) are broadcast.
- `ApiClient.getSyncPlayGroups()` → `GET /api/v1/syncplay/groups` (whole `{groups}` envelope, not
  unwrapped) feeds the overlay list so no group id is typed on the TV; create/join/leave go over WS.

  > **Note:** The documentation was vindicated — commit `608141d` regressed the code to use `/syncplay/rooms`
  > instead of `/api/v1/syncplay/groups`, and R4.1's static checks now guard it. The docs were right;
  > the code was wrong.

**Two hard facts to keep in docs/code:**

- **`ws://` only — this build ships no `wss://` path.** `roStreamSocket` is plaintext TCP with
  **no TLS**, so this hand-rolled client speaks `ws://` only — a BUILD limitation, not a platform
  one: Roku's TLS client socket `roSecureSocket` exists and a wss migration stays a DEFERRED arm
  (M-ROKU-22 truth-rotation; docs/static-checks.md, Check 46 scope note). Custody rests on the
  refusal law, not on a transport that cannot do TLS: an `https://` server origin is refused
  before the credential is even read (`SyncPlayWsRefusedForOrigin`). The scene derives
  `ws://<host>:8097/syncplay` from `GetServerUrl()` (port forced to `8097`) and the JWT rides the
  **two-entry bearer subprotocol** handshake header
  (`Sec-WebSocket-Protocol: bearer, <jwt>` — server law since phlix-server `424c14d0`; the legacy
  `?token=` query is accepted server-side only transitionally for older builds). It only works
  against a Roku-reachable **plaintext** `:8097` (LAN / documented exposure).
- **Hub mode is disabled.** The hub relay is HTTP-only (strips `Upgrade`), so SyncPlay refuses to
  open in hub mode with a message. Direct mode (`GetConnectionKind()<>"hub"`) only.

> The pre-F0b Roku client targeted an Emby-style API (an `ApiClient.deviceProfile` blob plus routes like `/Items/{id}/PlaybackInfo`). F0b removed the device profile and migrated the client to the canonical Phlix `/api/v1` API; there is no device-profile negotiation any more. Treat any lingering Emby-route references in older docs/comments as stale.

## BrightScript conventions used in this repo

These are conventions upheld by code review, not by the build gates — `make lint` is only `bsc` and greps nothing (structural laws have their own CHECK legs in `make verify-runtime`); follow them so existing code stays consistent.

- **PascalCase** for functions/subs and filenames; **camelCase** for variables and SceneGraph node IDs; `UPPER_SNAKE` for constants.
- Type every parameter and return: `function GetUserById(id as String) as Object`.
- `invalid` is the null. Always guard before use: `if user <> invalid then …`. Functions that fetch data return `invalid` or `{}` on failure rather than throwing.
- `print` is the only logging primitive on-device. No gate enforces print hygiene: `make lint` (`bsc`) checks nothing about prints, and `bslint.json` deliberately sets `"no-print": "off"` — prints are permitted by the style gate. `console.log` is not BrightScript at all, so there is no lint rule against it (the old "make lint rejects console.log" claim was a myth; see `docs/debugging.md`, "Temporary debug output"). Leaving prints in production code is a code-review convention, not a build failure — still leave production code free of speculative debug prints.
- Don't introduce hardcoded server URLs or credentials — the server URL is entered on the first-run **Connect screen** (`ConnectScene`, which normalizes the input and probes `GET {url}/health`) and is persisted via `Storage` under the `server_url` key. The boot flow gates on it (`PhlixApp.Init` → `IsServerConnected()` → `ShowConnect()` when unset). The login screen only collects username/password.

## When editing scenes

- Component XML and its `.brs` are coupled by file name and the `<script uri="…">` tag — rename both together.
- **Pushed screens** (any scene opened via `PushScreen`, i.e. on top of Home) **must**
  declare `<field id="requestClose" type="boolean" alwaysNotify="true" />` in their `<interface>`.
  This is how a scene closes itself without knowing its parent. Do not call `m.top.Close()`
  — that method does not exist on `Scene`/`Group` nodes and throws `&hF4`.
- Observers registered with `ObserveField` must be paired with `UnObserveField` when the scene tears down, or they leak.
- **3-outcome task response observer** — when a scene fires a `Task` and
  observes its `response` field, always handle all three logical outcomes:
  1. `ok: true` → success path.
  2. Auth/401 failure → dedicated auth-error path (e.g. session expiry overlay).
  3. Other failure → increment failure counter, warn after N consecutive
     failures (`m.progressFailuresBeforeWarning = 3`).
  Always pair `ObserveField` with `UnObserveField` in the scene's teardown
  path (e.g. `ClosePlayer`) so observers do not outlive the scene.
- Focus management is explicit: `SetFocus(true)` only on the currently-visible interactive node. Multiple `SetFocus` calls in one frame fight each other. `PopScreen` calls `SetFocus(true)` on the newly-exposed node automatically.
- **Busy-guard on Task nodes** — when starting a `Task` node with `control = "run"`, always
  guard first. Two policies are in use:
  - **Replace** (`ReportProgress`): if `m.state = "run"`, overwrite the in-flight job — use
    `if m.state <> "run" then m.state = "run" : m.top.control = "run" : end if`.
  - **Skip-if-busy** (`OnTranscodePollFire`): if `m.state = "run"`, silently return — use
    `if m.state = "run" then return else m.state = "run" : m.top.control = "run" : end if`.
  Unguarded `control = "run"` is caught by CHECK 11 in `make verify-runtime`.
- **XML chrome strings** — any non-empty `title=`/`text=` literal in `components/*.xml` must be an
  `en_US` catalog value on a node with an `id`, overridden in the paired `.brs`'s `ApplyXmlChrome()`
  (called from `Init`) via `findNode("<id>")` + `Translate("<key>")` — CHECK 25 fails anything else.

## Reference docs already in the repo

- `README.md` — install/sideload procedure, full API endpoint table, remote-button mapping.
- `DEVELOPER.md` — extensive coding conventions, scene-graph patterns, mocking patterns for tests. Consult before writing new patterns from scratch.
- `docs/debugging.md` — telnet debugging guide with the full error dictionary (`&hEC`, `&hF4`, silent no-ops, etc.) and ECP endpoints.
- `docs/architecture-apitask.md` — ApiTask op-dispatch threading model, response envelope, and scaling notes.
- `docs/api-envelope.md` — THE API ENVELOPE LAW: `ApiClient.request()` returns the transport envelope `{status, ok, data, error}`; the server payload rides at `.data`; unwrap exactly once via `UnwrapApiEnvelope()`/`ApiTask`'s `ApplyEnvelope()` and honor `ok` — CHECK 26 enforces it. Binding for every response reader.
- `docs/static-checks.md` — the `make verify-runtime` checks (the register in that file is the single authority for the count and the per-check rows; this line deliberately restates no number), their CI wiring, and the `tests/scripts/verify-runtime-portable.sh` regression test.
- `docs/i18n.md` — the `locale/en_US/strings.json` catalog, the flattened-key convention, and how CHECK 19–CHECK 25 enforce it (incl. the `ApplyXmlChrome()` markup pass).
- `docs/publishing.md` — `make package-signed` and the store-submission steps.

<!-- caliber:managed:pre-commit -->
## Before Committing

**IMPORTANT:** Before every git commit, you MUST ensure Caliber syncs agent configs with the latest code changes.

First, check if the pre-commit hook is already installed:
```bash
grep -q "caliber" .git/hooks/pre-commit 2>/dev/null && echo "hook-active" || echo "no-hook"
```

- If **hook-active**: the hook handles sync automatically — just commit normally. Tell the user: "Caliber will sync your agent configs automatically via the pre-commit hook."
- If **no-hook**: run Caliber manually before committing:
  1. Tell the user: "Caliber: Syncing agent configs with your latest changes..."
  2. Run: `caliber refresh && git add CALIBER_LEARNINGS.md CLAUDE.md .claude/ 2>/dev/null`
  3. After it completes, briefly tell the user what Caliber updated. Then proceed with the commit.

**Valid `caliber refresh` options:** `--quiet` (suppress output) and `--dry-run` (preview without writing). Do not pass any other flags — options like `--auto-approve`, `--debug`, or `--force` do not exist and will cause errors.

**`caliber config`** takes no flags — it runs an interactive provider setup. Do not pass `--provider`, `--api-key`, or `--endpoint`.

If `caliber` is not found, tell the user: "This project uses Caliber for agent config sync. Run /setup-caliber to get set up."
<!-- /caliber:managed:pre-commit -->

<!-- caliber:managed:learnings -->
## Session Learnings

Read `CALIBER_LEARNINGS.md` for patterns and anti-patterns learned from previous sessions.
These are auto-extracted from real tool usage — treat them as project-specific rules.
<!-- /caliber:managed:learnings -->

<!-- caliber:managed:model-config -->
## Model Configuration

Recommended default: `claude-sonnet-4-6` with high effort (stronger reasoning; higher cost and latency than smaller models).
Smaller/faster models trade quality for speed and cost — pick what fits the task.
Pin your choice (`/model` in Claude Code, or `CALIBER_MODEL` when using Caliber with an API provider) so upstream default changes do not silently change behavior.

<!-- /caliber:managed:model-config -->

<!-- caliber:managed:sync -->
## Context Sync

This project uses [Caliber](https://github.com/caliber-ai-org/ai-setup) to keep AI agent configs in sync across Claude Code, Cursor, Copilot, and Codex.
Configs update automatically before each commit via `caliber refresh`.
If the pre-commit hook is not set up, run `/setup-caliber` to configure everything automatically.
<!-- /caliber:managed:sync -->
