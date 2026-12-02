/*
 * bsc plugin (S-roku-03): make the Rooibos launch hook survive transpile of a
 * plain-BrightScript `main`.
 *
 * brighterscript 0.73.8 BrsFile.transpile() emits the cached original text
 * (`this.fileContents`) whenever `file.needsTranspiled` is false, silently
 * dropping any AST edits made through the program-level AstEditor. The rooibos
 * plugin injects `Rooibos_init("<scene>")` as the first statement of the
 * existing `main` via that editor (RooibosSession.addLaunchHookToExistingMain),
 * but nothing sets `needsTranspiled` on a pure .brs file that has no
 * BrighterScript constructs — so the hook lands in the AST and never reaches
 * the staged zip (the suite-class-map injection survives only because its
 * host, RuntimeConfig.bs, is a .bs and always transpiles from the AST).
 *
 * This plugin runs in the same beforeProgramTranspile pass (after rooibos has
 * made its edit) and marks the source-scope `main` file as needing an
 * AST-based emit, which is exactly what the upstream injection assumes.
 * Registered ONLY in bsconfig.rooibos.json (the device/test build); the
 * production bsconfig.json build does not load it, so shipped app behavior is
 * untouched.
 */
'use strict';

class RooibosNeedsTranspilePlugin {
    constructor() {
        this.name = 'RooibosNeedsTranspilePlugin';
    }

    beforeProgramTranspile(event) {
        // beforeProgramTranspile is emitted as (program, entries, editor);
        // brighterscript wraps plugin args positionally, not as one object —
        // handle both shapes defensively.
        const program = event && event.program ? event.program : event;
        const editor = event && event.editor ? event.editor : arguments[2];
        if (!program || !editor) {
            return;
        }
        const files = Object.values(program.files || {});
        for (const file of files) {
            if (!file || typeof file.pkgPath !== 'string') {
                continue;
            }
            if (!/source[/\\]main\.brs$/i.test(file.pkgPath)) {
                continue;
            }
            const hasMain = file.parser && file.parser.references &&
                (file.parser.references.functionStatements || []).some(
                    (fn) => /^main$/i.test(fn.name && fn.name.text ? fn.name.text : ''));
            if (!hasMain) {
                continue;
            }
            if (file.needsTranspiled !== true) {
                editor.setProperty(file, 'needsTranspiled', true);
            }
            if (program.logger && typeof program.logger.info === 'function') {
                program.logger.info('rooibos-needs-transpile: marked ' + file.pkgPath + ' for AST emit (launch-hook injection)');
            }
        }
    }
}

module.exports = function () {
    return new RooibosNeedsTranspilePlugin();
};
