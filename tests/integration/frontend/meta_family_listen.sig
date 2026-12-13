// Meta-type families in listeners (book 1.1, 22.15.6, 22.16): a field's
// .type is a type value, so `ft == num` and `ft.family` work on it; an
// on[store] listener derives `bytes_<store>` only for stores whose fields
// are all `num`; @compileLog inside a generator prints values when it runs; and
// @typeInfo[T].name names the type.
// expect-diag: [Zork][CompileLog] vec2 x f64 num 8
// expect-diag: [Zork][CompileLog] tag name str word 16
// expect-out: 7.0 6 | vec2 rgb i64 | 16 3
use[std::io];
store vec2 {
    x: f64;
    y: f64;
}
store rgb {
    r: u8;
    g: u8;
    b: u8;
}
store tag {
    name: str;
    id: i64;
}
@comptime func all_num[T] return[expr] {
    expr fs = @fields[T];
    expr t = T;
    mut ok = true;
    mut bytes: i64 = 0;
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr ft = fs[i].type;
        @compileLog[@typeInfo[T].name, fs[i].name, ft.name, ft.family, ft.size];
        if[ft != num] {
            set ok = false;
        };
        set bytes = bytes + ft.size;
    };
    if[!ok] {
        return @ast { };
    };
    expr nm = t.name;
    return @ast {
        func bytes_(nm)[] return[i64] { return bytes; }
    };
}
@comptime on[store] all_num;
func sum2[a: num, b: num] return[num] {
    return a + b;
}
func main[] {
    expr v = vec2[x = 3.0, y = 4.0];
    expr c = rgb[r = 1, g = 2, b = 3];
    io::print[
        sum2[v.x, v.y],
        " ",
        sum2[c.r, c.b] + c.g,
        " | ",
        @typeInfo[vec2].name,
        " ",
        @typeInfo[rgb].name,
        " ",
        @typeInfo[i64].name,
        " | ",
        bytes_vec2[],
        " ",
        bytes_rgb[],
        "\n",
    ];
}
