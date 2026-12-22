/*
 * std/zork/schemas — the shapes of Zork's paragraphs (ZORK_PARAGRAPHS.md §3.2)
 *
 *   @zork schema[NAME, PART, PART, ...];
 *
 * A paragraph is built from messages, each tagged with its kind. A schema
 * says which kinds a paragraph has and in what order: each PART is one
 * sentence of the paragraph.
 *
 *   PART   a message kind: "contracts"
 *          "kind+"  every message of the kind, aggregated into one sentence
 *                   ("It requires A and ensures B")
 *          "kind?"  at most one; optional
 *          "kind"   at most one
 *
 * A part with no message is left out: Zork says nothing rather than guess.
 * Messages of a kind no part names follow at the end, in their order, so
 * a schema never loses what was said. A library adds its own schemas the
 * same way; a schema with the name of an earlier one replaces it.
 *
 * The compiler embeds this file (sigma/zork/registry.sig).
 */

mode[functional];

// sig explain: a function, an op, a store, a module (zork/doc/describe)
@zork schema["func", "identity", "params+", "ownership+", "effects+", "contracts+", "profiles+"];
@zork schema["store", "identity", "fields+", "invariant?", "ops?"];
@zork schema["module", "summary", "decls+", "extras+"];

// a diagnostic in prose (-Z zork-prose): where (sig explain --about), why,
// what to do, what else names the same thing
@zork schema["diag", "context?", "cause", "facts+", "fix?", "related+"];

// the paragraph after `sig test -v` / `sig build -v` (std::build::summary keeps
// the same shape in its own std::zork::prose schema)
@zork schema["summary", "counts", "failures?", "slowest?", "cache?"];
