// Type values and type construction (book 22.15.6): types are values in
// a generator; a constructed type takes the generator's values (widths in
// a loop); @field + @make_store build a store (struct of arrays from @fields),
// @make_enum an enum of field names; == against a type or a meta-type, and
// .name .family .size .bits .align read a type.
// expect-out: 7 64 64 1
// expect-out: i64/i64 number/f32 other/str 216 8
use[std::io];
store particle {
    x: f64;
    id: i64;
}
// struct of arrays: one array[field type, 4] per field of T
@comptime func soa[T] return[expr] {
    expr fs = @fields[T];
    mut members = @ast { };
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr ft = fs[i].type;
        set members = members ++ @field[fs[i].name, array[ft, 4]];
    };
    return @make_store["particles", members];
}
// widths computed in a loop: u8, u16, u32 fields
@comptime func widths[] return[expr] {
    mut members = @ast { };
    mut w: i64 = 8;
    limit[w <= 32][w = w * 2] {
        expr t = int[signed=0, width=w];
        if[t.bits == 16] {
            set members = members ++ @field["mid", t];
        } else {
            set members = members ++ @field["f" ++ t.name, t];
        };
    };
    return @make_store["wide", members];
}
// an enum of a store's field names
@comptime func field_enum[T] return[expr] {
    return @make_enum["pfield", @fieldNames[T]];
}
// what a type is, folded when the generator runs
@comptime func info[T] return[expr] {
    expr t = T;
    expr sz = t.size * 100 + t.bits;
    return @ast { sz };
}
@comptime func describe[T] return[expr] {
    expr t = T;
    mut s = "other";
    if[t == i64] {
        set s = "i64";
    } elif[t.family == "num"] {
        set s = "number";
    };
    if[t.name != ""] {
        set s = s ++ "/" ++ t.name;
    };
    return @ast { s };
}
@comptime {
    soa[particle];
};
@comptime {
    field_enum[particle];
};
@comptime {
    widths[];
};
func main[] {
    mut p = particles[];
    set p.id[2] = 7;
    io::print[
        p.id[2],
        " ",
        @widthOf[i64],
        " ",
        @typeInfo[particles].size,
        " ",
        pfield.id.tag,
        "\n",
        describe[i64], " ", describe[f32], " ", describe[str], " ", info[u16], " ", @typeInfo[wide].size, "\n"];
}
