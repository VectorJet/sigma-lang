// test_should_pass_module_member_kinds.sig — Phase 4 Step 6.2 parity sweep:
// every top-level member kind resolves identically through unified dot
// access, in read and call positions.
//   MC  const[int]  → qualified read
//   MX  expr bind   → qualified read
//   MP  pred        → qualified read (BSS slot)
//   MV  vec         → qualified INDEXED read (mod.vec[i] — fixed in 6.2)
//   MF  func        → qualified call (reads the module's own const MC)
// expect-out-raw: C=7X=10P=0V1=0F=12

use[std.io];
use[memberkinds];

declare func[main] {
    op io.out[str]["C="];
    op io.out[int][memberkinds.MC];
    op io.out[str]["X="];
    op io.out[int][memberkinds.MX];
    op io.out[str]["P="];
    expr[pv] = memberkinds.MP;
    op io.out[int][pv];
    op io.out[str]["V1="];
    op io.out[int][memberkinds.MV[1]];
    op io.out[str]["F="];
    op io.out[int][memberkinds.MF[5]];
}
