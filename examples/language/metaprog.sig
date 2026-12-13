/*
 * examples/language/metaprog.sig — a tour of compile-time Sigma (book chapter 22).
 *
 * Everything below that starts with @ runs or is built while the program
 * compiles; what reaches run time is ordinary, checked Sigma. In order:
 *
 *   1. a declaration form the language does not have (a state machine),
 *      read by its own parse function            (syntax ... => f, 22.17.1)
 *   2. a statement form with a pattern           (syntax stmt ..., 22.17)
 *   3. a generator that runs for every store     (@comptime on[store], 22.16)
 *   4. types computed and built at compile time  (@make_store, 22.15.6)
 *   5. a hygienic statement generator            (@insert, 22.15.4)
 *   6. a function made after everything is checked, called before it
 *      exists                                     (@placeholder, on[checked])
 */
use[std::io];

/*
 * ── 1. machine Name { a -> b; ... } ─────────────────────────────────────
 * The form has its own grammar. Its parse function drives the compiler's
 * parser through p, and returns code: a constant per state, plus
 * <name>_next[s] (the next state) and <name>_states[] (how many).
 */
syntax item machine => parse_machine;

@comptime func parse_machine[p: parser] return[expr] {
    expr name = p.ident[];
    p.expect["{"];
    mut consts = @ast {};
    mut steps  = @ast {};
    mut n: i64 = 0;
    limit[!p.at["}"]] {
        expr from = p.ident[];
        p.expect["->"];
        expr to = p.ident[];
        p.expect[";"];
        set consts = consts ++ @ast {
            const (from): i64 = n;
        };
        set steps = steps ++ @ast {
            if[s == from] {
                return to;
            };
        };
        set n += 1;
    };
    p.expect["}"];
    return consts ++ @ast {
        func (name)_next[s: i64] return[i64] { steps; return s; }
        func (name)_states[] return[i64] { return n; }
    };
}

machine traffic {
    red -> green;
    green -> amber;
    amber -> red;
}

/*
 * ── 2. repeat n { ... } ─────────────────────────────────────────────────
 * A pattern form: the compiler reads `repeat`, an expression and a block,
 * and the generator makes the loop. Its counter is hygienic: it cannot
 * capture a name of the code around it.
 */
syntax stmt repeat count: expr body: block => repeat_impl;

@comptime func repeat_impl[count: expr, body: code] return[expr] {
    return @ast {
        mut i: i64 = 0;
        limit[i < count][i += 1] {
            body;
        };
    };
}

/*
 * ── 3. describe_<store>[] for every store ───────────────────────────────
 * A listener: the generator runs as each store is declared, with the store
 * as its type parameter. It loops over the fields and builds a string at
 * compile time.
 */
@comptime func describe[T] return[expr] {
    expr t     = T;
    expr fs    = @fields[T];
    mut text   = t.name ++ " {";
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        set text = text ++ " " ++ fs[i].name ++ ": " ++ fs[i].type.name;
    };
    set text = text ++ " }";
    expr nm  = t.name;
    return @ast {
        func describe_(nm)[] return[str] { return text; }
    };
}

@comptime on[store] describe;

store point {
    x:     i64;
    y:     i64;
    label: str;
}

/*
 * ── 4. a struct of arrays, built from point's layout ────────────────────
 * Each i64 field becomes an array[i64, 4]; other fields are left out. The
 * field list is a compile-time list grown in a loop; the store is built
 * with @make_store, and checked like a handwritten one.
 */
@comptime func soa[T] return[expr] {
    expr t      = T;
    expr fs     = @fields[T];
    mut members = @ast {};
    mut kept    = @list[str];
    mut i: i64  = 0;
    limit[i < fs.len][i += 1] {
        expr ft = fs[i].type;
        if[fs[i].type.name == "i64"] {
            set members = members ++ @field[fs[i].name, array[ft, 4]];
            set kept    = kept ++ [fs[i].name];
        };
    };
    expr width = kept.len;
    return @make_store[t.name ++ "_soa", members] ++ @ast {
        func soa_width[] return[i64] { return width; }
    };
}

@comptime {
    soa[point];
};

// ── 5. swap[a, b]: statements, spliced where the call stands ────────────
@comptime func swap[a: expr, b: expr] return[expr] {
    return @ast {
        expr tmp = a;
        set a    = b;
        set b    = tmp;
    };
}

/*
 * ── 6. run_checks: made after every body is checked ─────────────────────
 * main calls run_checks before it exists: the placeholder gives its
 * signature, and the listener below fills it with a call of every check_
 * function in the module, found by reflection.
 */
@placeholder func run_checks[] return[i64];

@comptime func starts_with[s: str, p: str] return[bool] {
    if[s.len < p.len] {
        return false;
    };
    mut i: i64 = 0;
    limit[i < p.len as i64][i += 1] {
        if[s[i] != p[i]] {
            return false;
        };
    };
    return true;
}

@comptime func checks[] return[expr] {
    expr ds    = @decls[];
    mut calls  = @ast {};
    mut i: i64 = 0;
    limit[i < ds.len][i += 1] {
        if[ds[i].kind == "function" && starts_with[ds[i].name, "check_"]] {
            expr f    = ds[i];
            set calls = calls ++ @ast { set passed += f[]; };
        };
    };
    return @ast {
        func run_checks[] return[i64] {
            mut passed: i64 = 0;
            calls;
            return passed;
        }
    };
}

@comptime on[checked] checks;

func check_machine[] return[i64] {
    if[traffic_next[red] == green && traffic_next[amber] == red && traffic_states[] == 3] {
        return 1;
    };
    return 0;
}

func check_repeat[] return[i64] {
    mut i: i64 = 100;
    mut n: i64 = 0;
    repeat 5 {
        set n += 2;
    };
    // the loop's own counter did not touch this i
    if[n == 10 && i == 100] {
        return 1;
    };
    return 0;
}

func check_soa[] return[i64] {
    mut s      = point_soa[];
    set s.y[3] = 7;
    if[s.y[3] == 7 && soa_width[] == 2 && @typeInfo[point_soa].size == 64] {
        return 1;
    };
    return 0;
}

func check_swap[] return[i64] {
    mut a: i64   = 1;
    mut tmp: i64 = 2;
    swap[a, tmp];
    @insert[swap[a, tmp]];
    swap[a, tmp];
    if[a == 2 && tmp == 1] {
        return 1;
    };
    return 0;
}

func main[] {
    io::print[describe_point[], "\n", "checks passed: ", run_checks[], " of 4\n"];
}
