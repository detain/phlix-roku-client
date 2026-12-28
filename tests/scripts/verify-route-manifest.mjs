#!/usr/bin/env node
/**
 * S280 — roku client route gate (the BrightScript mirror of mobile's
 * `src/api/test/routeManifest.gate.test.ts`).
 *
 * WHAT IT PINS: every URL phlix-roku-client can put on the wire THROUGH THE
 * SCANNED HTTP HELPERS (ApiClient's request/sendRaw/sendRawWithDeviceId and
 * ApiTask, plus the declared RAW_SITES) is tuple-exact
 * against the VENDORED phlix-server route manifest
 * (`tests/fixtures/server-route-manifest.json`, a byte-for-byte copy of
 * `@phlix/contracts` `dist/server-route-manifest.json`). Current currency:
 * contracts tag v0.5.10 (tag peel 56d3b7fe9b8dc081b57f1ae639d22adc955415ab) —
 * regen #43 at phlix-server `7c78e57a4ffe3ac459ad3568df9fd718a20b2aab`, 436
 * tuples, re-vendored byte-for-byte by S-ctr-019 (2026-12-28, run d28ctr03);
 * the +18 over the prior era (livetv rails ×9, people ×2, lyrics, readiness,
 * auth password legs ×2, playlists import/export ×2, admin plugins jobs) are
 * additions-only server routes this client does not issue, so every
 * tuple-exact, ABSENT-from-manifest and coverage pin re-verified green on the
 * new bytes. The previous currency was the 418-tuple era: contracts master
 * `6335d818de3af78804e6af98a64421f928e08edb` (untagged regen at phlix-server
 * `413765b6d4385a3445ac1dddbc4ced16e0e281f6`, md5 c2111cd3…, later released
 * as tag #v0.5.8 and superseded in turn by #v0.5.9's provenance-only regen
 * `626e475b…`/418 @ `262f01d3` — none of those bytes ever rode this gate).
 * The two address classes the HTTP manifest CANNOT own are declared, not
 * hidden (M-ROKU-13): HUB_SITES (hub-registry paths — asserted ABSENT from
 * the server manifest, the same staleness law as PARTITIONED) and WS_SITES
 * (WebSocket transport upgrades on :8097/:8804 — a syncplay dial is not a
 * route tuple, ever). Anything else that starts issuing URLs must join one
 * of these lists or the scan.
 * The expected set is
 * derived from the SERVER side only — a check derived from its subject
 * self-adjusts and passes every defect it exists to catch, which is exactly
 * why S264/S276/S279 shipped in three repos before anyone pinned anything.
 *
 * MATCHING IS EXACT, NEVER SUBSTRING: segment-wise against the server
 * templates, where `{param}` spans exactly ONE path segment — so
 * `/api/v1/media/{id}` can never absorb `/api/v1/media/{id}/markers`
 * (sibling-wildcard absorption).
 *
 * NON-VACUITY: the exact scanned-site count, the per-file counts, and the
 * provenance sha are pinned in CHECK COUNTS below. Add a request site without
 * it being served and this exits 1 naming it; change coverage and the counts
 * move; run `--self-test` to see the planted-unserved URL go RED on demand.
 *
 * REGISTRATION (M-ROKU-41 / S-roku-036): a pinned count proves the scanner saw
 * the same number twice, not that it saw the CLIENT. The CHECK COUNTS pin is
 * self-referential in exactly one direction — a call shape this file's
 * line-anchored regex cannot parse never moves the count, so the pin keeps
 * reciting the scanner's own eyesight as if it were the endpoint set. The
 * REGISTRATION CENSUS below closes that: it counts the wired sites by an
 * INDEPENDENT derivation (whole-file text, loose helper+verb pattern, comment
 * lines dropped) and convicts any disagreement with what `scan()` registered,
 * per file and in total. The `--self-test` leg carries the matching plant: a
 * verb-on-its-own-line call the scanner must miss and the census must catch —
 * if both derivations miss it, the census is the scanner's twin and proves
 * nothing, which is the defect this leg exists to catch.
 *
 * RUN:  node tests/scripts/verify-route-manifest.mjs [--self-test] [--quiet]
 * CI:   `make validate-routes` AND the named route-gate self-test leg in
 *       .github/workflows/test.yml (that leg spells this file's path so a grep
 *       of the workflows finds the scanner by name, and deleting it reddens CI
 *       without leaning on the Makefile indirection).
 *
 * @copyright 2026 Joe Huss <detain@interserver.net>
 * @license MIT
 */

