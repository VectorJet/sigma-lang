/*
 * std/zork/idioms — other languages' spellings and Sigma's
 *
 * idioms.reg — token patterns from other languages, and Sigma's spelling.
 *
 * PATTERN | WHY | FIX
 *
 * The parser consults this file only on its error path. A pattern is matched
 * against the source line at the error point; `_` stands for a space, and a
 * pattern that starts or ends with a letter must match a whole word. Specific
 * patterns come before general ones. The first match supplies `= why:` and
 * `= fix:` in place of the generic P001 advice.
 *
 * Keep entries grouped by what the programmer was trying to write. Within a
 * group, put the more specific patterns first.
 *
 * ── Declarations and functions ───────────────────────────────────────────
 *
 * The compiler embeds this file (sigma/zork/registry.sig, book 23.21), so it
 * is the single source of this data; a library declares its own the same way.
 */

mode[functional];

@zork idiom["fn_", "Sigma declares a function with func.", "Replace 'fn' with 'func'."];
@zork idiom["def_", "Sigma declares a function with func.", "Replace 'def' with 'func'."];
@zork idiom["function_", "Sigma declares a function with func.", "Replace 'function' with 'func'."];
@zork idiom["typedef_", "Sigma declares a type alias with type.", "Write type Name = ExistingType;."];
@zork idiom["enum_", "Sigma declares an enum with store[enum].", "Write store[enum] Name { First, Second }."];
@zork idiom["union_", "Sigma declares a union with store[union].", "Write store[union] Name { a: A, b: B }."];
@zork idiom["struct_", "Sigma declares a record with store.", "Write store Name { field: Type, ... }."];
@zork idiom["class_", "Sigma has stores and funcs, not classes.", "Write store Name { ... } and funcs over it."];
@zork idiom["bool_", "Sigma's boolean type is logical.", "Write logical, true and false."];

// ── Bindings ─────────────────────────────────────────────────────────────

@zork idiom[
    "let_",
    "Sigma declares a binding with expr.",
    "Replace 'let' with 'mut', or 'expr' if it never changes.",
];
@zork idiom["var_", "Sigma declares a binding with expr, not var.", "Use 'mut' if it changes, else 'expr'."];
@zork idiom["val_", "Sigma declares a binding with expr, not val.", "Use 'expr', or 'mut' if it changes later."];
@zork idiom["auto_", "Sigma declares a binding with expr, not auto.", "Use 'mut' if it changes, else 'expr'."];

// ── Loops and control flow ───────────────────────────────────────────────

@zork idiom[
    "while_(",
    "Sigma writes a loop condition in brackets.",
    "Write limit[c] { ... }.",
];
@zork idiom[
    "for_(",
    "Sigma has no C-style for statement.",
    "Write 'over[i = lo until hi] { ... }' for a half-open range.",
];
@zork idiom["foreach_(", "Sigma iterates with for[name in collection].", "Write for[item in items] { ... }."];
@zork idiom["switch_(", "Sigma matches with match.", "Write match[x] { pattern => value, ... }."];
@zork idiom["case_", "Sigma match arms are written pattern => value.", "Write the arm as pattern => value."];
@zork idiom["do_", "Sigma has no do-while loop.", "Write a limit loop and test the condition at its end."];
@zork idiom["goto_", "Sigma has no goto.", "Write a named limit loop, and use break or continue."];
@zork idiom["try_", "Sigma handles errors with a T!E result and catch.", "Return or propagate it, then catch it."];

// ── Values and operators ─────────────────────────────────────────────────

@zork idiom["nil", "Sigma writes the empty optional value as null.", "Replace 'nil' with 'null'."];
@zork idiom[
    "None",
    "Sigma writes the empty optional value as null.",
    "Replace 'None' with 'null', and the type with T or null.",
];
@zork idiom["++", "Sigma increments with set x += 1; ++ joins strings.", "Write set x += 1; to increment."];
@zork idiom["_?_", "Sigma has no ?: operator.", "Write if[c] { a } else { b }."];
@zork idiom["new_", "Sigma has no new operator.", "Construct with Name { field: value, ... }."];
@zork idiom["delete_", "Sigma has no delete operator.", "End the owner's lifetime by scope, or free it."];

// ── Modules and C interop ────────────────────────────────────────────────

@zork idiom["import_", "Sigma imports with use[...].", "Write use[std::io]; or use[name from std::io];."];
@zork idiom["#include", "C headers go inside a foreign block.", "Put #include \"name.h\" in foreign \"c\" { ... }."];
@zork idiom[
    "#_",
    "A # line starts an attribute, not a comment.",
    "Write comments with //, or an attribute as #[name].",
];
