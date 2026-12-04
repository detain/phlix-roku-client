#!/usr/bin/env node
// ===========================================================================
// Rooibos INTEGRATION device-plan preflight (S-roku-20, phlix-roku-093).
//
// The sibling of scripts/rooibos-plan-preflight.mjs, pointed at the separate
// integration project: tests/integration/*.test.brs flats, the
// tests/rooibos-integration/*.spec.bs adapters and
// bsconfig.rooibos.integration.json. The UNIT preflight deliberately cannot
// see this venue (contract 2 there binds every @it to tests/unit), which is
// exactly why integration suites ride their own project — the unit device
// arm must never require a live server.
//
// Contract (mirrors the unit keystone, phlix-roku-003 legislation):
//   1. at least one tests/rooibos-integration/*.spec.bs adapter exists and
//      declares at least one @it case — zero cases => FAIL ("empty rooibos
//      integration plan");
//   2. every @it("<Name>") maps to a real `^sub <Name>` in the flat
//      tests/integration/*.test.brs files — a dangling case name FAILS;
//   3. adapter method names must differ from the flat sub name they run
//      (same-name would read as recursion bait) — equality FAILS;
//   4. every remapped "tests/integration/*.test.brs" file listed in
//      bsconfig.rooibos.integration.json exists, declares Test* subs, has a
//      PhlixRooibos<Name>Suite adapter class, and is FULLY covered by @it
//      cases — a remap with no @it or with batch drift FAILS;
//   5. SPEC REGISTRATION LAW (S-roku-03c): every tests/rooibos-integration/
//      *.spec.bs file on disk must be EXPLICITLY remapped into a dest under
//      source/ — and no glob entry may stage specs at all. On a real device
//      only source/** registers on the main thread; the injected class map
//      bare-references every suite constructor, so a default-glob-staged
//      spec yields a plan that faults at class-map evaluation.
//   6. SKIP-NOT-PASS census (phlix-roku-093, this step's own law): no
//      remapped integration flat may carry the extinct vacuous shape —
//      a quoted "Skipping" print followed by a bare `return` inside a Test*
//      sub. A missing precondition must flow through an assert (a loud
//      failure), never through a silent return the runner would count green.
// Prints a census line: ROOIBOS-INTEGRATION-PREFLIGHT suites=N describes=N
// its=M flatSubsTotal=K OK
// Exit codes: 0 green, 1 fail-loud (empty plan / dangling reference), 2 usage.
// ===========================================================================
import { readFileSync, readdirSync, existsSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = dirname(dirname(fileURLToPath(import.meta.url)));

function walk(dir, out = []) {
    for (const ent of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, ent.name);
        if (ent.isDirectory()) walk(p, out);
        else out.push(p);
    }
    return out;
}

function fail(msg) {
    console.error(`rooibos-integration-preflight: FAIL — ${msg}`);
    process.exit(1);
}

