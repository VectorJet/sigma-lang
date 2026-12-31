// Generators that use generators (book 22.15.4): called for its code inside
// another, a generator runs when that one does, on its values: type values
// held in locals, recursion, and @insert for the code in place. Also
// @typeName on type values, derive of an imported generator, and reflection
// on a store whose field types are imported.
// expect-out: i64 str .
// expect-out: !!! 42 rec array[i64, 3] 3 vector[i64] 2
use[std::io];
use[std::collections::vector];
use[mods::genlib];
use[mods::genstore];
use[Show from mods::genlib];
store rec {
    id: i64;
    xs: array[i64, 3];
    o: ?str;
}
derive[Show]
store person {
    age: i64;
    at: genstore::plain;
}
derive[genlib::Years]
store pet {
    age: i64;
}
store bag {
    items: vector::vector[i64];
    one: genstore::plain;
}
@comptime func times[s: str, k: i64] return[expr] {
    if[k == 0] {
        return @ast {};
    };
    expr rest = times[s, k - 1];
    return @ast { io::print[s]; } ++ rest;
}
@comptime func double[x: expr] return[expr] {
    return @ast { x + x };
}
@comptime func Describe[T] return[expr] {
    expr fs          = @fields[T];
    expr ft          = fs[1].type;
    expr a           = @typeName[T];
    expr b           = @typeName[ft];
    expr bangs       = times["!", 3];
    const answer: i64 = @insert[double[21]];
    return @ast {
        func describe[] {
            bangs;
            io::print[" ", answer, " ", a, " ", b, " "];
        }
    };
}
@comptime func FieldNames[T] return[expr] {
    expr fs = @fields[T];
    expr t0 = fs[0].type;
    expr n0 = t0.name;
    return @ast { func bag_first[] { io::print[n0, " "]; } };
}
@comptime {
    genlib::Elems[rec];
    Describe[rec];
    FieldNames[bag];
};
func main[] {
    elems[];
    io::print["."];
    io::print["\n"];
    describe[];
    expr p = person[age = 1, at = genstore::plain[v = 0]];
    io::print[show[p] + years[pet[age = 2]], " "];
    bag_first[];
    io::print[2, "\n"];
}
