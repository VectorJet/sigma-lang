// test_store_func_field_null.sig — calling a null func-typed store field
//
// A nullable func field (func[..] | null) left at null is caught by the same
// runtime null-pointer check as func-var pointers: the indirect call through
// registry[optional][5] terminates with "Null pointer dereference".
// expect-halt

use[std.io];

store[registry] {
    func[int] return[int] | null [optional];
}

declare func[dbl(a)] return[int] {
    return a * 2;
}

declare func[main()] return[void] {
    op set[registry[optional]] = null;
    expr[r5] = registry[optional][5];
    op io.out[int][r5];
}