// --- collect flat subs -----------------------------------------------------
const flatSubs = new Set();
const flatFileHasSub = {};
for (const p of walk(join(ROOT, "tests", "integration"))) {
    if (!p.endsWith(".test.brs")) continue;
    const src = readFileSync(p, "utf8");
    const names = [...src.matchAll(/^\s*sub\s+(Test[A-Za-z0-9_]*)\s*\(/gm)].map((m) => m[1]);
    flatFileHasSub[p] = names;
    for (const n of names) flatSubs.add(n);
}

// --- collect adapter annotations --------------------------------------------
const specDir = join(ROOT, "tests", "rooibos-integration");
const specFiles = existsSync(specDir)
    ? walk(specDir).filter((p) => p.endsWith(".spec.bs"))
    : [];
let suites = 0;
let describes = 0;
let its = 0;
const itNames = [];
for (const p of specFiles) {
    const src = readFileSync(p, "utf8");
    suites += (src.match(/^\s*@suite\b/gm) || []).length;
    describes += (src.match(/^\s*@describe\b/gm) || []).length;
    // pair each @it with the method declaration that follows it
    const pairRe = /^\s*@it\("([^"]+)"\)\s*\n\s*(?:@\w+[^\n]*\n\s*)*(?:public\s+|private\s+|protected\s+)?(?:sub|function)\s+([A-Za-z0-9_]+)/gm;
    for (const m of src.matchAll(pairRe)) {
        its += 1;
        const [, itName, methodName] = m;
        itNames.push(itName);
        if (!flatSubs.has(itName)) {
            fail(`${p}: @it("${itName}") has no matching 'sub ${itName}' in tests/integration/*.test.brs`);
        }
        if (methodName === itName) {
            fail(`${p}: adapter method '${methodName}' collides with the flat sub name it runs (recursion bait — rename to t_<FlatName>)`);
        }
    }
    // @it without a following method declaration is malformed
    const bareIts = (src.match(/^\s*@it\(/gm) || []).length;
    const paired = [...src.matchAll(/^\s*@it\("([^"]+)"\)/gm)].length;
    if (bareIts !== paired) {
        fail(`${p}: ${bareIts - paired} @it annotation(s) without a string case name`);
    }
}

if (specFiles.length === 0) fail("no *.spec.bs adapter files under tests/rooibos-integration — integration device plan would be empty");
if (its === 0) fail("empty rooibos integration plan: 0 @it cases across " + specFiles.length + " spec file(s) — the device arm would pass vacuously");
if (suites === 0) fail("empty rooibos integration plan: @it cases exist but no @suite class carries them");
if (describes === 0) fail("empty rooibos integration plan: suites exist but no @describe group (Rooibos requires a group for cases)");

// --- cross-check the remap list in bsconfig.rooibos.integration.json --------
const cfgPath = join(ROOT, "bsconfig.rooibos.integration.json");
if (!existsSync(cfgPath)) fail("bsconfig.rooibos.integration.json missing — the integration device build has no project to run");
const cfg = JSON.parse(readFileSync(cfgPath, "utf8"));
const remapped = (cfg.files || []).filter((f) => f && typeof f === "object");
for (const entry of remapped) {
    for (const src of Array.isArray(entry.src) ? entry.src : [entry.src]) {
        if (src.includes("*")) continue; // brace/glob entries checked below
        if (!existsSync(join(ROOT, src))) fail(`bsconfig.rooibos.integration.json remaps missing file ${src}`);
    }
}
const specText = specFiles.map((p) => readFileSync(p, "utf8")).join("\n");
for (const entry of remapped) {
    for (const src of Array.isArray(entry.src) ? entry.src : [entry.src]) {
        if (src.includes("*")) continue;
        if (!src.endsWith(".test.brs")) continue; // harness-only remap (assert shim)
        const base = src.split("/").pop().replace(".test.brs", "");
        const cls = base; // e.g. ApiIntegration -> PhlixRooibosApiIntegrationSuite
        if (!specText.includes(`PhlixRooibos${cls}Suite`)) {
            fail(`remapped flat file ${src} has no adapter suite class (device would never run it)`);
        }
        const names = flatFileHasSub[join(ROOT, src)] || [];
        if (names.length === 0) fail(`remapped flat file ${src} declares no Test* subs`);
        for (const n of names) {
            if (!itNames.includes(n)) fail(`flat sub '${n}' in ${src} is not covered by an @it case (batch drift)`);
        }
    }
}

// --- contract 5: spec registration law (S-roku-03c) ------------------------
// On device only source/** registers on the main thread; the injected
// getTestSuiteClassMap() bare-references every suite constructor, so every
// compiled spec MUST be remapped under source/ and NO glob may stage specs
// at their default pkg:/tests path (a glob-staged plan faults on hardware).
const specDestBySrc = new Map();
for (const entry of remapped) {
    for (const src of Array.isArray(entry.src) ? entry.src : [entry.src]) {
        if (src.includes("*")) continue;
        if (!src.endsWith(".spec.bs")) continue;
        specDestBySrc.set(src, entry.dest);
    }
}
for (const entry of cfg.files || []) {
    if (typeof entry !== "string") continue;
    if (entry.startsWith("!")) continue;
    if (/tests\/rooibos-integration\/.*\.spec\.bs$/.test(entry.replace(/\*\*/g, "X")) || entry.includes("*") && entry.includes(".spec.bs")) {
        fail(`bsconfig.rooibos.integration.json stages specs via glob entry "${entry}" — specs must be individually remapped with dest under source/ (device main-thread registration law; S-roku-03c)`);
    }
    if (entry.endsWith(".spec.bs")) {
        fail(`bsconfig.rooibos.integration.json lists spec "${entry}" as a plain entry — it must carry a dest remap under source/ (S-roku-03c)`);
    }
}
for (const p of specFiles) {
    const rel = p.slice(ROOT.length + 1).split("\\").join("/");
    const dest = specDestBySrc.get(rel);
    if (!dest) {
        fail(`${rel} is not explicitly remapped in bsconfig.rooibos.integration.json — its suite classes would compile to pkg:/tests/... where NO device thread loads them (class-map evaluation would fault; S-roku-03c)`);
    }
    if (!dest.startsWith("source/") || !dest.endsWith(".brs")) {
        fail(`${rel} remaps to "${dest}" — spec dest must sit under source/ with a .brs package path so the main thread registers the suite constructors (S-roku-03c)`);
    }
}

// --- contract 6: skip-not-PASS census (phlix-roku-093) ----------------------
// The vacuous shape this step buries: print "Skipping ..." + bare return
// inside a Test* sub — a runner would count that case green without ever
// asserting. Convicts the LEGACY shape by line pattern: a quoted line that
// begins with the word Skipping sitting between a `sub Test...` opener and
// its following bare `return`.
for (const p of Object.keys(flatFileHasSub)) {
    const lines = readFileSync(p, "utf8").split(/\r?\n/);
    let inTestSub = false;
    for (let i = 0; i < lines.length; i++) {
        const line = lines[i];
        if (/^\s*sub\s+Test[A-Za-z0-9_]*\s*\(/i.test(line)) inTestSub = true;
        if (/^\s*end\s+sub\s*$/i.test(line)) inTestSub = false;
        if (!inTestSub) continue;
        if (/"\s*skipping/i.test(line)) {
            // look ahead for the bare-return close of the vacuous arm
            for (let j = i + 1; j < Math.min(i + 4, lines.length); j++) {
                if (/^\s*return\s*$/i.test(lines[j])) {
                    fail(`${p}:${i + 1}: vacuous-skip shape (print "Skipping..." + bare return) — a reported skip must flow through an assert and never read as a pass (phlix-roku-093)`);
                }
            }
        }
    }
}

console.log(`ROOIBOS-INTEGRATION-PREFLIGHT suites=${suites} describes=${describes} its=${its} flatSubsTotal=${flatSubs.size} OK`);
process.exit(0);
