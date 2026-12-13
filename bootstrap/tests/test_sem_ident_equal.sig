// ──────────────────────────────────────────────────────────────
// Unit test: sem_ident_equal (function signature lookup)
//
// This test exercises sem_ident_equal through sem_func_find,
// called during argument type checking of eval statements.
//
// If sem_ident_equal is broken (e.g. rdi corruption from mov dil),
// function names won't match and type checking is silently skipped,
// causing this test to COMPILE SUCCESSFULLY instead of failing.
//
// Edge cases covered:
//   Single-char name:    a
//   Two-char name:       ab
//   Three-char name:     abc
//   Short name:          f
//   Medium name:         needs_int
//   Long name:           very_long_identifier_name
//   Underscore prefix:   _underscore_test
//   Underscore middle:   with_underscore
//   Similar (diff end):  func_a, func_b
//   Repeated chars:      aaa, aaa_alt
//   Numeric suffix:      fn1, fn2
//   Alpha suffix:        fn_a, fn_b
// ──────────────────────────────────────────────────────────────
// expect-error: 1 error[S007]

use[std.io];

// --- Short identifiers ---
declare func[a(x[int])] {
    op io.out[int][x];
}

declare func[ab(x[int])] {
    op io.out[int][x];
}

declare func[abc(x[int])] {
    op io.out[int][x];
}

declare func[f(x[int])] {
    op io.out[int][x];
}

// --- Medium length ---
declare func[needs_int(x[int])] {
    op io.out[int][x];
}

// --- Long identifier ---
declare func[very_long_identifier_name(x[int])] {
    op io.out[int][x];
}

// --- Underscore ---
declare func[_underscore_test(x[int])] {
    op io.out[int][x];
}

declare func[with_underscore(x[int])] {
    op io.out[int][x];
}

// --- Similar names differing by one char ---
declare func[func_a(x[int])] {
    op io.out[int][x];
}

declare func[func_b(x[int])] {
    op io.out[int][x];
}

// --- Names with repeating chars ---
declare func[aaa(x[int])] {
    op io.out[int][x];
}

declare func[aaa_alt(x[int])] {
    op io.out[int][x];
}

// --- Names with numeric/alpha suffixes ---
declare func[fn1(x[int])] {
    op io.out[int][x];
}

declare func[fn2(x[int])] {
    op io.out[int][x];
}

declare func[fn_a(x[int])] {
    op io.out[int][x];
}

declare func[fn_b(x[int])] {
    op io.out[int][x];
}

declare func[main]() return[void] {
    // All calls pass string where int is expected.
    // If sem_ident_equal is broken, sem_func_find returns 0 (not found),
    // type checking is skipped, and compilation SUCCEEDS (false pass).
    // If working correctly, each call produces a type mismatch error.
    eval a["x"];
    eval ab["x"];
    eval abc["x"];
    eval f["x"];
    eval needs_int["x"];
    eval very_long_identifier_name["x"];
    eval _underscore_test["x"];
    eval with_underscore["x"];
    eval func_a["x"];
    eval func_b["x"];
    eval aaa["x"];
    eval aaa_alt["x"];
    eval fn1["x"];
    eval fn2["x"];
    eval fn_a["x"];
    eval fn_b["x"];
}