import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const MANIFEST_FILE = path.join(REPO, 'tests', 'fixtures', 'server-route-manifest.json');
const QUIET = process.argv.includes('--quiet');
const SELF_TEST = process.argv.includes('--self-test');

// Currency is pinned by PROVENANCE_SHA + TOTAL_TUPLES below: the manifest load
// check CONSUMES both, so a stale re-vendor reddens this gate. M-ROKU-41
// (S-roku-036) retired the CS46_CURRENCY_TOKEN constant that lived here (last
// value CS49REVENDORPINQ7T5, rotated with the 6335d81 byte-for-byte re-vendor
// of 2026-11-11, replacing the CS48REVENDORPINQ7T4 v0.5.6-era value): grep
// proved zero consumers — a rotation belt nothing reads is a dead constant
// pretending to guard, and the fixture is a byte-for-byte copy of the
// contracts dist, so there is nowhere external for the token to survive in.

const PROVENANCE_SHA = '7c78e57a4ffe3ac459ad3568df9fd718a20b2aab';
const TOTAL_TUPLES = 436;

/**
 * Sites the scanner DELIBERATELY does not check against the server manifest,
 * each with an enforced reason. Every entry is triple-guarded:
 *  1. the gate does not fail on it (it targets a different registry/transport),
 *  2. the path is asserted ABSENT from the server manifest — if the server
 *     ever registers it, this reds and the partition must be re-drawn,
 *  3. the count and file are pinned so a silent new exception cannot appear.
 */
const PARTITIONED = [
  {
    file: 'source/lib/ApiClient.brs',
    method: 'GET',
    path: '/api/v1/me/servers',
    reason:
      'getMyServers() targets the HUB origin (its own docblock: "Exists ONLY on a hub; a DIRECT server has no such route") — hub registry, not server ROUTE_MANIFEST',
  },
];

/**
 * Raw-transport sites checked OUTSIDE the /api/v1 concat rule (the rule is
 * baked into ApiClient.sendRaw, so these bypass it and match the manifest by
 * their bare path).
 */
const RAW_SITES = [
  {
    file: 'source/lib/ApiClient.brs',
    method: 'GET',
    path: '/health',
    via: 'probeHealth() builds m.baseUrl + "/health" directly (public unauthenticated probe, registered at the server root)',
  },
];

/**
 * Hub-registry sites (M-ROKU-13). These URLs exist in the HUB's route space,
 * which this repo does not vendor a manifest for. They are DECLARED here —
 * never silently outside the scan — and triple-guarded like PARTITIONED:
 *  1. the literal must still be present in the named file (survival),
 *  2. the path must be ABSENT from the vendored SERVER manifest (a stale
 *     hub-claim reds the moment the server registers it — re-draw then),
 *  3. the list itself is count-pinned in the summary line.
 */
const HUB_SITES = [
  {
    file: 'components/HubCommandTask.brs',
    method: 'POST',
    path: '/api/v1/me/servers/{P}/relay-token',
    literals: ['"/api/v1/me/servers/"', '"/relay-token"'],
    reason: 'relay-token mint rides the hub JWT against the hub origin (roUrlTransfer direct, SetUrl-built at HubCommandTask.brs:193) — hub registry namespace, not the server ROUTE_MANIFEST',
  },
];

/**
 * WebSocket transport dials (M-ROKU-13): a syncplay upgrade is not a route
 * tuple on ANY HTTP manifest; declared for the same reason HUB_SITES is.
 * Survival-pinned to the files that still spell them.
 */
