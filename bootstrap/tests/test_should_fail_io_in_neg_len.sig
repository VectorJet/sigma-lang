// expect-halt

use[std.io];

// Negative length test: io.in[str, addr[buf], len, -1]
// At runtime, the len handler checks if maxlen (popped into rdx) is
// negative via `test rdx, rdx; js .neg_len_fail`.
// Expected: stderr contains 'Negative length in read', exit code 1.
declare func[main]() return[void] {
    vec[byte][buf] size[16];
    expr[bp] = addr[buf];
    op io.in[str, addr[bp], len, -1];
}
