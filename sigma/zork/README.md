# Zork

Zork is Sigma's diagnostic protocol (book ch. 23): every tool in the
toolchain reports errors and warnings through it, in one format:

    [Zork][Semantic] error[S009]: Cannot mutate an immutable binding
     --> main.sig:3:9
       |
     3 |     set x = 3;
       |         ^ 'x' is not declared mut
       |
       = why:  The binding 'x' was declared without mut, so it cannot change.
       = fix:  Declare it with mut if it needs to change.
       = book: 8.6

The layout is the point: the token underlined in its line, a short note beside
it, then at most four labelled rows (note, why, fix, book) wrapped at 80
columns. After 20 errors Zork stops the tool (`-Z zork-max-errors=N`, 0 for no
limit), since later errors mostly follow from earlier ones.

Repeats are folded. Zork holds each report until the tool exits (`zork_flush`),
and reports with the same code, message and note form one group, printed once:

    [Zork][Driver] error[D039]: Module not found: std/core/memory (tried: ...)
     --> 8 places in 3 files
         std/alloc/allocator.sig  L33-36
         std/alloc/arena.sig      L17-18
         std/alloc/general.sig    L22-23
       |
    33 | use[std::core::memory];
       | ^
       |
       = why:  No file matches this module path in the search paths.
       = book: 18.13

The snippet is the first place. The error limit counts groups, not places. A
build target that fails with the same log as an earlier target says so in its
D048 instead of printing the log again. A target's own summary box is taken out
of its log: the build ends with one box, which counts every target's errors.

When there is more to say than the reports, the tool ends with a summary box
(`zork_finish`): unique errors and their places (build targets' counts are read
back from their logs), the targets that failed, and whether the limit stopped it:

    ╭─ Zork ─────────────────────────────────────╮
    │ 20 unique errors across 87 locations       │
    │ 3 build targets affected                   │
    │ stopped after 20 unique errors: fix these  │
    │ first, later errors often follow from them │
    ╰────────────────────────────────────────────╯

In the places table the file holding the snippet's place is marked `▸`. The
box and the marker are UTF-8 only when the locale says so (the first of
`LC_ALL`, `LC_CTYPE`, `LANG` that is set names UTF-8); otherwise Zork draws
them in ASCII (`+- Zork --+`, `|`, `>`).

Paths under the working directory are shown relative to it, in the location
line, the places table and the message text. A message too long for one line
loses its ` (label: ...)` tail to a wrapped row: `= tried: a.sig, b.sig, ...`.

A failed build step names its command shortened when it is long: the program,
two arguments, how many were left out, then the trailing options.

It lives outside `sigma/compiler/` because it is not part of the compiler.
The compiler links it today, and `sigld` will link it for link errors
(domain `K`, banner `[Zork][Link]`).