const WS_SITES = [
  {
    file: 'components/SyncPlayTask.brs',
    url: '"/syncplay"',
    via: 'path literal (SyncPlayTask.brs:61) dialed through BuildHandshakeRequest to the plaintext :8097 worker — transport upgrade, never an HTTP tuple',
  },
  {
    file: 'components/HubCommandTask.brs',
    url: '"/syncplay/"',
    via: 'relay dial ("/syncplay/" + serverId, HubCommandTask.brs:185) to the hub :8804 listener — hub transport, never an HTTP tuple',
  },
];

function fail(msg) {
  console.error(`FAIL: ${msg}`);
  process.exitCode = 1;
}

// ── manifest load + provenance ───────────────────────────────────────────────
if (!existsSync(MANIFEST_FILE)) {
  fail(`vendored manifest missing at ${path.relative(REPO, MANIFEST_FILE)}`);
  process.exit(1);
}
const manifest = JSON.parse(readFileSync(MANIFEST_FILE, 'utf8'));
if (manifest.provenance?.serverSha !== PROVENANCE_SHA) {
  fail(
    `vendored manifest provenance sha is ${manifest.provenance?.serverSha}, expected ${PROVENANCE_SHA} ` +
      `(re-vendor byte-for-byte from @phlix/contracts dist/server-route-manifest.json)`,
  );
}
if (manifest.routes?.length !== TOTAL_TUPLES || manifest.provenance?.total !== TOTAL_TUPLES) {
  fail(`vendored manifest has ${manifest.routes?.length} routes, expected ${TOTAL_TUPLES}`);
  process.exit(1);
}

const ROUTES = manifest.routes;

function isParamSegment(segment) {
  return /^\{[^{}]*\}$/.test(segment);
}

/**
 * Segment-EXACT serve test: equal segment counts; a server `{param}` covers a
 * client segment of any kind (literal or `{param}`); two literals must be
 * equal; a client `{param}` is NEVER matched by a server literal (the
 * interpolated value varies at run time). No substring, no prefix, ever.
 */
function served(method, clientPath) {
  const clientSegments = clientPath.split('/');
  return ROUTES.some(
    ([verb, template]) => {
      if (verb !== method) return false;
      const serverSegments = template.split('/');
      if (serverSegments.length !== clientSegments.length) return false;
      return serverSegments.every(
        (seg, i) => isParamSegment(seg) || (!isParamSegment(clientSegments[i]) && seg === clientSegments[i]),
      );
    },
  );
}

// ── source scan ──────────────────────────────────────────────────────────────

function walk(dir, out = []) {
  for (const entry of readdirSync(dir)) {
    const full = path.join(dir, entry);
    if (statSync(full).isDirectory()) walk(full, out);
    else if (entry.endsWith('.brs')) out.push(full);
  }
  return out;
}

/**
 * Build a `[VERB, /api/v1/...]` site from one `m.request("VERB", expr` /
 * `m.sendRaw("VERB", expr` call. The path expr is a BrightScript concat
 * expression: string literals joined with `+`; every non-literal part
 * (variable, `UrlEncode(x)`, `m.sessionId`, `str(n).trim()`) is ONE path
 * segment. Trailing junk from the call syntax is cut at the body object.
 */
/** Drop the trailing `, body)` of a request call so only the path expr remains. */
function cutToPathExpr(expr) {
  let trimmed = expr.trim();
  const bodyCut = trimmed.search(/,\s*(invalid|\{|[a-zA-Z_])/);
  if (bodyCut !== -1) trimmed = trimmed.slice(0, bodyCut);
  return trimmed.trim();
}

function siteFromCall(verb, expr) {
  let trimmed = cutToPathExpr(expr);
  let tmpl = '';
  for (const rawPart of trimmed.split('+')) {
    const part = rawPart.trim();
    if (part === '') continue;
    const literal = part.match(/^"([^"]*)"$/);
    if (literal) {
      tmpl += literal[1];
    } else {
      const seg = /\?|&/.test(part) || /^query/i.test(part) ? '' : '/{P}';
      if (seg && !tmpl.endsWith('/')) tmpl += seg;
      else if (seg) tmpl += seg.slice(1);
    }
  }
  tmpl = tmpl.split('?')[0];
  if (tmpl.length > 1) tmpl = tmpl.replace(/\/+$/, '');
  // A path may not START interpolated: `/api/v1/{P}` would match a whole
  // family of real templates and read as served without ever being registered
  // as such — fail loudly instead of green-by-accident.
  if (!tmpl.startsWith('/') || /^\/\{P\}/.test(tmpl)) return null;
  return { method: verb, path: `/api/v1${tmpl}` };
}

