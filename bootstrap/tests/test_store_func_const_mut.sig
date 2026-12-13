// test_store_func_const_mut.sig — mut func-typed store consts are rebindable
//
// const[func[..] return[..]][cb] = addr[add] inside a store body is immutable
// by default (E009 on op set). Declaring it `mut const[...]` makes the slot a
// rebindable function pointer, exactly like a mutable func field: op set
// rebinds it (with E011 signature checking), and store[cb][args] dispatches
// through whichever handler is current. Reads before the first rebind use the
// .data-initialized default (var_<store>_<cb>: dq add).
// expect-out-raw: 15\n22\n20\n42\n42\n

use[std.io];

store[reg] {
    mut const[func[int, int] return[int]][cb] = addr[add];
    mut const[func[int] return[int] | null][nc] = null;
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[mul(a, b)] return[int] {
    return a * b;
}

declare func[dbl(a)] return[int] {
    return a * 2;
}

declare func[main()] return[void] {
    // 1. default handler from the .data initializer
    expr[r1] = reg[cb][10, 5];
    op io.out[int][r1];  // 15
    op io.out[str]["\n"];

    // 2. rebind to a different handler and call again
    op set[reg[cb]] = addr[sub];
    expr[r2] = reg[cb][30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 3. rebind again
    op set[reg[cb]] = addr[mul];
    expr[r3] = reg[cb][4, 5];
    op io.out[int][r3];  // 20
    op io.out[str]["\n"];

    // 4. copy the current handler to a local and call through it
    expr[f] = reg[cb];
    expr[r4] = f[6, 7];
    op io.out[int][r4];  // 42
    op io.out[str]["\n"];

    // 5. nullable mut const: rebind from null to a real handler
    op set[reg[nc]] = addr[dbl];
    expr[r5] = reg[nc][21];
    op io.out[int][r5];  // 42
    op io.out[str]["\n"];
}
