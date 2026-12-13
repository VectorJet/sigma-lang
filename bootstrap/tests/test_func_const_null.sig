// test_func_const_null.sig — nullable func-typed const, initialized to null
//
// A const[func[..] | null][nc] = null is still registered as a func var
// (via its func type annotation), so nc[args] is a null-checked indirect
// call that traps at runtime instead of being misread as array indexing.
// expect-halt

use[std.io];

const[func[int] return[int] | null][nc] = null;

declare func[main()] return[void] {
    eval nc[21];   // runtime: "Null pointer dereference"
}
