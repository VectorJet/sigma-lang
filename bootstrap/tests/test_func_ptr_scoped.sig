// test_func_ptr_scoped.sig — per-function scoping of the func_var_table
//
// Regression: a function-pointer variable named `fp` in one function used to
// poison the global func_var_table, so a PLAIN variable also named `fp` in
// another function was misclassified as an indirect call — `fp[0]` emitted
// `call rax` on the vec slot (a jump to address 7) and segfaulted. Func vars
// are now scoped to their declaring function: foo's `fp` stays an indirect
// call, bar's `fp` stays a plain vec indexed like an array.
// expect-out-raw: 15\n7\n16\n

use[std.io];

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[foo()] return[void] {
    mut expr[func[int, int] return[int]][fp] = addr[add];

    // indirect expression call through the func var
    expr[r1] = fp[10, 5];
    op io.out[int][r1];
    op io.out[str]["\n"];

    // rebind + call again — still a func var in this scope
    expr[r2] = fp[3, 4];
    op io.out[int][r2];
    op io.out[str]["\n"];
}

declare func[bar()] return[void] {
    // same name, but a plain vec here — must stay array indexing
    vec[int][fp] size[4];
    op set[fp[0]] = 7;
    op set[fp[1]] = 9;

    expr[r3] = fp[0] + fp[1];
    op io.out[int][r3];
    op io.out[str]["\n"];
}

declare func[main()] return[void] {
    eval foo[];
    eval bar[];
}
