// Statement splicing and hygiene (book 22.15.3-22.15.4): a generator called
// as a statement splices statements; the bindings its code declares are
// fresh in every instance, so a second swap in the same body does not
// clash, and the caller's own `tmp` is not captured. @insert[g[...]] is
// the same call, written explicitly, as a statement or an expression.
// expect-out: 7 1 2 14
use[std::io];
@comptime func swap_[a: expr, b: expr] return[expr] {
    return @ast {
        expr tmp = a;
        set a = b;
        set b = tmp;
    };
}
@comptime func twice[x: expr] return[expr] {
    return @ast { x + x };
}
func main[] {
    mut x: i64 = 1;
    mut y: i64 = 2;
    mut tmp: i64 = 7;
    swap_[x, y];
    swap_[x, tmp];
    @insert[swap_[y, y]];
    io::print[x, " ", y, " ", tmp, " ", @insert[twice[x]], "\n"];
}
