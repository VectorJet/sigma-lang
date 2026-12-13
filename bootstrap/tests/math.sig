// math.sig — Phase 2 module fixture: a FILE is a module.
//
// Imported from a main file with `use[math]` (main.s splices this file's
// tokens, and the parser stamps every decl with the module name). Members
// are reached qualified:
//   math.abs[...]        — module func call (label math_abs:)
//   math.PI              — module const read (var_math_PI)
//   math.mathbox.op[...] — module store op chain (call mathbox_op)
//
// Module decls are namespaced: their labels/BSS names are mangled with a
// <module>_ prefix so they never collide with main-file decls, and module
// funcs are excluded from the main-file func set (no-funcs/main/dup checks,
// func_sig_table, func_name_table).

const[int][PI] = 314;

declare func[abs(x)] return[int] {
    if[x < 0] {
        return 0 - x;
    }
    return x;
}

declare func[clamp(v, lo, hi)] return[int] {
    if[v < lo] {
        return lo;
    }
    if[v > hi] {
        return hi;
    }
    return v;
}

// Module-internal reference: calls abs (a sibling module func) by plain name.
declare func[clamp_abs(v, lo, hi)] return[int] {
    expr[av] = abs[v];
    if[av < lo] {
        return lo;
    }
    if[av > hi] {
        return hi;
    }
    return av;
}

// A store inside a module: its name stays a GLOBAL store name (module stores
// are keyed by store name across the program), so its ops are callable via
// the math.mathbox.* qualified chain from the importing file.
store[mathbox] {
    var[acc];

    declare op[init(v)] {
        op set[acc] = v;
    };

    declare op[add(v)] {
        op set[acc] = acc + v;
    };

    declare op[total()] {
        return acc;
    };
}
