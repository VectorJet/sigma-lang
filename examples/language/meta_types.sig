/*
 * examples/language/meta_types.sig — a tour of Sigma's meta-types (book ch. 1.1–1.8).
 *
 * A meta-type is a category, not a representation: `num` has no storage
 * of its own. Used as a parameter type it is an implicit generic, so each
 * call site gets its own concrete instance.
 */
use[std::io];

store point {
    x: i64;
    y: i64;
}

store counter {
    mut n: i64;
    op bump[self: counter] {
        set self.n += 1;
    }
}

type either = i64 | str;
type unary  = func[i64] return[i64];

// ── num ───────────────────────────────────────────────────────────────
// `x: num` means `[T: num][x: T]`; `return[num]` is fixed by the first
// return in each instance. twice[3] -> i64, twice[1.25] -> f64.
func twice[x: num] return[num] {
    return x + x;
}

// The explicit form of the same idea: both args share one numeric T.
func sum[T: num][a: T, b: T] return[T] {
    return a + b;
}

// Two independent num params: each one is its own implicit generic.
func scale[a: num, b: num] return[num] {
    return a * b;
}

// ── word ──────────────────────────────────────────────────────────────
func shout[s: word] {
    io::print[s, "!"];
}

// ── container + array (combined bounds) ───────────────────────────────
func len3[T: container + array][xs: T] return[i64] {
    return 3;
}

// ── compile-time dispatch over meta-types ─────────────────────────────
// `match typeof[T]` keeps exactly one arm per instance; the rest are
// discarded before codegen.
func family[T][v: T] return[str] {
    match typeof[T] {
        num => return "num",
        word => return "word",
        logical => return "logical",
        container => return "container",
        structype => return "structype (aggregate)",
        optype => return "optype (aggregate)",
        func => return "func (callable)",
        closure => return "closure (callable)",
        _ => return "other",
    };
}

func dbl[x: i64] return[i64] {
    return x * 2;
}

func main[] {
    io::print["-- num --\n"];
    io::print["twice[3]      = ", twice[3], "\n"];
    io::print["twice[1.25]   = ", twice[1.25], "\n"];
    io::print["sum[2, 5]     = ", sum[2, 5], "\n"];
    io::print["scale[0.5, 3.0] = ", scale[0.5, 3.0], "\n"];
    // A meta-typed binding constrains: g takes twice[4]'s concrete type.
    expr g: num = twice[4];
    io::print["g: num        = ", g, "\n"];

    io::print["\n-- word --\n"];
    shout["hello"];
    io::print["\n"];

    io::print["\n-- container/array --\n"];
    expr arr: array[i64, 3] = [1, 2, 3];
    io::print["len3[arr]     = ", len3[arr], "\n"];

    io::print["\n-- family of each value (match typeof) --\n"];
    expr k        = 10;
    expr f: unary = dbl;
    expr c        = closure[value[k]][x: i64] return[i64] { return x + k; };
    io::print["1        -> ", family[1], "\n"];
    io::print["2.5      -> ", family[2.5], "\n"];
    io::print["\"s\"      -> ", family["s"], "\n"];
    io::print["true     -> ", family[true], "\n"];
    io::print["arr      -> ", family[arr], "\n"];
    io::print["point    -> ", family[point[x = 1, y = 2]], "\n"];
    io::print["counter  -> ", family[counter[n = 0]], "\n"];
    io::print["dbl      -> ", family[dbl], "\n"];
    io::print["closure  -> ", family[c], "\n"];

    io::print["\n-- @typeInfo[T].family --\n"];
    io::print[
        "i64=",
        @typeInfo[i64].family,
        " f64=",
        @typeInfo[f64].family,
        " complex=",
        @typeInfo[complex].family,
        " str=",
        @typeInfo[str].family,
        " char=",
        @typeInfo[char].family,
        " bool=",
        @typeInfo[bool].family,
        "\n",
        "array=",
        @typeInfo[array[i64, 2]].family,
        " vector=",
        @typeInfo[vector[f64, 3]].family,
        " point=",
        @typeInfo[point].family,
        " counter=",
        @typeInfo[counter].family,
        " unary=",
        @typeInfo[unary].family,
        " ptr=",
        @typeInfo[ptr[i64]].family,
        " either=",
        @typeInfo[either].family,
        "\n",
    ];

    io::print["\n-- the typeof ladder --\n"];
    io::print[
        "typeof i64 == num          : ",
        typeof i64 == num,
        "\n",
        "typeof str == word         : ",
        typeof str == word,
        "\n",
        "typeof num == meta         : ",
        typeof num == meta,
        "\n",
        "typeof (typeof i64) == meta: ",
        typeof typeof i64 == meta,
        "\n",
        "typeof meta == meta        : ",
        typeof meta == meta,
        "\n",
        "typeof f == callable       : ",
        typeof f == callable,
        "\n",
        "typeof c == closure        : ",
        typeof c == closure,
        "\n",
        "typeof point == aggregate  : ",
        typeof point == aggregate,
        "\n",
        "typeof i64 == word         : ",
        typeof i64 == word,
        "\n",
    ];
}
