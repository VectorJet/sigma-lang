// ──────────────────────────────────────────────────────────────
// Test: eval with non-namespaced user-defined functions
//
// Calls user functions via eval without a namespace prefix.
// Relies on sem_func_find (via sem_ident_equal) to look up the
// function and type-check arguments against typed parameters.
// ──────────────────────────────────────────────────────────────
// expect-out-raw: Hello, World!\n

use[std.io];

declare func[greet(name[str])] return[void] {
    eval void io.out[str]["Hello, "];
    eval void io.out[str][name];
    eval void io.out[str]["!\n"];
}

declare func[main]() return[void] {
    eval void greet["World"];
}