## Layout

    sigma/zork/
    |-- registry/
    |   `-- lexicon.reg      the word lexicon (book 23.13)
    |-- registry.sig       embeds std::zork's @zork declarations and the lexicon, reads them into the tables
    |-- tables.sig         the in-memory tables (catalog, lexicon, templates) and their lookups
    |-- sources.sig        source registry: path, text, length and interface flag per source id
    |-- context.sig        the structured error context a phase fills before reporting (23.12)
    |-- tone.sig           the voice of the explanation (plain, plus easter eggs)
    |-- morph.sig          English inflection for regular words (SimpleNLG's rules)
    |-- grammar.sig        the grammar engine: fills a template from lexicon and context
    |-- nlg/               the paragraph engine (ZORK_PARAGRAPHS.md), bottom layer first:
    |   |-- refer.sig      the discourse model: entities, mentions, when a pronoun is allowed
    |   |-- clause.sig     clause specs: noun phrases, clauses, sentences as records
    |   |-- realise.sig    specs as English: verb groups, agreement, pronouns, coordination
    |   |-- plan.sig       the paragraph plan: relations, aggregation, @zork schema ordering
    |   `-- spec.sig       a one-line text form of a spec or plan (`sig explain --realise`)
    |-- explain.sig        a report's why and fix rows: steps (R_SEQ), facts (R_AND), templates
    |-- render.sig         banner, location, snippet, caret, note, book line, explanation
    `-- zork.sig           entry point: zork_init, zork_report, counters, phase ids
    `-- sigdecl/           Zork's cdecl: declarations <-> English (see below)
        |-- kinds.sig        record kinds, qualifiers and flags (constants)
        |-- model.sig        the declaration model: 64-byte records, built on demand
        |-- build.sig        the model from the compiler's own parse (no grammar of its own)
        |-- query.sig        structured questions: sd_is_mut, sd_owns, sd_elem, sd_arity, ...
        |-- explain.sig      the model in English, through zork/morph and zork_article
        |-- print.sig        the model as canonical Sigma (for `= try:` rows)
        |-- declare.sig      controlled English -> the model (cdecl's "declare")
        |-- c.sig            C declarators <-> the model (LP64)
        `-- cli.sig          `sigc decl explain|declare|print|query|c|to-c <text>`

Link order is the order in `sigma/compiler/MODULES`. Dependencies run downward:
`zork` -> `render` -> `grammar` -> `morph`/`tables`/`context`/`tone`, and
`registry` fills `tables` once, at `zork_init`.

`@unsafe` appears only where memory is read or written raw: `zm_byte` (morph),
the source registry, the table records and the embedded registry data.

## The registry

Zork's codes, explanations and idioms are std::zork source (book 23.21): one
`@zork` declaration per line in `sigma/lib/std/zork/`, the same declarations a
library writes for its own codes. They, and `registry/lexicon.reg`, are
embedded into the compiler when it is built (the build lists them as inputs,
so editing one rebuilds the compiler) and read at startup. The tools read the
declarations through `tools/zork/zorksrc.sigs`.

**std/zork/catalog.sig**: `@zork code[CODE, SEVERITY, TITLE, SECTIONS];`.
Generated from the book; do not edit it. Appendix A gives the codes and titles, and the book sections are
the first three chapter sections that name each code (or a `(Section X)` in the
description). To add or change a code, edit the book and run

    sigc run tools/zork/gencatalog.sigs

**registry/lexicon.reg**: `POS  WORD  [FORM=VALUE ...]`. POS is noun, verb, adj or adv.
List only the forms the regular rules get wrong (`verb write past=wrote
participle=written`); `pirate=` gives the word in the pirate tone, with `_` for
a space.

**std/zork/explain.sig**: `@zork explain[CODE, KIND, TEXT, REASON];` (REASON
optional), KIND `why` (what is wrong), `fix` (what to do) or `step` (one step
of a fix: all the fillable steps join into one row, "First A, then B.", and
replace the fix templates; grammar.sig `zg_steps`). Every row then goes
through the discourse pass (`zg_pronouns`): a name repeated in a later clause
becomes "it". `fact` templates are the why row's clauses, aggregated by shared
subject (`zg_facts`); `see` templates (usually code `*`) give a `= see:` row
when an earlier report in the same file named the same symbol (zork.sig
`zh_note`, slots `{earlier}` `{earlier_code}`). Among a kind's fillable
templates the one filling the most context slots wins; file order breaks ties. A code may have several templates of a kind. The fillable one that fills the
most context slots is used (file order breaks a tie), so the last should need
no context field.
Words are `{&word}` or `{&word:pl|past|part|ing|3s}`, `{a SLOT}` adds the right
article, `[...]` is optional and `[A][B]` picks the first alternative that can
be filled. The full slot list is at the top of the file. Keep sentences short:
the checker rejects one over 100 characters. Write `\[`, `\]`, `\{` and
`\}` for those characters as literals, so a sentence can quote Sigma code
(`array[u8, 256]`).
The code `*` is the frame-default group: when a code's own templates cannot be
filled and the report named no reason, the engine uses the first `*` template
whose context fields are set. A report that filled its frame therefore gets a
context-driven sentence even when its code has no prose of its own, and a
report with an empty frame gets none: the engine says only what it knows.

**std/zork/idioms.sig**: `@zork idiom[PATTERN, WHY, FIX];`. A pattern is matched against the source
line at a parser error point only; `_` stands for a space, and a pattern that
starts or ends with a letter needs a whole-word match. The first match supplies
`= why:` and `= fix:` in place of the generic P001 advice. Patterns from other
languages live here, never as parser branches.

**std/zork/nouns.sig**: `@zork noun[TYPE, NOUN, GLOSS, plural];`. What a
sentence calls each built-in type (`u64` is "unsigned 64-bit integer", `str`
is "string", "read-only text"). Templates read them as `{expected:noun}`,
`{actual:gloss}`; `{&be@actual}` agrees with a plural noun. A library names its
own types the same way, next to the type, and a later declaration for the same
type replaces an earlier one. The lookup tries the whole type, its head before
`[`, then a path's last segment (tables.sig `zork_noun_find`).

**@zork frame** (on a function, in any module): `@zork frame["fill a buffer",
dst = "the buffer to fill"];` gives the call's `{verb}` and the parameter's
`{role}`. At an S007 argument mismatch the call checker sets `{callee}` and
`{param}` from the declaration and reads the frame
(features/zork/check `zork_lang_frame`). See docs/internals/zork-if-concepts.md
for where the idea comes from (ZIL syntax frames, TADS 3 `iobjFor`).

`tools/zork/checkreg.sigs` checks all four: the catalog is fresh, every
template's code exists, every word is in the lexicon with a form that fits it,
fields are known, braces and [groups] balance, sentences stay under 100
characters, each code and kind ends with a template that needs no context, and
there are exactly 30 unique idioms with a why and a fix. The frontend gate runs
it.

`tools/zork/coverage.sigs` prints how much of the diagnostic corpus fills a
frame (report sites against context setters, per layer), how many catalog
codes have both a why and a fix, and how many reason keys do. It fails when a
measure drops below `tools/zork/coverage-baseline.json`; `--update` rewrites
the baseline. `tools/tasks/zork.sigs` runs it.

Tones: `sigc -Z zork-tone=pirate ...` (hidden). A tone changes only the
explanation line, never the banner, code or location.

## Reporting

    zork_ref["24.6"];          // optional context, cleared after the report
    zork_callee[p, n];              // a call's function, its argument's parameter: zork_param[p, n]
    zork_note["'x' is not declared mut."];
    zork_because["x is i64 because of line 2: mut x: i64 = 1;"];
    zork_report[phase, "S009", msg, src, pos];

- `phase` is a protocol id: 1 Lexer, 2 Parse, 3 Semantic, 4 Codegen, 5 Driver,
  6 Warning, 7 Runtime, 8 Link. `zork_phase_of_code` derives it from the code's
  letter, but a reporter that knows better sets `zork_origin`; the banner uses
  the origin, not the letter. Semantic checking reports in the semantic phase,
  so a `C`-code raised by sema still says `[Zork][Semantic]`. The compiler's
  `PH_*` constants have the same values.
- A code whose letter is `W` is a warning in any phase.
- `src` is a source id from `zork_add_source`, or negative for none. `pos` is
  `line << 24 | column`, or 0. A module interface is registered with
  `zork_add_interface`: its path is the module's source file, but its
  positions are canonical interface lines, so reports name the file and add
  `in the interface of std::alloc::allocator` instead of a line or snippet.
- The message is the short headline. Book references do not go in the
  message: set them with `zork_ref`, or let the catalog supply them.
- `zork_because` adds a `= because:` provenance row. The semantic checker
  fills it automatically when a report is at an identifier whose binding type
  came from an annotation or initializer; union narrowing records the pattern
  arm that fixed the type.
- A reporter that knows the repair as a span edit calls
  `zork_edit[start, end, text, applicability]` instead of building `= try:`
  text: start and end are packed positions (`line << 24 | column`, column
  1-based, end excluded), `start == end` inserts, and applicability is 0
  machine, 1 maybe or 2 placeholder. The renderer applies the machine edits
  to the line holding the first edit and shows the result, with indentation
  dropped as `zork_source_line` drops it. `zork_try` stays for a fix that is
  not one line (such as an assignment with an alternative declaration).
- `zork_reason` names the case under a code, and `zork_origin` overrides the
  banner phase; the frame keeps both for the registry and banner work.
- `zork_suggestion[p, n]` and `zork_module[p, n]` fill the two repair slots:
  the identifier a fix suggests writing and the module alias or path it lives
  in, both unquoted. C020 and C029 build no English of their own: their `= fix:`
  rows are `Add use[{suggestion} from {module}]; ...` and
  `Replace {symbol} with '{suggestion}'.` in std/zork/explain.sig.
- The parser fills `where`, `expected` and `actual` itself. Feature parsers
  enter the construct they are in on the compiler's construct stack
  (`ctx_enter[PH_PARSE, ...]` for a whole construct such as "the function
  'f'", `ctx_enter_part` for a piece such as "the parameter list") and
  `ctx_leave` the depth on the way out. `parse_error` joins the
  innermost part to its anchor for `where` ("the parameter list of the
  function 'f'"), takes `expected` from an "expected X" message, and
  describes the current token as `actual`. A reporter that knows the repair
  sets `insert` (what to add, with where: "',' before the number 2") and/or
  `remove` (what to delete) through `fix_add`, `fix_remove` and
  `fix_replace`; the fix templates pick Replace / Delete / Add from which
  are set. Templates in std/zork/explain.sig use
  them; a template without these fields stays last for reports outside
  any construct.
- Semantic checking fills context the same way, on its own stack
  (`infrastructure/sema/report.sig`): functions and operations push an
  anchor, and bindings, assignments, conditions, return values, constants
  and call arguments push parts, so `where` reads "an argument of the call
  to 'f' in the function 'main'". `sem_err` (and `sem_warn` for warnings) sets
  `where`, and `symbol` when the report is at an identifier. Type mismatches call `sem_types[expected,
  actual]` (or `sem_actual[t]` when only the found type is known) before
  `sem_err`. When either type is `TY_ERROR`, the next `sem_err` drops the
  report: it is a consequence of an error already reported, not a new one.
  `sem_err_any` is the opt-out for a rule about the erroneous form itself.
  `what` stays the kind of thing ("binding", "field").
- The lexer has no tree, so `lex_where` reads the tokens it already
  emitted: the last top-level func or store (and an op inside a store)
  until the brace that closes it. `lex_error_at` and `lex_warn_at` fill
  `where` from it ("the operation 'get' of the store 'S'").
- A reporter that sets context and then decides not to report (for example
  the parser's one-error-per-position rule) calls `ctx_diag_clear`.

## Prose

`-Z zork-prose` (or `[zork] prose = true` in SIGMA.toml) prints a report's why,
fix, see and because rows as one paragraph under the snippet (`prose.sig`): text
leaves ordered by the `diag` schema, then the discourse pass across sentences
(`zg_refer[s, 1]`). What the because row says is worked into the cause
(`with_because`). The closing box adds the names several errors share
(`related.sig`, `zh_links`). `sig explain CODE --about FILE:LINE` compiles the
file with the internal option `-Z zork-about=LINE:CODE:FILE`, which prints only
that report, ungrouped, followed by the other reports of its name.

## Machine-readable output

`-Z zork-format=json` writes one JSON object per held report to stderr, one
object per line (JSON Lines). Each object has the shape of a SARIF result:

    {"ruleId":"C020","level":"error",
     "message":{"text":"Undefined variable 'y'"},
     "locations":[{"physicalLocation":{
       "artifactLocation":{"uri":"main.sig"},
       "region":{"startLine":3,"startColumn":19}}}],
     "properties":{"phase":"Semantic","code":"C020","where":"...",
       "reason":"...","fix":"...","book":"11.2",
       "edits":[{"start":{"line":3,"column":19},
                 "end":{"line":3,"column":20},
                 "replacement":"f","applicability":"machine"}]}}

`ruleId` is the code, `level` is `error` or `warning`, and `properties`
carries the frame fields (`phase`, `code`, `where`, `expected`, `actual`,
`reason`, `note`, `because`, `why`, `fix`, `try`, `book`) plus the edits. The
human summary box is not emitted in this format.

## Fix-its

A report may carry span edits. `zork_edit[start, end, text, applicability]`
records one; applicability is `machine` (safe to apply), `maybe` (a
suggestion), or `placeholder`. `sigc --fix file.sig` applies the machine
edits in place, and `sigc --fix --maybe file.sig` includes `maybe` edits. It
stops before code generation. The exit status is 0 when at least one edit was
applied, 1 when nothing applied, and 2 when a source could not be written.

`sigc test --fix-check` turns the corpus into a gate: for each failing
fixture with machine edits, it copies the source beside itself, applies the
edits, and recompiles the copy. The test fails if the fixed copy still
reports the original code or does not reduce the error count. Fixtures with
no machine edit are skipped. `tools/tasks/zork.sigs` runs every Zork corpus with
this check on.

## Explaining a code

`sigc --explain CODE` prints the catalog's title and book sections, then the
code's templates as a worked example: one group per `reason` key, a `= case:`
row naming it, and the first why and fix of that group. Slots with no report to
read a value from show a placeholder (`{symbol}` is `'name'`, `{where}` is
`the function 'f'`), so every sentence can be read whole. An unknown code
leaves exit status 2. This is the long form of a diagnostic, from the same
registry rows a report prints.

## Host interface

Zork calls a small runtime: `cstr_addr`, `buf_new`, `buf_byte`, `buf_cstr`,
`buf_mem`, `buf_int`, `buf_len`, `buf_data`, `buf_cstr_copy`, `cstr_len`,
`cstr_eq`, `mem_eq`, `fe_alloc`, `fe_exit`, `err_cstr` and `out_buf`. In the
compiler these come from `compiler/core/rt.sig`. A tool that does not link
Zork, such as `sigld`, writes the record format below itself and lets `sigc`
replay it, so there is still one renderer.

## The C tools: sigil and sigcc

`c/zork.h` and `c/zork.c` are Zork for the toolchain's C programs. A
reporter fills the same frame (`zork_where`, `zork_expected`, `zork_actual`,
`zork_why`, `zork_fix`, `zork_note`, `zork_insert`, `zork_remove`,
`zork_symbol`) and calls `zork_report(phase, code, path, line, col, fmt, ...)`.
Under sigc, which names a file in `SIGMA_ZORK_REPORTS` for each run, a report
is one record of that file:

    Z2 phase code path line col msg where expected actual why fix note insert remove symbol

(tab-separated; tab, newline and backslash escaped). A `Z1` line, which ends
at `remove`, is still read. `ingest.sig` (`zork_ingest`) replays a record
through `zork_report`, so it gets the registry's rows, grouping, the error
limit and the summary box. Run on its own, a tool prints the Zork format
directly. sigil reports C080-C086 and S070-S079; sigcc reports C087 and W041.

`sigld` is the third reporter, and the only one written in Sigma: it writes
the same `Z2` records itself (`sigma/sigld/ld/util.sig`) when sigc names a
report file, and `sigc` replays them, so a link error prints through Zork with
its K code, frame, why/fix rows and summary count. Its phase is 8 (Link) and
it has no source position: the location row is absent and `where` carries the
construct ("the input a.o"). Run on its own, sigld prints its `[Zork][Link]`
text form, and its `-v` notes stay on stderr in either mode.

## sigdecl

sigdecl reads a declaration or a bare type the way the compiler does (the
frontend's lexer and parser, as a source named `<decl>`) and says it in English:

    $ sigc decl explain 'type Bytes = own mut slice[u8]'
    Bytes is another name for an owned, mutable slice of unsigned 8-bit integers.
    $ sigc decl query 'mut b: own mut slice[u8]'
    kind=binding  name=b  mut=1  owns=1  arity=-1  effect=0  elem=u8   (one per line)

`print` writes the model back as canonical Sigma, and the gate
(`tests/harness/toolchain.sig`, cases in
`tests/diag/sigdecl/cases.tsv`) checks that the printed text parses again to the
same English. `declare` reads controlled English (`buf as mutable array of 16
bytes`), `c` a C declaration and `to-c` writes one; what `declare` and `c` write
is parsed again first. A named type is read through what it names (the input's
own aliases and stores, or the compiler's symbols in a report), and S009 / S011
reports carry sigdecl's `= decl:` row (features/zork/check zork_lang_decl_row).

## Explaining code: `sig explain` and `sig doc`

The grammar engine that writes a report's rows also describes code
(book 27.15). `zork/doc/` holds that side:

- `concepts.sig`: `sig explain <concept>`, from `registry/concepts.reg`,
  which `tools/zork/genconcepts.sigs` generates from the book sections that
  `tools/zork/concepts.list` names (checkreg keeps it fresh).
- `verbal.sig`: a contract condition in English, in the phrasing
  `sigdecl declare` reads back (`is at least`, `is between A and B`, an
  adjective for `is_X[...]`), with SimpleNLG-style subject coordination.
- `describe.sig`: a declaration's paragraph: sigdecl's sentence, then
  parameter modes, effect level, pre/post, `@profile`, store invariants and
  ops; and the doc comment above a declaration.

`compiler/cli/explain.sig` is the command (codes, lints, concepts, files,
`FILE::NAME`, `std::module::NAME`, inline declarations, and `--facts` for
`sig doc`). The pages themselves are std's: `std::doc` (`sig doc`).
