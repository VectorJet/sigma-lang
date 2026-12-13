// skip
// stdin: 42\nA\n99\ntrue\n7\nB\n

use[std.io];

declare func[main] {
    // ─── Test 1: op io.in[int, addr[x]] — variadic int read ──────────────
    expr[x] = 0;
    op io.in[int, addr[x]];
    op io.out[int][x];

    // ─── Test 2: op io.in[byte, addr[b]] — variadic byte read ────────────
    expr[b] = 0;
    op io.in[byte, addr[b]];
    op io.out[byte][b];

    // ─── Test 3: op io.in[int][addr[x2]] — two-bracket int read ──────────
    expr[x2] = 0;
    op io.in[int][addr[x2]];
    op io.out[int][x2];

    // ─── Test 4: op io.in[byte][addr[b2]] — two-bracket byte read ────────
    expr[b2] = 0;
    op io.in[byte][addr[b2]];
    op io.out[byte][b2];

    // ─── Test 5: op io.in[bool, addr[flag]] — variadic bool read ─────────
    expr[flag] = 0;
    op io.in[bool, addr[flag]];
    op io.out[bool][flag];

    // ─── Test 6: op io.in[int, addr[mx], byte, addr[mb]] — mixed variadic ─
    expr[mx] = 0;
    expr[mb] = 0;
    op io.in[int, addr[mx], byte, addr[mb]];
    op io.out[int][mx];
    op io.out[byte][mb];
}
