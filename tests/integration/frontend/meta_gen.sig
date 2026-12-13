// Generating declarations (book 22.4-22.8): a comptime block returning an
// @ast function, a generator with name splicing (get_(field),
// self.(field)), @make_store and @make_enum over compile-time tuples, and
// derive[G] on a store. Everything generated is checked like handwritten
// code.
// expect-out: 5 ada 3.0 2 42
use[std::io];
store user {
    name: str;
    age: i64;
}
@comptime func generate_getter[T][field: str] return[expr] {
    return @ast {
        func get_(field)[self: T] return[str] { return self.(field); }
    };
}
@comptime func Describe[T] return[expr] {
    return @ast {
        func describe[obj: T] return[i64] { return obj.age * 2; }
    };
}
@comptime {
    expr func_ast = @ast {
        func add[a: i64, b: i64] return[i64] { return a + b; }
    };
    return func_ast;
};
@comptime {
    generate_getter[user]["name"];
};
@comptime {
    const Fields = (("x", f64), ("y", f64), ("z", f64));
    type vector3 = @make_store[Fields];
    type opcode = @make_enum[("Load", "Store", "Jump")];
};
derive[Describe]
store person {
    age: i64;
}
func main[] {
    io::print[add[2, 3], " "];
    expr u = user[name = "ada", age = 36];
    io::print[get_name[u], " "];
    expr v = vector3[x = 1.0, y = 2.0, z = 3.0];
    io::print[v.z, " "];
    expr o: opcode = opcode.Jump;
    io::print[o.tag, " ", describe[person[age = 21]], "\n"];
}
