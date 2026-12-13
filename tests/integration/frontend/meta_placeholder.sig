// After-bodies events and placeholders (book 22.16): on[checked] runs once
// every body is checked; a @placeholder declares a function main may call
// before it exists, and the listener's function of that name fills it.
// A declaration from @decls[] in a hole is its name: run_all calls t_*.
// expect-out: one two 3
use[std::io];
// declared now, made after every body is checked
@placeholder func run_all[] return[i64];
func t_one[] return[i64] {
    io::print["one "];
    return 1;
}
func t_two[] return[i64] {
    io::print["two "];
    return 2;
}
func helper[] return[i64] {
    return 100;
}
// run_all calls every function whose name starts with t_
@comptime func runner[] return[expr] {
    expr ds = @decls[];
    mut calls = @ast { };
    mut i: i64 = 0;
    limit[i < ds.len][i += 1] {
        expr nm = ds[i].name;
        if[ds[i].kind == "function" && nm.len > 2 && nm[0] == "t_"[0] && nm[1] == "t_"[1]] {
            expr f = ds[i];
            set calls = calls ++ @ast { set total += f[]; };
        };
    };
    return @ast {
        func run_all[] return[i64] {
            mut total: i64 = 0;
            calls;
            return total;
        }
    };
}
@comptime on[checked] runner;
func main[] {
    io::print[run_all[], "\n"];
}
