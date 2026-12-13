// Regression test: expression-level store-op calls (`expr[v] = store.op[]`)
// must dispatch to the store named by the base. Previously the op name was
// matched GLOBALLY across all stores, so with two stores exposing the same
// op name every call went to the first store in store_op_table — m01's
// get_tag silently called m00's. Now the base is resolved (alias-aware) and
// the (store, op) pair is matched, so a00.get_tag[] returns 100 and
// a01.get_tag[] returns 200.
// expect-out-raw: 100,200\n

use[std.io];
use[aliasmods.m00 as a00];
use[aliasmods.m01 as a01];

store[m00] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 100;
    };
    declare op[get_tag()] = tag;
}

store[m01] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 200;
    };
    declare op[get_tag()] = tag;
}

declare func[main()] return[void] {
    op a00.set_tag[];
    op a01.set_tag[];
    expr[v0] = a00.get_tag[];
    expr[v1] = a01.get_tag[];
    op io.out[int][v0];
    op io.out[str][","];
    op io.out[int][v1];
    op io.out[str]["\n"];
}
