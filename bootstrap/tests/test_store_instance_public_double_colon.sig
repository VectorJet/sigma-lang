// test_store_instance_public_double_colon.sig
// Tests that store instances work alongside public field access.
//   store[point] { public var[x]; public var[y]; }
//   expr[p] = point[x=10, y=20];    // instance
//   op set[point[x]] = 42;          // same-file store field (bracket form)
//   p.x                             // via dot (instance field)
//
// Phase 4 Step 2: `::` is the EXTERNAL-only access operator — same-file
// stores use the bracket form store[field] (or addr[store[field]] for the
// field's address). `::` on a same-file store is error[E040].
// expect-out-raw: 42991010078\n

use[std.io];

store[point] {
    public var[x];
    public var[y];
}

declare func[main()] return[void] {
    // ── 1. Instance dot access (baseline) ────────────────────────────
    expr[p1] = point[x = 10, y = 20];
    expr[p2] = point[x = 100, y = 200];

    expr[v1] = p1.x;
    expr[v2] = p1.y;
    expr[v3] = p2.x;
    expr[v4] = p2.y;

    if[v1 != 10]   { op io.out[str]["FAIL: p1.x initial\n"]; halt; };
    if[v2 != 20]   { op io.out[str]["FAIL: p1.y initial\n"]; halt; };
    if[v3 != 100]  { op io.out[str]["FAIL: p2.x initial\n"]; halt; };
    if[v4 != 200]  { op io.out[str]["FAIL: p2.y initial\n"]; halt; };

    // ── 2. Bracket-form access to store global vars ──────────────────
    op set[point[x]] = 42;
    op set[point[y]] = 99;

    expr[gx] = point[x];
    expr[gy] = point[y];

    if[gx != 42] { op io.out[str]["FAIL: point[x]\n"]; halt; };
    if[gy != 99] { op io.out[str]["FAIL: point[y]\n"]; halt; };

    // ── 3. Verify instances are NOT affected by store-global writes ──
    // Instance fields are stack-local; bracket writes touch the store's
    // BSS vars. They should be independent.
    expr[v5] = p1.x;
    expr[v6] = p1.y;
    expr[v7] = p2.x;
    expr[v8] = p2.y;

    if[v5 != 10]   { op io.out[str]["FAIL: p1.x after store write\n"]; halt; };
    if[v6 != 20]   { op io.out[str]["FAIL: p1.y after store write\n"]; halt; };
    if[v7 != 100]  { op io.out[str]["FAIL: p2.x after store write\n"]; halt; };
    if[v8 != 200]  { op io.out[str]["FAIL: p2.y after store write\n"]; halt; };

    // ── 4. addr[store[field]] pattern (address-of) ───────────────────
    expr[px] = addr[point[x]];
    expr[py] = addr[point[y]];
    op set[qword[px]] = 7;
    op set[qword[py]] = 8;
    expr[gx2] = point[x];
    expr[gy2] = point[y];
    if[gx2 != 7] { op io.out[str]["FAIL: addr point[x]\n"]; halt; };
    if[gy2 != 8] { op io.out[str]["FAIL: addr point[y]\n"]; halt; };

    // ── 5. Write to instance fields, verify store globals unaffected ─
    op set[p1.x] = 999;
    op set[p2.y] = 777;

    expr[gx3] = point[x];
    expr[gy3] = point[y];
    if[gx3 != 7] { op io.out[str]["FAIL: store global after instance write\n"]; halt; };
    if[gy3 != 8] { op io.out[str]["FAIL: store global after instance write\n"]; halt; };

    // ── Output summary ───────────────────────────────────────────────
    op io.out[int][gx];   // 42  — store global
    op io.out[int][gy];   // 99
    op io.out[int][v5];   // 10  — instance (should be unchanged)
    op io.out[int][v7];   // 100
    op io.out[int][gx2];  // 7   — addr[store[field]] pattern
    op io.out[int][gy2];  // 8
    op io.out[str]["\n"];
}
