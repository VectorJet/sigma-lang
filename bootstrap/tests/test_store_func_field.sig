// test_store_func_field.sig — direct calls through func-typed store fields
//
// store[registry] { func[str, int] return[int] [handler]; } declares a field
// whose value is a function pointer. store[field][args] calls it directly in
// expression position; the field can be rebound with op set; copies to locals
// keep working as indirect-call targets; nullable func fields (| null) call
// with the same runtime null check as func-var pointers.
// expect-out-raw: 42\n22\n60\n42\n

use[std.io];

store[registry] {
    func[int, int] return[int] [handler];
    func[int] return[int] | null [optional];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[dbl(a)] return[int] {
    return a * 2;
}

declare func[main()] return[void] {
    // 1. write the field, call it directly in expression position
    op set[registry[handler]] = addr[add];
    expr[r1] = registry[handler][20, 22];
    op io.out[int][r1];  // 42
    op io.out[str]["\n"];

    // 2. rebind the field and call again
    op set[registry[handler]] = addr[sub];
    expr[r2] = registry[handler][30, 8];
    op io.out[int][r2];  // 22
    op io.out[str]["\n"];

    // 3. copy the field to a local and call through the local
    expr[fp] = registry[handler];
    expr[r3] = fp[100, 40];
    op io.out[int][r3];  // 60
    op io.out[str]["\n"];

    // 4. nullable func field — non-null path
    op set[registry[optional]] = addr[dbl];
    expr[r4] = registry[optional][21];
    op io.out[int][r4];  // 42
    op io.out[str]["\n"];
}
