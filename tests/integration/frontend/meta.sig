// Meta-programming (book ch. 22): @embedFile, @line, @typeInfo,
// @fieldNames, and a generator whose @ast expression is spliced at each
// call with its parameters replaced by the arguments.
// expect-out: hello from a file
// expect-out: 	tab "quoted" \ done
// expect-out: line 27 size 16 align 8 store
// expect-out: x y z
// expect-out: 30 12
use[std::io];
const DATA: str = @embedFile["tests/integration/frontend/data/greeting.txt"];
store point {
    x: i64;
    y: i64;
}
store p3 {
    x: f64;
    y: f64;
    z: f64;
}
@comptime func make_add[a: i64, b: i64] return[expr] {
    return @ast { a + b };
}
func main[] {
    io::print[
        DATA,
        "line ",
        @line[],
        " size ",
        @typeInfo[point].size,
        " align ",
        @typeInfo[point].align,
        " ",
        @typeInfo[point].kind,
        "\n",
    ];
    expr names = @fieldNames[p3];
    io::print[names[0], " ", names[1], " ", names[2], "\n"];
    mut k: i64 = 4;
    io::print[make_add[10, 20], " ", make_add[k, k * 2], "\n"];
}
