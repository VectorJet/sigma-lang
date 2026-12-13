// Meta-types (book 1.1-1.8, 3.3.3, 16.2.2): meta-typed parameters are
// implicit generics, return[num] is deduced from the body, a binding with
// a meta-type takes its initializer's concrete type, bounds of every
// family (and + bounds) are checked, and typeof folds at compile time.
// expect-out: 7 2.5 | hi! | 9 | 12 1.5
// expect-out: num word logical array mathematical structype optype func ptr union true
// expect-out: true true false true | numeric text other
use[std::io];
type fn1 = func[i64] return[i64];
type either = i64 | str;
store pt {
    x: i64;
    y: i64;
}
store counter {
    mut n: i64;
    op bump[self: counter] {
        set self.n += 1;
    }
}
func twice[x: num] return[num] {
    return x + x;
}
func shout[s: word] {
    io::print[s, "!"];
}
func pick[a: num, b: num] return[num] {
    return a * b;
}
func first_of[T: container + array][xs: T] return[i64] {
    return 9;
}
func gauge[n: i64] return[num] {
    if[n > 0] {
        return n * 4;
    };
    return 0;
}
func kind_of[T][v: T] return[str] {
    expr k = @comptime {
        return 0;
    };
    match typeof[T] {
        num => return "numeric",
        word => return "text",
        _ => return "other",
    };
}
func main[] {
    io::print[twice[3] + 1, " ", twice[1.25], " | "];
    shout["hi"];
    io::print[" | "];
    expr arr: array[i64, 3] = [1, 2, 3];
    io::print[first_of[arr], " | "];
    expr g: num = gauge[3];
    io::print[
        g,
        " ",
        pick[0.5, 3.0],
        "\n",
        @typeInfo[i64].family,
        " ",
        @typeInfo[str].family,
        " ",
        @typeInfo[bool].family,
        " ",
        @typeInfo[array[i64, 2]].family,
        " ",
        @typeInfo[vector[f64, 3]].family,
        " ",
        @typeInfo[pt].family,
        " ",
        @typeInfo[counter].family,
        " ",
        @typeInfo[fn1].family,
        " ",
        @typeInfo[ptr[i64]].family,
        " ",
        @typeInfo[either].family,
        " ",
        typeof typeof i64 == meta,
        "\n",
    ];
    expr f: func[i64] return[i64] = twice_i;
    io::print[
        typeof f == callable,
        " ",
        typeof pt == aggregate,
        " ",
        typeof i64 == word,
        " ",
        typeof counter != structype,
        " | ",
        kind_of[5],
        " ",
        kind_of["s"],
        " ",
        kind_of[true],
        "\n",
    ];
}
func twice_i[x: i64] return[i64] {
    return x * 2;
}
