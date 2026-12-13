// test_store_public_all_types.sig — bracket-form access on ALL store public var types
//
// Tests that store[field] works for:
//   public var[x]     — int field (via bracket read/write)
//   public var[y]     — byte field (via bracket read/write)
//   public vec[byte][buf] size[16] — vec[byte] field (via addr[store[field]])
//   private var[secret] — private field should NOT be accessible
//
// Phase 4 Step 2: `::` is the EXTERNAL-only access operator — same-file
// stores use the bracket form store[field] (or addr[store[field]] for the
// field's address). `::` on a same-file store is error[E040].
// expect-out-raw: 4299ABC7\n

use[std.io];

store[test] {
    public var[x];           // int field
    public var[y];           // byte field
    public vec[byte][buf] size[16];  // vec[byte] field
    var[secret];             // private — NOT accessible
}

declare func[main()] return[void] {
    // ── 1. Read/write int field via bracket form ─────────────────────
    op set[test[x]] = 42;
    expr[vx] = test[x];
    if[vx != 42] { op io.out[str]["FAIL: int field\n"]; halt; };
    op io.out[int][vx];  // 42

    // ── 2. Read/write byte field via bracket form ────────────────────
    op set[test[y]] = 99;
    expr[vy] = test[y];
    if[vy != 99] { op io.out[str]["FAIL: byte field\n"]; halt; };
    op io.out[int][vy];  // 99

    // ── 3. Access vec[byte] field via addr[store[field]] ─────────────
    expr[bp] = addr[test[buf]];
    op set[deref[bp + 0]] = 65;   // 'A'
    op set[deref[bp + 1]] = 66;   // 'B'
    op set[deref[bp + 2]] = 67;   // 'C'
    expr[c0] = deref[bp + 0];
    expr[c1] = deref[bp + 1];
    expr[c2] = deref[bp + 2];
    if[c0 != 65] { op io.out[str]["FAIL: vec buf[0]\n"]; halt; };
    if[c1 != 66] { op io.out[str]["FAIL: vec buf[1]\n"]; halt; };
    if[c2 != 67] { op io.out[str]["FAIL: vec buf[2]\n"]; halt; };
    // Exercise byte as a variadic io.out type using values read from the vec.
    op io.out[byte, c0, byte, c1, byte, c2];

    // ── 4. Verify addr[test[x]] also works (address-of) ──────────────
    expr[px] = addr[test[x]];   // address of x
    op set[qword[px]] = 7;
    expr[vx2] = test[x];
    if[vx2 != 7] { op io.out[str]["FAIL: addr[int] via bracket\n"]; halt; };
    op io.out[int][vx2];  // 7

    op io.out[str]["\n"];
}
