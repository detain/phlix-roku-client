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
  diagrams, and literal command/route/function references (e.g.
  `RecommendationsScreen -> ApiClient::dismissRecommendation` inside a code span
  stays ASCII).
- **Table cells.** A cell that is a sentence fragment carries no terminal
  period; a cell that is a complete sentence keeps its period. Never dot a
  fragment and never strip a sentence — a column may hold both kinds, each
  punctuated for what it is (the Remote Control Reference table in README.md is
  the reference example).
- **Abbreviations.** `e.g.` and `i.e.` take NO following comma (house style
  `e.g. x`, `i.e. y`), in prose and in table cells alike — the measured
  majority of the doc surface (11 vs. 1 at sweep time).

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

The sweep runs as a sed/grep census over the doc surface:

```bash
grep -rn -- '->' README.md DEVELOPER.md CLAUDE.md docs/*.md | grep -v '```'   # prose arrows
grep -rn '\.\.\.' README.md DEVELOPER.md CLAUDE.md docs/*.md                  # prose ellipses
grep -rnE '`\*`/Options|Options/`\*`|"\*"/Options' README.md DEVELOPER.md CLAUDE.md docs/*.md
```

New hits outside a code span or fenced block are sweep residuals: fix them in
the commit that introduces them.
