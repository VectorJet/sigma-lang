// @syntax (book 22.7): a named declaration's structure at compile time.
// expect-out: function process 1 i64 | store 2
use[std::io];
func process[x: i64] return[i64] {
    return x * 2;
}
store pair {
    a: i64;
    b: i64;
}
func main[] {
    io::print[
        @syntax[process].kind,
        " ",
        @syntax[process].name,
        " ",
        @syntax[process].parameters,
        " ",
        @syntax[process].return_type,
        " | ",
        @syntax[pair].kind,
        " ",
        @syntax[pair].members,
        "\n",
    ];
}
