// Syntax extensions (book 22.17): forms the language does not have,
// declared with syntax and expanded by generators: a statement (unless),
// a loop whose counter is hygienic (repeat; main's own i is untouched),
// an expression over any number of arguments (max_of), and an item that
// makes declarations (flags: one bit constant per name and perm_all).
// expect-out: small 6 100 9 124 7
use[std::io];
// unless[cond] { ... }: a statement form the language does not have
syntax stmt unless "[" cond: expr "]" body: block => unless_impl;
@comptime func unless_impl[cond: expr, body: code] return[expr] {
    return @ast {
        if[!(cond)] {
            body;
        };
    };
}
// repeat n { ... }: a counted loop; its counter is hygienic
syntax stmt repeat count: expr body: block => repeat_impl;
@comptime func repeat_impl[count: expr, body: code] return[expr] {
    return @ast {
        mut i: i64 = 0;
        limit[i < count][i += 1] {
            body;
        };
    };
}
// max_of(a, b, ...): an expression form over any number of arguments
syntax expr max_of "(" xs: expr,* ")" => max_impl;
@comptime func max_impl[xs: code] return[expr] {
    mut acc = xs[0];
    mut k: i64 = 1;
    limit[k < xs.len][k += 1] {
        expr x = xs[k];
        set acc = @ast { larger[acc, x] };
    };
    return acc;
}
func larger[a: i64, b: i64] return[i64] {
    if[a > b] {
        return a;
    };
    return b;
}
// flags Name { a, b, c }: an item form; one bit constant per name and
// Name_all with every bit
syntax item flags name: ident "{" fs: ident,* "}" => flags_impl;
@comptime func flags_impl[name: code, fs: code] return[expr] {
    mut out = @ast { };
    mut v: i64 = 1;
    mut k: i64 = 0;
    limit[k < fs.len][k += 1] {
        expr f = fs[k];
        set out = out ++ @ast {
            const (f): i64 = v;
        };
        set v = v * 2;
    };
    expr all = v - 1;
    return out ++ @ast {
        func (name)_all[] return[i64] { return all; }
    };
}
flags perm { read, write, exec }
func main[] {
    mut n: i64 = 0;
    mut i: i64 = 100;
    repeat 3 {
        set n += 2;
    };
    unless[n > 100] {
        io::print["small "];
    };
    io::print[n, " ", i, " ", max_of(3, 9, 4), " ", read, write, exec, " ", perm_all[], "\n"];
}
