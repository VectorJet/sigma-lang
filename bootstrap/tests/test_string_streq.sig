// Test: string.streq — null-terminated byte string equality
//
// Regression: the old pred[]-arm implementation ran both guards as
// independent ifs, so streq("", "x") returned 1 (both arms ran and the
// second overwrote result) — asymmetric with streq("x", "") == 0.
// With the elif fix, a byte mismatch always wins over reaching the end
// of a, so streq("", "x") == 0 like every other unequal pair.
// expect-out-raw: 0 1 1 0 0 0 0 1\n

use[std.io];
use[std.string];

declare func[main] {
    eval string.streq["", "x"];
    expr[r1] = string[result];       // empty vs non-empty: 0 (was 1)

    eval string.streq["", ""];
    expr[r2] = string[result];       // both empty: 1

    eval string.streq["x", "x"];
    expr[r3] = string[result];       // identical: 1

    eval string.streq["x", "y"];
    expr[r4] = string[result];       // mismatch: 0

    eval string.streq["x", ""];
    expr[r5] = string[result];       // non-empty vs empty: 0

    eval string.streq["ab", "abc"];
    expr[r6] = string[result];       // a is a prefix, ends early: 0

    eval string.streq["abc", "ab"];
    expr[r7] = string[result];       // b is a prefix, ends early: 0

    eval string.streq["hello", "hello"];
    expr[r8] = string[result];       // identical: 1

    op io.out[int][r1];
    op io.out[str][" "];
    op io.out[int][r2];
    op io.out[str][" "];
    op io.out[int][r3];
    op io.out[str][" "];
    op io.out[int][r4];
    op io.out[str][" "];
    op io.out[int][r5];
    op io.out[str][" "];
    op io.out[int][r6];
    op io.out[str][" "];
    op io.out[int][r7];
    op io.out[str][" "];
    op io.out[int][r8];
    op io.out[str]["\n"];
}
