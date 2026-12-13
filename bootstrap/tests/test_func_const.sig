// test_func_const.sig — consts of function type
//
// const[func[..] return[..]][cb] = addr[add] declares an immutable
// function-pointer constant: the pointer is emitted in .data (dq <func>),
// so it is initialized at program load time, and cb is registered as a
// func var so cb[args] dispatches as an indirect call (expr and eval
// positions), works from every function, and copies to locals keep the
// indirect-call semantics.
// expect-out-raw: 15\n140\n42\n

use[std.io];

const[func[int, int] return[int]][cb] = addr[add];

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[helper()] return[void] {
    // consts are global — visible from every function
    expr[r] = cb[20, 22];
    op io.out[int][r];
    op io.out[str]["\n"];
}

declare func[main()] return[void] {
    // expression-position indirect call
    expr[r1] = cb[10, 5];
    op io.out[int][r1];
    op io.out[str]["\n"];

    // statement-position indirect call (result discarded)
    eval cb[30, 8];

    // copying the const to a local keeps indirect-call semantics
    expr[g] = cb;
    expr[r2] = g[100, 40];
    op io.out[int][r2];
    op io.out[str]["\n"];

    eval helper[];
}
