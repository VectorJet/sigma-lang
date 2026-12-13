/*
 * std/nit/restriction — the restriction lints: rules a project opts into, such as an audit (allow).
 *
 * Each def[] is a lint's table entry: name, code, group, a one-line
 * description, and the card `sigc explain` prints (why, how to fix, a bad
 * and an idiomatic example). Its check is in check.sig's walk.
 */

use[def from std::nit::table];

export func restriction_lints[] {
    def[
        "undocumented-unsafe",
        "N015",
        5,
        "A public unsafe function without a '// unsafe: <reason>' line directly above it, or such a line above anything else",
        "A public unsafe function puts its rules on every caller, so it says why it is unsafe.",
        "Write // unsafe: <reason> on the line directly above it.",
        "public @unsafe func peek[p: i64] return[i64] { ... }",
        "// unsafe: reads the address it is given\npublic @unsafe func peek[p: i64] return[i64] { ... }",
    ];
    def[
        "public-unsafe",
        "N016",
        5,
        "A public unsafe function that '[nit.config] public-unsafe' does not list, or a listed one that is gone",
        "The project keeps its public unsafe surface to a reviewed list.",
        "Make it private, internal or safe, or add \"path name\" to the list after review.",
        "// unsafe: maps raw memory\npublic @unsafe func map_raw[n: i64] return[i64] { ... }",
        "# nit.rules\n[config]\npublic-unsafe = [\"lib/mem map_raw\"]",
    ];
    def[
        "raw-offset",
        "N036",
        5,
        "A field read through deref[bitcast[p +% OFFSET, rawptr], T] with a constant offset",
        "A record read by byte offset says nothing of what the field is and breaks when the layout changes.",
        "Declare the record as a store and read the field by name through a typed pointer.",
        "expr len = deref[bitcast[s +% 16, rawptr], i64];",
        "store slice { mut data: i64; mut len: i64; }\nexpr len = bitcast[s, ptr[slice]].len;",
    ];
}
