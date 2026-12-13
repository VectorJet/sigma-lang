// Generators run (book 22.15): a generator's body is checked and executed
// at compile time. It loops to build an expression (power), branches on a
// compile-time argument (pick), loops over a store's fields joining code
// with ++ (getters), and changes a declaration through @syntax when its
// kind says so (make_pure).
// expect-out: 81 42 ada ada@example.org 12
use[std::io];
store user {
    name: str;
    email: str;
    age: i64;
}
@comptime func power[x: i64, n: i64] return[expr] {
    mut acc = @ast { 1 };
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set acc = @ast { acc * x };
    };
    return acc;
}
@comptime func pick[T][field: str, twice: bool] return[expr] {
    if[twice] {
        return @ast {
            func get_(field)[self: T] return[i64] { return self.(field) * 2; }
        };
    };
    return @ast {
        func get_(field)[self: T] return[i64] { return self.(field); }
    };
}
@comptime func getters[T] return[expr] {
    expr names = @fieldNames[T];
    mut out = @ast { };
    mut i: i64 = 0;
    limit[i < 2][i += 1] {
        expr f = names[i];
        set out = out ++ @ast {
            func get_(f)[self: T] return[str] { return self.(f); }
        };
    };
    return out;
}
@comptime func make_pure[target: expr] return[expr] {
    expr fn = @syntax[target];
    if[fn.kind == "function" && fn.name == "quad"] {
        fn.add_attribute[#[pure]];
    };
    return fn;
}
func quad[x: i64] return[i64] {
    return x * 4;
}
@comptime {
    pick[user]["age", true];
};
@comptime {
    getters[user];
};
@comptime {
    make_pure[quad];
};
// legal only because quad is now pure (S054 otherwise)
pure func use_quad[x: i64] return[i64] {
    return quad[x];
}
func main[] {
    mut k: i64 = 3;
    expr u = user[name = "ada", email = "ada@example.org", age = 21];
    io::print[power[k, 4], " ", get_age[u], " ", get_name[u], " ", get_email[u], " ", use_quad[3], "\n"];
}