// The scanner's line-anchored call pattern, module-level so the --self-test
// registration plant can measure exactly what `scan()` would miss (M-ROKU-41).
const callRe =
  /\.request\(\s*"(GET|POST|PUT|PATCH|DELETE)"\s*,\s*(.+)$|\.sendRaw\(\s*"(GET|POST|PUT|PATCH|DELETE)"\s*,\s*(.+)$|\.sendRawWithDeviceId\(\s*"(GET|POST|PUT|PATCH|DELETE)"\s*,\s*(.+)$/;

function scan() {
  const sites = [];
  const files = walk(path.join(REPO, 'source')).concat(walk(path.join(REPO, 'components')));
  for (const file of files) {
    const rel = path.relative(REPO, file).split(path.sep).join('/');
    const lines = readFileSync(file, 'utf8').split('\n');
    lines.forEach((raw, i) => {
      const line = raw.trim();
      if (line.startsWith("'")) return; // BrightScript comment line
      const m = line.match(callRe);
      if (!m) return;
      const verb = m[1] ?? m[3] ?? m[5];
      let expr = cutToPathExpr((m[2] ?? m[4] ?? m[6]).trim());
      // Variable-path sites (facets / letter-index / admin users / ApiTask
      // cache paths): resolve the assignment chain backwards within the
      // enclosing function.
      if (/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(expr)) {
        expr = resolvePathChain(lines, i, expr);
        // resolvePathChain returns the raw expr string; re-cut for safety.
        if (typeof expr === 'string') expr = cutToPathExpr(expr);
        if (expr === null) {
          fail(`${rel}:${i + 1} — CHECK ROUTES: m.request path variable with no resolvable assignment`);
          return;
        }
      }
      const site = siteFromCall(verb, expr);
      if (!site) {
        fail(`${rel}:${i + 1} — CHECK ROUTES: could not parse path expression: ${expr}`);
        return;
      }
      site.file = rel;
      site.line = i + 1;
      sites.push(site);
    });
  }
  return sites;
}

function resolvePathChain(lines, callIndex, varName = 'path') {
  const assignments = [];
  const initRe = new RegExp(`^${varName}\\s*=\\s*(.+)$`);
  const appendRe = new RegExp(`^${varName}\\s*=\\s*${varName}\\s*\\+\\s*(.+)$`);
  for (let j = callIndex - 1; j >= 0 && j > callIndex - 60; j--) {
    const l = lines[j].trim();
    if (/^(function|sub|end function|end sub)\b/.test(l)) break;
    const appended = l.match(appendRe);
    const direct = appended ? null : l.match(initRe);
    if (appended) assignments.unshift({ kind: 'append', expr: appended[1] });
    else if (direct) {
      assignments.unshift({ kind: 'init', expr: direct[1] });
      break;
    }
  }
  if (assignments.length === 0) return null;
  const init = assignments[0];
  if (init.kind !== 'init') return null;
  let expr = init.expr;
  for (const step of assignments.slice(1)) {
    if (step.kind !== 'append') return null;
    expr += ' + ' + step.expr;
  }
  return expr;
}

// ── registration census (M-ROKU-41 / S-roku-036) ────────────────────────────

/**
 * An INDEPENDENT derivation of the wired endpoint set, used to prove the
 * scanner actually registered it. Whole-file text, BrightScript comment lines
 * dropped, one loose helper+verb pattern with no line anchoring — so a call
 * whose verb rides the next line still counts here even though `scan()`'s
 * line-anchored regex cannot register it. The census deliberately does NOT
 * share the scanner's regex: a census built from the same eyes would recite
 * the scanner's blind spots back as agreement, which is the vacuity this leg
 * exists to catch. scan() vs the CHECK COUNTS pin is one-directional — a
 * shape the scanner cannot parse never moves its own count, so the pin keeps
 * passing while coverage silently shrinks; census-vs-scan closes that side.
 */
const CENSUS_RE = /\.(request|sendRaw|sendRawWithDeviceId)\(\s*"(GET|POST|PUT|PATCH|DELETE)"/g;

/** Count wired request sites in one file's text by the census derivation. */
function censusText(text) {
  const stripped = text
    .split('\n')
    .map((l) => (/^\s*'/.test(l) ? '' : l)) // BrightScript comment line
    .join('\n');
  return (stripped.match(CENSUS_RE) ?? []).length;
}

/** Census over the same file set `scan()` walks, per file and in total. */
function census() {
  const perFile = {};
  let total = 0;
  const files = walk(path.join(REPO, 'source')).concat(walk(path.join(REPO, 'components')));
  for (const file of files) {
    const rel = path.relative(REPO, file).split(path.sep).join('/');
    const n = censusText(readFileSync(file, 'utf8'));
    if (n) perFile[rel] = n;
    total += n;
  }
  return { total, perFile };
}

// ── the gate ─────────────────────────────────────────────────────────────────

/**
 * Site counts at merge time. If this moves, either the client grew/shrank its
 * HTTP surface (legit: update WITH the serve check passing) or the scanner went
 * blind on a new call shape (NOT legit: find out why before touching numbers).
 * W-min92: 91→92 / ApiClient 83→84 — the M-ROKU-13 cure made the scanner see
 * the sendRawWithDeviceId("POST", "/auth/login") site; it is served @ 412.
 * review CR-1: 92→89 / ApiClient 84→81 — commit 4316872 deleted the three
 * fabricated-shape enrichment fetch builders (ratings/trailers/extras: their
 * DTOs ship nothing a Roku Video can play, and cast/crew had no route since
 * S280); the deleted sites are the ONLY delta (rotation measured from this
 * gate's own red at the CR-2 tree: got exactly {ApiClient:81, ApiTask:8}),
 * the distinct-tuple set stays 79 and tuple-exact against the manifest.
 * S-roku-46: 89→91 / ApiClient 81→83 — the two admin dashboard reads this
 * step adds (getAdminTopMedia/getAdminTopUsers) are the only new request
 * sites; ApiTask stays 8 (op-dispatch branches are not request sites, per
 * this gate's own measured red at the fix tree), both tuples are served by
 * the vendored manifest, and the distinct-tuple set grows exactly by two.
 * S-roku-12: 91→92 / ApiClient 83→84 — the typed getTrickplay read this
 * step adds ("/media/" + UrlEncode(itemId) + "/trickplay") is the only new
 * request site; ApiTask stays 8 (its getTrickplay op-branch calls the typed
 * method, same non-site law as S-roku-46), and the tuple is served EXACTLY
 * by the vendored 418-route manifest (the gate's own red measured 82
 * distinct tuples, all tuple-exact).
 * S-roku-09: 92→95 / ApiClient 84→87 — the three typed Quick Connect reads
 * this step adds (POST /auth/quick-connect/initiate, GET
 * /auth/quick-connect/{code}/status, POST /auth/quick-connect/{code}/token)
 * are the only new request sites; ApiTask stays 8 (op-dispatch branches are
 * not sites, same law), and the gate's own green measured the 85-distinct
 * set ALL tuple-exact against the vendored 418-route manifest (the three
 * pairing tuples ship in it — status was already a manifest member at the
 * prereq read).
 * S-roku-10: 95→99 / ApiClient 87→91 — the four typed profile sites this
 * step adds (GET /profiles, POST /profiles/{id}/switch, POST
 * /profiles/{id}/pin, POST /profiles/{id}/pin/verify — all UrlEncode-built
 * m.request limbs) are the only new request sites; ApiTask stays 8 (op arms
 * are not sites, same law), and the four tuples ship in the vendored
 * 418-route manifest (the gate's red at d5f844bb measured 89 distinct with
 * this step's delta on top of the 85-set).
 * S-roku-47: 99→102 / ApiClient 91→94 — the three typed marker sites this
 * chain adds INSIDE THE STEP'S OWN LOCKED FILE (POST /media/{id}/markers,
 * GET /media/{id}/markers/search?type=X, DELETE /media/{id}/markers/{id}
 * — UrlEncode-built m.request limbs in source/lib/ApiClient.brs) are the
 * only new request sites; ApiTask stays 8 (op arms are not sites, same
 * law), and the gate's own green measures the 92-distinct set ALL
 * tuple-exact against the vendored 418-route manifest. The rotation was
 * owed at the carrier commit and travels in fix2: a locked-file site left
 * unrotated reads as full coverage while the pin lies.
 * S-roku-44: 102→104 / ApiClient 94→96 — the two typed Home-rail reads this
 * step adds (getMostWatched GET /media/most-watched?limit=, getRecentlyAdded
 * GET /media?limit=&sort=date_added&order=desc — m.request limbs in
 * source/lib/ApiClient.brs) are the only new request sites; ApiTask stays 8
 * (its two op branches forward to the typed methods, same non-site law as
 * S-roku-46), and the gate's own green measures the 93-distinct set ALL
 * tuple-exact against the vendored 418-route manifest (both tuples ship in
 * it: GET /api/v1/media/most-watched and the GET /api/v1/media sort family).
 * S-roku-43: 104→106 / ApiClient 96→98 — the two RESTORED detail-enrichment
 * reads this step adds (getItemTrailers GET /media/{id}/trailers,
 * getItemExtras GET /media/{id}/extras — UrlEncode-built m.request limbs in
 * source/lib/ApiClient.brs, the CR-1 over-removal tail) are the only new
 * request sites; ApiTask stays 8 (part 1 ships no op-branch; when the
 * S-roku-43c chain adds them, op arms are not sites, same law as S-roku-46).
 * The rotation was measured from this gate's own red at the S-roku-43 tree
 * (got exactly {ApiClient:98, ApiTask:8}, total 106), and the gate's own
 * green re-run measures the 95-distinct set ALL tuple-exact against the
 * vendored 418-route manifest (both tuples ship in it: GET
 * /api/v1/media/{id}/trailers and /extras at serverSha 413765b6; the two
 * restorations are precisely the tuples the CR-1 row above retired from the
 * builder set — ratings stays unbuilt, its route is manifest-served but has
 * no consumer).
 * S-roku-45b: 106->108 / ApiClient 98->100 - the two device-session legs
 * this step adds (listAuthSessions GET /auth/sessions, revokeAuthSession
 * DELETE /auth/sessions/{id} - UrlEncode-built m.request limbs in
 * source/lib/ApiClient.brs) are the only new request sites; ApiTask stays 8
 * (its two new op branches forward to the typed methods, same non-site law
 * as S-roku-46). The rotation was measured from this gate's own red at the
 * S-roku-45b tree (got exactly {ApiClient:100, ApiTask:8}, total 108), and
 * the gate's own green re-run measures the 97-distinct set ALL tuple-exact
 * against the vendored 418-route manifest (both tuples ship in it: GET
 * /api/v1/auth/sessions and DELETE /api/v1/auth/sessions/{id} at serverSha
 * 413765b6 - the server-side crown feature's routes, which the TV finally
 * drives).
 * S-roku-42: 111->121 / ApiClient 103->113 - this step adds exactly TWO
 * request sites (searchSubtitles GET /media/{id}/subtitles/search and
 * downloadSubtitle POST /media/{id}/subtitles/download, UrlEncode-built
 * m.request limbs in source/lib/ApiClient.brs); ApiTask stays 8 (the two
 * subtitle op arms forward to the typed methods, same non-site law as
 * S-roku-46). The remaining +8 delta is ABSORBED PRE-EXISTING DRIFT,
 * disclosed per the gate's own reason mandate: three earlier lanes landed
 * eight request legs without rotating this pin - +3 S-roku-41 (e6f6971,
 * settings/theme picker), +4 S-roku-39 (600ddb2, live-tv client-4), +1
 * S-roku-39c (c7183860, record-now leg) - and a
 * pristine checkout of the baseline c718386 fails this gate with got
 * {ApiClient:111, total:119} against the same pin (measured in-lane,
 * clean clone, exit=1). Re-pinned from this gate's own red at the S-roku-42
 * tree (got exactly {ApiClient:113, ApiTask:8}, total 121); the green
 * re-run measures the whole set tuple-exact against the vendored 418-route
 * manifest (both subtitle tuples ship in it: GET /api/v1/media/{id}/
 * subtitles/search and POST /api/v1/media/{id}/subtitles/download at
 * serverSha 413765b6 - the server-proxied subtitle surface the TV finally
 * drives).
 */
const CHECK_COUNTS = {
  totalSites: 121,
  perFile: { 'source/lib/ApiClient.brs': 113, 'components/ApiTask.brs': 8 },
};

function selfTest() {
  const planted = { method: 'GET', path: '/api/v1/s280-planted-probe/{P}' };
  if (served(planted.method, planted.path)) {
    console.error('SELFTEST FAIL: planted unserved URL was reported SERVED — the matcher self-adjusts.');
    process.exit(1);
  }
  const absorbed = { method: 'GET', path: '/api/v1/media/{P}/markers/m-1/extra' };
  if (served(absorbed.method, absorbed.path)) {
    console.error('SELFTEST FAIL: a deeper path was absorbed by a shorter template — substring leak.');
    process.exit(1);
  }
  const real = { method: 'GET', path: '/api/v1/syncplay/groups' };
  if (!served(real.method, real.path)) {
    console.error('SELFTEST FAIL: a genuinely served route did not match — the gate is blind.');
    process.exit(1);
  }
  // Registration plant (M-ROKU-41): a multi-line call shape — verb on its own
  // line — that `scan()`'s line-anchored regex cannot register, plus a
  // comment-line twin the census must ignore. The census MUST count the real
  // call (a census that shares the scanner's blind spot is the scanner's
  // twin, not a check), and the scanner must still MISS it (if the scanner
  // learns this shape the plant goes stale — rotate it to a shape the
  // scanner's line anchoring cannot see, never delete the leg).
  const blind = [
    'sub Foo()',
    '  raw = m.request(',
    '    "GET",',
    '    "/media/" + UrlEncode(id))',
    'end sub',
    "'  m.request(\"GET\", \"/commented-out\")",
  ].join('\n');
  const scannerSaw = blind
    .split('\n')
    .filter((l) => {
      const t = l.trim();
      return !t.startsWith("'") && callRe.test(t);
    }).length;
  const censusSaw = censusText(blind);
  if (censusSaw !== 1) {
    console.error(
      `SELFTEST FAIL: registration census counted ${censusSaw} for the multi-line plant, expected 1 — ` +
        'the census is blind too and cannot guard registration.',
    );
    process.exit(1);
  }
  if (scannerSaw !== 0) {
    console.error(
      `SELFTEST FAIL: the scanner registered the blind-shape plant (${scannerSaw}), expected 0 — ` +
        'the registration plant went vestigial; rotate it to a shape scan() still misses.',
    );
    process.exit(1);
  }
  console.log(
    'self-test: planted-unserved RED + sibling-absence RED + served GREEN + registration plant ' +
      '(census sees the multi-line call the line scanner misses) — gate is falsifiable.',
  );
  return;
}

if (SELF_TEST) {
  selfTest();
  process.exit(0);
}

const sites = scan();

const unserved = sites.filter(
  (s) => !PARTITIONED.some((p) => p.method === s.method && p.path === s.path) && !served(s.method, s.path),
);

// Partition integrity: every exception must STILL be unserved on the server.
for (const p of PARTITIONED) {
  if (served(p.method, p.path)) {
    fail(
      `PARTITION STALE: ${p.method} ${p.path} is now REGISTERED server-side (${p.reason}) — ` +
        'pull it out of PARTITIONED and let the gate check it properly',
    );
  }
}
// Raw sites: the bare path must be a real server route (they bypass /api/v1).
for (const r of RAW_SITES) {
  if (!served(r.method, r.path)) {
    fail(`RAW SITE UNSERVED: ${r.method} ${r.path} — ${r.via}`);
  }
}
// Hub sites (M-ROKU-13): survival-pinned literals + the path must be ABSENT
// from the server manifest — the hub-claim goes stale the day the server
// registers it, and the gate says so instead of silently checking nothing.
for (const h of HUB_SITES) {
  const src = readFileSync(path.join(REPO, h.file), 'utf8');
  for (const needle of h.literals) {
    if (!src.includes(needle)) {
      fail(`HUB SITE DRIFT: ${h.file} no longer spells ${needle} — ${h.reason}`);
    }
  }
  if (served(h.method, h.path)) {
    fail(
      `HUB CLAIM STALE: ${h.method} ${h.path} is now REGISTERED server-side (${h.reason}) — ` +
        'pull it out of HUB_SITES and let the gate check it properly',
    );
  }
}
// WebSocket dials (M-ROKU-13): survival-pinned only (no HTTP manifest owns a
// transport upgrade; the syncplay WS wire law lives in SPEC/docs + Checks 21/22).
for (const w of WS_SITES) {
  const src = readFileSync(path.join(REPO, w.file), 'utf8');
  if (!src.includes(w.url)) {
    fail(`WS SITE DRIFT: ${w.file} no longer spells ${w.url} — ${w.via}`);
  }
}

const perFile = {};
for (const s of sites) perFile[s.file] = (perFile[s.file] ?? 0) + 1;
if (sites.length !== CHECK_COUNTS.totalSites) {
  fail(
    `COVERAGE MOVED: scanned ${sites.length} request sites, pinned ${CHECK_COUNTS.totalSites} — ` +
      'update only with the reason in the commit message (S280 AC: partial coverage must not read as full)',
  );
}
if (JSON.stringify(perFile) !== JSON.stringify(CHECK_COUNTS.perFile)) {
  fail(`COVERAGE MOVED per file: got ${JSON.stringify(perFile)}, pinned ${JSON.stringify(CHECK_COUNTS.perFile)}`);
}

// Registration census (M-ROKU-41): the pin above proves the scanner saw the
// same number as the last merge, not that it saw the CLIENT. Compare the
// scanner's registration against an independent whole-file derivation; any
// disagreement is scanner blindness on a call shape (or unrotated client
// growth), and the gate says which side moved.
const reg = census();
if (reg.total !== sites.length || JSON.stringify(reg.perFile) !== JSON.stringify(perFile)) {
  fail(
    `REGISTRATION DRIFT: the independent census counts ${reg.total} wired request sites ` +
      `(${JSON.stringify(reg.perFile)}) but the scanner registered ${sites.length} ` +
      `(${JSON.stringify(perFile)}) — the scanner is blind on a call shape, so the pinned coverage ` +
      'above recites the scanner\'s own eyesight, not the wired endpoint set (M-ROKU-41)',
  );
}

if (!QUIET) {
  const tuples = new Set(sites.map((s) => `${s.method} ${s.path}`));
  console.log(
    `[S280 route gate] roku: ${sites.length} request sites / ${tuples.size} distinct [method, pathTemplate] tuples ` +
      `across ${Object.keys(perFile).length} modules — tuple-exact against the vendored ${TOTAL_TUPLES}-route manifest @ ${PROVENANCE_SHA}`,
  );
  for (const [file, count] of Object.entries(perFile).sort()) console.log(`  ${file}: ${count}`);
  console.log(
    `  partitioned: ${PARTITIONED.length} (hub-addressed) · raw-transport: ${RAW_SITES.length} (GET /health) ` +
      `· hub-sites: ${HUB_SITES.length} · ws-dials: ${WS_SITES.length} (declared outside the HTTP manifest, M-ROKU-13)`,
  );
  console.log(
    `  registration census: ${reg.total} wired sites by independent whole-file derivation — ` +
      `${reg.total === sites.length ? 'agrees' : 'DISAGREES'} with the scanner (M-ROKU-41)`,
  );
}

for (const u of unserved) {
  console.error(`  ${u.file}:${u.line} — CHECK ROUTES: ${u.method} ${u.path} is NOT in the vendored server manifest (planted or drifted URL)`);
}
if (unserved.length > 0) {
  fail(`CHECK ROUTES: ${unserved.length} unserved URL(s) — the client calls what the server never registered (S280 defect class)`);
  process.exit(1);
}
if (!QUIET) console.log('  ✓ all issued routes tuple-exact served');
