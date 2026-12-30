/*
 * std/nit/idiom — the idiom lints: code with a plainer Sigma spelling (warn).
 *
 * Each def[] is a lint's table entry: name, code, group, a one-line
 * description, and the card `sigc explain` prints (why, how to fix, a bad
 * and an idiomatic example). Its check is in check.sig's walk.
 */

use[def from std::nit::table];

export func idiom_lints[] {
    def[
        "empty-if",
        "N004",
        3,
        "An 'if' with an empty body and no 'else'",
        "The condition is evaluated and nothing happens either way.",
        "Fill in the body, or drop the if.",
        "if[ready] {\n};",
        "if[ready] {\n    start[];\n};",
    ];
    def[
        "constant-condition",
        "N005",
        3,
        "An 'if' or 'limit' condition that is a constant ('true', '1 == 1')",
        "A constant condition decides the branch before the program runs.",
        "Write the real condition; limit { } is the loop that runs until it breaks.",
        "limit[1 == 1] {\n    step[];\n};",
        "limit {\n    step[];\n};",
    ];
    def[
        "print-pair",
        "N006",
        3,
        "Two 'io::out' / 'io::print' statements in a row, on one line or on consecutive lines",
        "io::print takes any number of values, so two print statements do the work of one.",
        "Write one io::print with the values of both, in order.",
        "io::out[n];\nio::print[\" items\\n\"];",
        "io::print[n, \" items\\n\"];",
    ];
    def[
        "bool-compare",
        "N007",
        3,
        "A comparison with 'true' or 'false'",
        "Comparing a bool with a bool literal only restates the bool.",
        "Write the condition itself, or !condition for == false.",
        "if[done == false] {\n    step[];\n};",
        "if[!done] {\n    step[];\n};",
    ];
    def[
        "redundant-bool",
        "N008",
        3,
        "An 'if' / 'else' whose branches return 'true' and 'false'",
        "The branches return the condition's own value.",
        "Return the condition, or its negation.",
        "if[n > 0] {\n    return true;\n} else {\n    return false;\n};",
        "return n > 0;",
    ];
    def[
        "collapsible-if",
        "N009",
        3,
        "An 'if' whose whole body is another 'if', neither with an 'else'",
        "Two nested ifs with no else run their body when both conditions hold.",
        "Join the conditions with && in one if.",
        "if[n > 0] {\n    if[ready[]] {\n        go[];\n    };\n};",
        "if[n > 0 && ready[]] {\n    go[];\n};",
    ];
    def[
        "needless-return",
        "N010",
        3,
        "A bare 'return;' as a function's last statement",
        "The function returns there anyway.",
        "Drop the return.",
        "func log[s: str] {\n    io::print[s, \"\\n\"];\n    return;\n}",
        "func log[s: str] {\n    io::print[s, \"\\n\"];\n}",
    ];
    def[
        "c-idiom",
        "N029",
        3,
        "A C library function called where Sigma's standard library has the native construct",
        "The C function takes raw pointers and NUL-terminated text; the Sigma one is checked.",
        "Use the std function the message names.",
        "use[c::string];\nexpr n = strlen[name];",
        "expr n = name.len;",
    ];
    def[
        "unused-binding",
        "N030",
        3,
        "A local binding that is never read",
        "The value is computed and dropped; a name nothing reads usually means a bug or leftover code.",
        "Drop the binding, or call it as a statement to keep it for its effect; prefix _ to keep it.",
        "expr old = deref[p];\nset deref[p] = v;",
        "set deref[p] = v;",
    ];
    def[
        "unused-import",
        "N031",
        3,
        "A 'use' name that nothing in the module refers to",
        "An unused import adds a dependency and misleads readers about what the module uses.",
        "Remove the name from the use.",
        "use[equal, trim from std::core::strings];\nfunc f[s: str] return[str] { return trim[s]; }",
        "use[trim from std::core::strings];\nfunc f[s: str] return[str] { return trim[s]; }",
    ];
    def[
        "guard-clause",
        "N034",
        3,
        "An 'else' branch that always exits while the 'if' branch can continue",
        "The exiting branch is a guard: keeping it in an else adds a level of nesting to the normal path.",
        "Invert the condition and handle the exiting branch first; let the normal path continue after the if.",
        "if[ready] {\n    work[];\n} else {\n    return;\n};",
        "if[!ready] {\n    return;\n};\nwork[];",
    ];
    def[
        "needless-unsafe",
        "N035",
        3,
        "An @unsafe { } block in which nothing needs unsafe",
        "The block grants a capability nothing uses (nothing in it needs unsafe, the function is already @unsafe, or its effect[...] clause already allows it): it adds nesting and hides where raw memory really is.",
        "Drop the @unsafe { } and keep its statements, or narrow it to the operation that needs it.",
        "func area[w: i64, h: i64] return[i64] {\n    @unsafe {\n        return w *% h;\n    };\n}",
        "func area[w: i64, h: i64] return[i64] {\n    return w *% h;\n}",
    ];
}
