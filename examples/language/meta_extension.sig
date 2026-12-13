/*
 * examples/language/meta_extension.sig — language extensions driven by meta-types
 * (book 1.1 meta-types, 22.16 listeners, 22.17 syntax extensions).
 *
 * A meta-type such as `num` is a category, not a representation. An
 * extension can use it in three ways:
 *
 *   1. test a captured type against a family    (`t == num`, a new item form)
 *   2. pick stores by the family of their fields (a listener, `ft == num`)
 *   3. hand the meaning to a num-generic function (a new expression form)
 *
 * In each case what reaches run time is ordinary, checked Sigma.
 */
use[std::io];
use[clamp from std::core::order];

@zork domain["QTY", "Quantity"];
@zork code["QTY001", error, "A quantity wraps a number", "1.1"];

/*
 * ── 1. quantity Name: T ─────────────────────────────────────────────────
 * A declaration form. The type capture arrives as a type value, so the
 * generator can ask which family it belongs to. A numeric T gets a wrapper
 * store and its arithmetic; anything else is a QTY001 at the form:
 *
 *   quantity label: str;     // error[QTY001]: This quantity's type is not a num
 */
syntax item quantity name: ident ":" t: type => quantity_impl;

@comptime func quantity_impl[name: code, t: type] return[expr] {
    if[t != num] {
        @zork[
            error,
            "QTY001",
            "This quantity's type is not a num",
            fix = "Use an int or float type, such as f64 or u32",
        ];
        return @ast {};
    };
    return @ast {
        store (name) { v: t; }
        func (name)_add[a: (name), b: (name)] return[(name)] { return (name)[v = a.v + b.v]; }
        func (name)_scale[a: (name), k: t] return[(name)] { return (name)[v = a.v * k]; }
    };
}

quantity meters: f64;
quantity ticks: u32;

/*
 * ── 2. <store>_total for every all-numeric store ────────────────────────
 * A listener runs for each store. A field's .type is a type value, so
 * `ft == num` picks the stores whose fields are all numbers; those get a
 * function that adds their fields up. `rgb` and `span` get one, `tag` (it
 * has a str field) does not. @compileLog shows what the listener saw.
 */
@comptime func total_of[T] return[expr] {
    expr fs    = @fields[T];
    expr t     = T;
    mut sum    = @ast { 0.0 };
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr ft = fs[i].type;
        if[ft != num] {
            @compileLog[t.name, "skipped:", fs[i].name, "is", ft.family];
            return @ast {};
        };
        expr f  = fs[i].name;
        set sum = @ast { sum + v.(f) as f64 };
    };
    expr nm = t.name;
    return @ast {
        func (nm)_total[v: T] return[f64] { return sum; }
    };
}

@comptime on[store] total_of;

store rgb {
    r: u8;
    g: u8;
    b: u8;
}

store span {
    lo: i32;
    hi: f64;
}

store tag {
    name: str;
    id:   i64;
}

/*
 * ── 3. within[x, lo, hi] ────────────────────────────────────────────────
 * An expression form. Its captures are code, so the generator does not know
 * their types, and it does not need to: it expands to a call of
 * std::core::order's clamp, which is generic over `num`. One instance is
 * made per type, and `within["m", "a", "z"]` is the clamp's own S050
 * (str is not a member of num) at the form.
 */
syntax expr within "[" x: expr "," lo: expr "," hi: expr "]" => within_impl;

@comptime func within_impl[x: expr, lo: expr, hi: expr] return[expr] {
    return @ast { clamp[x, lo, hi] == x };
}

func main[] {
    expr d = meters_add[meters[v = 1.5], meters[v = 2.0]];
    expr t = ticks_scale[ticks[v = 3], 4];
    io::print["meters ", d.v, ", ticks ", t.v, "\n"];

    expr c = rgb[r = 10, g = 20, b = 30];
    expr s = span[lo = 2, hi = 0.5];
    io::print["rgb_total ", rgb_total[c], ", span_total ", span_total[s], "\n"];

    expr hp: u8 = 40;
    io::print[
        "within: ",
        within[5, 0, 9],
        " ",
        within[2.5, 3.0, 4.0],
        " ",
        within[hp, 1, 100],
        " ",
        within[d.v, 0.0, 3.0],
        "\n",
    ];
}
