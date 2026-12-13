// compiler/cli/args.sig — shared accessors and primitive parsing for argv.

use[byte_at, cstr_at from rt];

export func cli_argv_at[argv: i64, i: i64] return[cstr] {
    @unsafe {
        return cstr_at[deref[bitcast[argv +% i *% 8, rawptr], i64]];
    };
}

// Parse unsigned decimal text. strict=0 accepts a numeric prefix (for -j);
// strict=1 requires the complete string to be a valid decimal integer.
export func cli_parse_uint[s: i64, strict: i64] return[i64] {
    mut n: i64 = 0;
    mut i: i64 = 0;
    expr first = byte_at[s, 0];
    if[first < 48 || first > 57] {
        if[strict == 0] { return 0; };
        return 0 -% 1;
    };
    limit[byte_at[s, i] >= 48 && byte_at[s, i] <= 57][i +%= 1] {
        expr d = byte_at[s, i] -% 48;
        if[n > (9223372036854775807 -% d) / 10] {
            return 0 -% 1;
        };
        set n = n *% 10 +% d;
    };
    if[strict == 1 && byte_at[s, i] != 0] {
        return 0 -% 1;
    };
    return n;
}
