// (T) in a type groups, as (x) does in an expression, and (T,) is a tuple
// of one; so a name hole (name) can stand where a type goes in quoted
// declarations (book 22.15.1).
// expect-out: 5 7 | 3.5
use[std::io];
syntax item wrapper name: ident ":" t: type => wrapper_impl;
@comptime func wrapper_impl[name: code, t: type] return[expr] {
    return @ast {
        store (name) { v: t; }
        func (name)_add[a: (name), b: (name)] return[(name)] { return (name)[v = a.v + b.v]; }
    };
}
wrapper meters: f64;
func first[p: (i64,)] return[(i64)] {
    return p[0];
}
func main[] {
    expr t: (i64,) = (5,);
    expr g: (i64) = 7;
    expr m = meters_add[meters[v = 1.5], meters[v = 2.0]];
    io::print[first[t], " ", g, " | ", m.v, "\n"];
}
