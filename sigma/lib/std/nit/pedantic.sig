/*
 * std/nit/pedantic — the pedantic lints: stricter rules; --pedantic turns them on (allow).
 *
 * Each def[] is a lint's table entry: name, code, group, a one-line
 * description, and the card `sigc explain` prints (why, how to fix, a bad
 * and an idiomatic example). Its check is in check.sig's walk.
 */

use[def from std::nit::table];

export func pedantic_lints[] {
    def[
        "too-many-params",
        "N011",
        4,
        "A function with more parameters than '[nit.config] too-many-params' (default 7)",
        "A long parameter list is hard to call correctly; its values usually belong together.",
        "Group related parameters in a store, or split the function.",
        "func rect[x: i64, y: i64, w: i64, h: i64, r: u8, g: u8, b: u8, a: u8] { }",
        "func rect[r: box, c: color] { }",
    ];
    def[
        "infinite-loop",
        "N012",
        4,
        "A 'limit' loop with no condition and no 'break', 'return' or 'halt' in it",
        "Nothing in the loop leaves it, so it runs until the program is stopped.",
        "Add the exit, or @nit allow it where the loop runs forever on purpose.",
        "limit {\n    poll[];\n};",
        "limit[!stopping[]] {\n    poll[];\n};",
    ];
    def[
        "missing-docs",
        "N013",
        4,
        "A public function without a comment above it",
        "Readers of a public function need to know what it does without reading its body.",
        "Write a // comment above it saying what it does.",
        "func area[r: box] return[i64] { return r.w * r.h; }",
        "// the box's area in square pixels\nfunc area[r: box] return[i64] { return r.w * r.h; }",
    ];
    def[
        "redundant-else",
        "N014",
        4,
        "An 'else' after an 'if' body that always returns, breaks or continues",
        "The if's body never falls through, so the else only adds nesting.",
        "Drop the else and unindent its body after the if.",
        "if[n == 0] {\n    return 0;\n} else {\n    return total / n;\n};",
        "if[n == 0] {\n    return 0;\n};\nreturn total / n;",
    ];
    def[
        "magic-number",
        "N032",
        4,
        "An integer literal other than -1, 0, 1 and 2 inside a function body",
        "A bare number says nothing about what it means, and changing it means finding every copy.",
        "Name it: const MAX_RETRIES: i64 = 5;.",
        "if[tries > 5] {\n    return Err[e];\n};",
        "const MAX_TRIES: i64 = 5;\n// ...\nif[tries > MAX_TRIES] {\n    return Err[e];\n};",
    ];
    def[
        "cyclomatic-complexity",
        "N033",
        4,
        "A function with more decision points than '[nit.config] cyclomatic-complexity' (default 25)",
        "Every branch is a path to test and read; past a point the function is hard to follow.",
        "Split the function into smaller ones with names.",
        "func handle[e: event] { if[...] { ... } elif[...] { ... } ... }",
        "func handle[e: event] {\n    match e.kind { ... };\n}",
    ];
    def[
        "deep-nesting",
        "N037",
        4,
        "Blocks nested deeper in a function than '[nit.config] max-nesting' (default 5)",
        "Each level is one more condition to hold in mind; deep code hides its normal path.",
        "Return early from the exceptional cases, or move the inner part into a function with a name.",
        "if[a] {\n    if[b] {\n        if[c] { ... };\n    };\n};",
        "if[!a || !b] {\n    return;\n};\nif[c] { ... };",
    ];
}
