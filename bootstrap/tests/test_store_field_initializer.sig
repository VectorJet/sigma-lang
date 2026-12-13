// test_store_field_initializer.sig — public store var with initial value
// Tests that public var[x] = 42; initializes the store's global field to
// 42 at program load time, and that it can be read/written via the local
// bracket form store[field] (:: is external-only since Phase 4 Step 2).
// expect-out-raw: 4299078\n

use[std.io];

store[config] {
    public var[x] = 42;        // initialized to 42
    public var[y] = 99;        // initialized to 99
    public var[z];              // no initializer (default 0)
}

declare func[main()] return[void] {
    // ── 1. Read initial values (local bracket form) ───────────────────
    expr[vx] = config[x];
    expr[vy] = config[y];
    expr[vz] = config[z];

    if[vx != 42] { op io.out[str]["FAIL: config::x initial\n"]; halt; };
    if[vy != 99] { op io.out[str]["FAIL: config::y initial\n"]; halt; };
    if[vz != 0]  { op io.out[str]["FAIL: config::z initial (should be 0)\n"]; halt; };

    // ── 2. Overwrite via bracket form and verify ──────────────────────
    op set[config[x]] = 7;
    op set[config[y]] = 8;

    expr[vx2] = config[x];
    expr[vy2] = config[y];

    if[vx2 != 7] { op io.out[str]["FAIL: config::x after write\n"]; halt; };
    if[vy2 != 8] { op io.out[str]["FAIL: config::y after write\n"]; halt; };

    // ── 3. addr[store[field]] pattern ──────────────────────────────────
    expr[px] = addr[config[x]];
    op set[qword[px]] = 100;
    expr[vx3] = config[x];
    if[vx3 != 100] { op io.out[str]["FAIL: addr config::x\n"]; halt; };

    // ── Output ─────────────────────────────────────────────────────────
    op io.out[int][vx];    // 42
    op io.out[int][vy];    // 99
    op io.out[int][vz];    // 0
    op io.out[int][vx2];   // 7
    op io.out[int][vy2];   // 8
    op io.out[str]["\n"];
}
