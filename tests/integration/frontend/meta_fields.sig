// Reflection as code (book 22.15.5): @fields[T] gives one code value per
// field; its name fills name holes, its type is spliced as a return type,
// and its offset and size are compile-time integers.
// expect-out: 7 seven 0.5 3232
use[std::io];
store rec {
    id: i64;
    label: str;
    ratio: f64;
}
// a getter per field, each returning the field's own type
@comptime func getters[T] return[expr] {
    expr fs = @fields[T];
    mut out = @ast { };
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr f  = fs[i].name;
        expr ft = fs[i].type;
        set out = out ++ @ast {
            func get_(f)[self: T] return[ft] { return self.(f); }
        };
    };
    return out;
}
// the layout as a constant expression: offset * 100 + size, summed
@comptime func layout_code[T] return[expr] {
    expr fs = @fields[T];
    mut acc: i64 = 0;
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        set acc = acc + fs[i].offset * 100 + fs[i].size;
    };
    return @ast { acc };
}
@comptime {
    getters[rec];
};
func main[] {
    expr r = rec[id = 7, label = "seven", ratio = 0.5];
    io::print[get_id[r], " ", get_label[r], " ", get_ratio[r], " ", layout_code[rec], "\n"];
}
