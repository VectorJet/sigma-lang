// test_should_pass_module_alias_members.sig — Phase 4 Step 6.2 follow-up:
// use[path as alias] module members resolve through the alias in every
// position: qualified read (const/expr/pred), qualified indexed read
// (vec[i]), qualified call (func), the module.store.op chain, and 3-deep
// imports. Before the alias-aware module lookups, every one of these fell
// through to the store/array paths — const reads errored E028 and
// vec[i]/func[arg] calls MISCOMPILED to the bare argument value.
// expect-out-raw: C=7X=10P=0V1=0F=12ABS=5BOX=8C2=8

use[std.io];
use[memberkinds as mk];
use[math as mt];
use[aa.bb.cc as c2];

declare func[main] {
    op io.out[str]["C="];
    op io.out[int][mk.MC];
    op io.out[str]["X="];
    op io.out[int][mk.MX];
    op io.out[str]["P="];
    expr[pv] = mk.MP;
    op io.out[int][pv];
    op io.out[str]["V1="];
    op io.out[int][mk.MV[1]];
    op io.out[str]["F="];
    op io.out[int][mk.MF[5]];
    op io.out[str]["ABS="];
    op io.out[int][mt.abs[-5]];
    op io.out[str]["BOX="];
    expr[b0] = mt.mathbox.init[5];
    expr[b1] = mt.mathbox.add[3];
    expr[b2] = mt.mathbox.total[];
    op io.out[int][b2];
    op io.out[str]["C2="];
    op io.out[int][c2.double[4]];
}
