// Test: string.strtok — whitespace-delimited token extraction
// expect-out-raw: hello\nworld\nfoo\na\nb\nc\n00a\nb\n00hello\n0hello\nworld\n0

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][line] size[128];
    vec[byte][tok]  size[64];
    expr[lp] = addr[line];
    expr[tp] = addr[tok];

    // ── Test 1: Two words separated by space ──
    eval string.strcopy["hello world", lp];
    mut expr[pos] = 0;
    expr[pp] = addr[pos];

    eval string.strtok[lp, tp, pp];   // token: "hello"
    op io.out[str][tp];
    op io.out[str]["\n"];

    eval string.strtok[lp, tp, pp];   // token: "world"
    op io.out[str][tp];
    op io.out[str]["\n"];

    // ── Test 2: Leading whitespace ──
    eval string.strcopy["  foo", lp];
    op set[pos] = 0;
    eval string.strtok[lp, tp, pp];   // token: "foo"
    op io.out[str][tp];
    op io.out[str]["\n"];

    // ── Test 3: Tab-separated tokens ──
    eval string.strcopy["a\tb\tc", lp];
    op set[pos] = 0;
    eval string.strtok[lp, tp, pp];   // token: "a"
    op io.out[str][tp];
    op io.out[str]["\n"];
    eval string.strtok[lp, tp, pp];   // token: "b"
    op io.out[str][tp];
    op io.out[str]["\n"];
    eval string.strtok[lp, tp, pp];   // token: "c"
    op io.out[str][tp];
    op io.out[str]["\n"];

    // ── Test 4: Exhausted (should return result = 0) ──
    eval string.strtok[lp, tp, pp];
    expr[r] = string[result];
    eval io.print[r];

    // ── Test 5: Empty string (should return result = 0) ──
    eval string.strcopy["", lp];
    op set[pos] = 0;
    eval string.strtok[lp, tp, pp];
    expr[r2] = string[result];
    eval io.print[r2];

    // ── Test 6: Multiple spaces between tokens ──
    eval string.strcopy["a    b", lp];
    op set[pos] = 0;
    eval string.strtok[lp, tp, pp];   // token: "a"
    op io.out[str][tp];
    op io.out[str]["\n"];
    eval string.strtok[lp, tp, pp];   // token: "b"
    op io.out[str][tp];
    op io.out[str]["\n"];
    eval string.strtok[lp, tp, pp];   // exhausted
    expr[r3] = string[result];
    eval io.print[r3];

    // ── Test 7: Only whitespace (no tokens) ──
    eval string.strcopy["   ", lp];
    op set[pos] = 0;
    eval string.strtok[lp, tp, pp];   // exhausted immediately
    expr[r4] = string[result];
    eval io.print[r4];

    // ── Test 8: Single token with no separator ──
    eval string.strcopy["hello", lp];
    op set[pos] = 0;
    eval string.strtok[lp, tp, pp];   // token: "hello"
    op io.out[str][tp];
    op io.out[str]["\n"];
    eval string.strtok[lp, tp, pp];   // exhausted
    expr[r5] = string[result];
    eval io.print[r5];

    // ── Test 9: Trailing whitespace after last token ──
    eval string.strcopy["hello   world   ", lp];
    op set[pos] = 0;
    eval string.strtok[lp, tp, pp];   // token: "hello"
    op io.out[str][tp];
    op io.out[str]["\n"];
    eval string.strtok[lp, tp, pp];   // token: "world"
    op io.out[str][tp];
    op io.out[str]["\n"];
    eval string.strtok[lp, tp, pp];   // exhausted
    expr[r6] = string[result];
    eval io.print[r6];
}
