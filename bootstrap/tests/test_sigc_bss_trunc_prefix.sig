// Regression: the bss_register_name collision check must NOT compare a
// truncated "<store>_<var>" prefix. Identifiers have no length cap (the
// lexer stores pointer+len), so a legitimate top-level variable whose name
// is exactly the 127-char truncated prefix of a long store field's combined
// name is a DIFFERENT symbol. Pre-fix, ident_equal matched the truncated
// prefix and the name was falsely rejected (rax=0), dropping its BSS slot -
// the reference below then produced an undefined var_<name> at assembly.
// Post-fix, the entry is skipped without a verdict and this compiles.
// expect-out-raw: 42

use[std.io];

store[Lo] {
    field[aaa];
    field[bbb];
    // 260-char field: combined "Lo_<field>" = 263 chars, overflows the
    // 128-byte collision-check buffer (truncates at 127 = "Lo_" + 124 f's).
    field[ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff];
}

// Top-level var named EXACTLY the truncated prefix (127 chars):
expr[Lo_ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff] = 42;

declare func[helper(argc[int], argv[ptr])] return[void] {
}

declare func[main()] return[void] {
    op io.out[int][Lo_ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff];
}
