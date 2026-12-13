// ──────────────────────────────────────────────────────────────
// Passing companion: test_sem_ident_equal_pass
//
// Calls all 16 functions from test_sem_ident_equal with CORRECT
// int arguments. Each function outputs a unique number via
// io.out[int].
//
// If sem_ident_equal has a false-positive bug (matching wrong
// function names), the output will be in the wrong order or
// contain wrong numbers. This guards against that case.
//
// Expected output: concatenation of 1..16: "12345678910111213141516"
// ──────────────────────────────────────────────────────────────
// expect-out-raw: 12345678910111213141516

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
    // Call each function with its index as the argument.
    // If sem_ident_equal has a false positive (mismatched name),
    // the wrong function will execute and produce a wrong number.
    eval a[1];
    eval ab[2];
    eval abc[3];
    eval f[4];
    eval needs_int[5];
    eval very_long_identifier_name[6];
    eval _underscore_test[7];
    eval with_underscore[8];
    eval func_a[9];
    eval func_b[10];
    eval aaa[11];
    eval aaa_alt[12];
    eval fn1[13];
    eval fn2[14];
    eval fn_a[15];
    eval fn_b[16];
}
