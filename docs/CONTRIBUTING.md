# Docs style (copy conventions for this repo's documentation)

Codified by the S-roku-082 copy sweep (finding roku-097) so future lanes have a
rule to write to and a census to run, instead of five conventions coexisting.
These rules bind `README.md`, `DEVELOPER.md`, `CLAUDE.md` and `docs/*.md`.

## Punctuation and typography

- **Ellipsis.** Prose uses the single glyph `…` (U+2026). Three dots `...` are
  allowed only inside code spans / fenced code (elided arguments, `{items:[...]}`
  payload sketches) and inside verbatim quotes, which keep their source's glyph.
- **Arrows.** Prose — including before→after counts and state transitions named
  in words — uses `→`. The ASCII `->` is allowed only inside code spans, ASCII
  diagrams, literal command/route/function references (e.g.
  `RecommendationsScreen -> ApiClient::dismissRecommendation` inside a code span
  stays ASCII), and the CHECK ledger's command/result recitals
  (`restore -> exit 0`, `plant -> R1 alone`), where the arrow separates a shell
  step from its measured outcome — notation, not prose.
- **Table cells.** A cell that is a sentence fragment carries no terminal
  period; a cell that is a complete sentence keeps its period. Never dot a
  fragment and never strip a sentence — a column may hold both kinds, each
  punctuated for what it is (the Remote Control Reference table in README.md is
  the reference example).
- **Abbreviations.** `e.g.` and `i.e.` take NO following comma (house style
  `e.g. x`, `i.e. y`), in prose and in table cells alike — the measured
  majority of the doc surface (15 vs. 1 at sweep time, 18 vs. 0 after;
  `grep -oE '\b(e\.|i\.)\.[[:space:]]'` occurrences over README.md,
  DEVELOPER.md, CLAUDE.md and docs/*.md).

## Naming

- **The Options key.** The canonical name is the word Options followed by the
  asterisk in parentheses, the asterisk backtick-quoted: Options (`*`) key —
  everywhere. Not "`*`/Options", not "Options/`*`", not a bare "star key". In
  the remote-mapping table the Button cell is Options (`*`).
- **Op names in examples.** A dispatch or task example must name an op the
  shipped `components/ApiTask.brs` actually carries (`getLibraries`, not
  `getLibrary`). When an example is illustrative rather than shipped, say so in
  the sentence around it.

## Census

The sweep runs as a census over the doc surface. The arrow and ellipsis rules
govern the prose view — what is left once fenced code blocks, HTML comments,
whole `caliber:managed` blocks (machine-owned text no lane may edit) and
inline code spans are masked out — so the census masks them the same way
before matching:

```bash
# prose view, emitting original file:line:text
census() {
  for f in README.md DEVELOPER.md CLAUDE.md docs/*.md; do
    awk -v FN="$f" '
      /^[[:space:]]*<!-- caliber:managed/ { inman = 1 }
      inman && /^[[:space:]]*<!-- \/caliber:managed/ { inman = 0; next }
      inman { next }
      /^[[:space:]]*```/ { inf = !inf; next }
      inf { next }
      { print FN":"NR":"$0 }
    ' "$f" | sed -E -e 's/<!--[^>]*-->//g' -e 's/`[^`]*`//g' | grep -- "$1"
  done
}
census '->'      # prose arrows
census '\.\.\.'  # prose ellipses
grep -rnE '`\*`/Options|Options/`\*`|"\*"/Options' README.md DEVELOPER.md CLAUDE.md docs/*.md
```

Zero-target and review-list, by family. The Options grep must return only
this file's naming clause, which quotes the spellings it bans. A count-bump
`->` in prose is a sweep residual: fix it in the commit that introduces it.
The arrow census's standing hits are the permitted families named in the
rule — the CHECK ledger's command/result recitals in `docs/static-checks.md`
and the route/function-reference arrows in `docs/wire-contract-gaps.md`; the
ellipsis census's standing hits are the Roku-doc verbatim quote in
`docs/device-verification.md` and quoted code needles in ledger rows. New
hits outside those families are residuals.
