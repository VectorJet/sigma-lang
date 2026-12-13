// @hasOp mixed with a run-time value (book 22.5): `@hasOp[T, "fix"] && n > 0`
// is false for a T without fix (the branch is dropped unchecked) and a
// run-time test for one with it, whose branches may then use fix; `||`
// with a true @hasOp folds to true.
// expect-out: A3:fix A0:skip B3:skip | A:always B:runtime-yes B:runtime-no | A:neg-fix B:neg-none
use[std::io];
store A {
    x: i64;
    op fix[self: A] return[str] { return "fix"; }
}
store B { y: i64; }
func gated[T][v: T, n: i64] return[str] {
    if[@hasOp[T, "fix"] && n > 0] {
        return v.fix[];
    } else {
        return "skip";
    };
}
func either[T][v: T, n: i64] return[str] {
    if[@hasOp[T, "fix"] || n > 0] {
        if[@hasOp[T, "fix"]] { return "always"; };
        return "runtime-yes";
    };
    return "runtime-no";
}
func neg[T][v: T, n: i64] return[str] {
    if[!@hasOp[T, "fix"] || n < 0] {
        return "neg-none";
    } else {
        return cat_fix[T][v];
    };
}
func cat_fix[T][v: T] return[str] {
    if[@hasOp[T, "fix"]] { return "neg-fix"; };
    return "?";
}
func main[] {
    expr a = A[x = 1];
    expr b = B[y = 2];
    io::print["A3:", gated[A][a, 3], " A0:", gated[A][a, 0], " B3:", gated[B][b, 3],
              " | A:", either[A][a, 0], " B:", either[B][b, 1], " B:", either[B][b, 0],
              " | A:", neg[A][a, 1], " B:", neg[B][b, 1], "\n"];
}
