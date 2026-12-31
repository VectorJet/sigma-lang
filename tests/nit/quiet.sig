// Near misses: nothing here is reported, with every lint at warn.
// nit-args: --nit-level all=warn
use[std::io];
use[std::core::errors];

// a NaN test, a signed comparison, an else-if chain, a loop that breaks
func near[x: f64, a: i64, b: i64] return[i64] {
    if[x != x] {
        return 0;
    };
    if[a < 0 || a == b] {
        return 1;
    };
    if[a > 2] {
        io::out[a];
    } elif[a > 2] {
        if[b > 1] {
            io::out[b];
        };
    } elif[a > 1] {
        // nothing to do
    };
    mut n: i64 = 0;
    limit {
        set n += 1;
        if[n > 2] {
            break;
        };
    };
    io::out[n];

    io::print["\n"];
    return n;
}

// a fallible step
func step[n: i64] return[i64!errors::CoreError] {
    return Ok[n];
}

// a loop that runs until it returns from inside a catch
func waits[] return[i64] {
    limit {
        expr v = step[1] catch[e] { return 0; };
        io::out[v];
    };
}

// A branch that can still reach the end is not a guard clause.
private func partial_exit[ready: bool, retry: bool] {
    if[ready] {
        io::out[1];
    } else {
        if[retry] {
            return;
        };
        io::out[2];
    };
}

// allowed by name and by group
@nit allow[infinite-loop, idiom, "the console never exits"]
func run[] {
    limit {
        io::out[1];
        io::print["\n"];
    };
}

// unsafe: p must point at a readable word
private @unsafe effect[none] func peek_quietly[p: rawptr] return[i64] {
    return deref[bitcast[p, ptr[i64]]];
}

// unsafe: reads the address it is given
private @unsafe func raw[p: i64] return[i64] {
    return p;
}

// the entry
func main[] return[i64] {
    near[1.0, 1, 2];
    waits[];
    return 0;
}

// the block vouches for more than the clause says, directly and by a call
private effect[none] func vouches[x: i64] {
    @unsafe {
        io::print[x, "\n"];
    };
}

private effect[none] func vouches_call[x: i64] {
    @unsafe {
        vouches[x];
        said[x];
    };
}

private func said[x: i64] {
    io::print[x, "\n"];
}

// a binding read only through a hole of a generator's @ast names, and a
// loop in quoted code (linted before it is ever checked)
store holed {
    id: i64;
}

// writes the id
func show_holed[x: holed] {
    io::out[x.id];
}

// a function that shows a value of T
@comptime func Show[T] return[expr] {
    expr sn = T.name;
    mut loop_ = @ast {
        over[j = 0 until x.id] {
            io::out[j];
        };
    };
    return @ast {
        // shows x, three times over
        func both[x: T] {
            show_(sn)[x];
            loop_;
        }
    };
}

@comptime {
    Show[holed];
};
