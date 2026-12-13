// The typeof ladder (book 1.2.1) and type-driven dispatch (book 10.9.3): typeof
// maps a type to its family, a family to meta, and meta to itself; the callable
// sub-families func and closure lie within callable as structype / optype lie
// within aggregate; match typeof[T] keeps one arm and discards the rest;
// make_store and int[...] types classify like the ones written by hand.
// expect-out: num num word word word num num true true true
// expect-out: true true true true false true true true
// expect-out: num word logical container structype optype structype func closure num
// expect-out: structype num 4 optype aggregate
use[std::io];
store pt {
    x: i64;
    y: i64;
}
store ctr {
    mut n: i64;
    op bump[self: ctr] {
        set self.n += 1;
    }
}
@comptime {
    const Fields = (("x", f32), ("y", f32), ("id", u64));
    type Vertex = @make_store[Fields];
}
type PacketInt = int[signed=0, width=26];
func dbl[x: i64] return[i64] {
    return x * 2;
}
func rung[T][v: T] return[str] {
    match typeof[T] {
        num => return "num",
        word => return "word",
        logical => return "logical",
        container => return "container",
        structype => return "structype",
        optype => return "optype",
        func => return "func",
        closure => return "closure",
        _ => return "other",
    };
}
func main[] {
    io::print[
        @typeInfo[i64].family,
        " ",
        @typeInfo[int].family,
        " ",
        @typeInfo[str].family,
        " ",
        @typeInfo[cstr].family,
        " ",
        @typeInfo[char].family,
        " ",
        @typeInfo[f64].family,
        " ",
        @typeInfo[complex].family,
        " ",
        typeof num == meta,
        " ",
        typeof meta == meta,
        " ",
        typeof typeof i64 == meta,
        "\n",
    ];
    expr k = 4;
    expr f: func[i64] return[i64] = dbl;
    expr c = closure[value[k]][x: i64] return[i64] { return x + k; };
    io::print[
        typeof f == func,
        " ",
        typeof f == callable,
        " ",
        typeof c == closure,
        " ",
        typeof c == callable,
        " ",
        typeof c == func,
        " ",
        typeof ctr == aggregate,
        " ",
        typeof pt == aggregate,
        " ",
        typeof pt != optype,
        "\n",
    ];
    expr arr: array[i64, 2] = [1, 2];
    expr packed: PacketInt = 0;
    io::print[
        rung[1],
        " ",
        rung["s"],
        " ",
        rung[true],
        " ",
        rung[arr],
        " ",
        rung[pt[x = 1, y = 2]],
        " ",
        rung[ctr[n = 0]],
        " ",
        rung[Vertex[x = 1.0, y = 2.0, id = 3]],
        " ",
        rung[dbl],
        " ",
        rung[c],
        " ",
        rung[packed],
        "\n",
        @typeInfo[Vertex].family,
        " ",
        @typeInfo[PacketInt].family,
        " ",
        @typeInfo[PacketInt].size,
        " ",
        @typeInfo[ctr].family,
        " ",
        meta_of_store[],
        "\n",
    ];
}
func meta_of_store[] return[str] {
    if[typeof pt == aggregate] {
        return "aggregate";
    };
    return "other";
}
