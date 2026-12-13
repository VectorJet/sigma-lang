// @hasOp (book 22.5): a compile-time bool; in a generic instance the
// false branch of if[@hasOp[T, "op"]] is dropped unchecked.
// expect-out: true false false
// expect-out: do it none
use[std::io];
store A {
    x: i64;
    op fix[self: A] return[str] { return "do it"; }
}
store B { y: i64; }
func hint[T][v: T] return[str] {
    if[@hasOp[T, "fix"]] {
        return v.fix[];
    };
    return "none";
}
func main[] return[i64] {
    io::println[[@hasOp[A, "fix"], " ", @hasOp[B, "fix"], " ", @hasOp[A, "fi"]]];
    io::println[[hint[A[x = 1]], " ", hint[B[y = 2]]]];
    return 0;
}
