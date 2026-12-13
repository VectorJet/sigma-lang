// @hasOp under !, && and || (book 22.5): the condition folds in each
// generic instance; the branch not taken is dropped unchecked and the taken
// one may use the named parameters' ops, else branches included.
// expect-out: A:fix B:none
// expect-out: A:plain B:fixless
// expect-out: AC:both AB:one BB:neither
use[std::io];
store A {
    x: i64;
    op fix[self: A] return[str] { return "fix"; }
}
store B { y: i64; }
store C {
    z: i64;
    op fix[self: C] return[str] { return "cfix"; }
    op why[self: C] return[str] { return "cwhy"; }
}
func hint[T][v: T] return[str] {
    if[!@hasOp[T, "fix"]] {
        return "none";
    } else {
        return v.fix[];
    };
}
func label[T][v: T] return[str] {
    if[!(@hasOp[T, "fix"])] {
        return "fixless";
    };
    return "plain";
}
func pair[T, U][a: T, b: U] return[str] {
    if[@hasOp[T, "fix"] && @hasOp[U, "why"]] {
        a.fix[];
        b.why[];
        return "both";
    } elif[@hasOp[T, "fix"] || @hasOp[U, "fix"]] {
        return "one";
    };
    return "neither";
}
func main[] return[i64] {
    io::println[["A:", hint[A[x = 1]], " B:", hint[B[y = 2]]]];
    io::println[["A:", label[A[x = 1]], " B:", label[B[y = 2]]]];
    io::println[["AC:", pair[A[x = 1], C[z = 3]], " AB:", pair[A[x = 1], B[y = 2]], " BB:", pair[B[y = 2], B[y = 2]]]];
    return 0;
}
