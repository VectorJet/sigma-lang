/*
 * examples/apps/siglisp/interp.sig — the Σ-Lisp evaluator: environments (a
 * chain of frames, each a list of bindings), the special forms, the
 * builtins, and the numeric tower. Every step burns one unit of a fuel
 * gauge, so a runaway script ends in a LispError instead of a hang.
 */

use[std::io];
use[cells];

// ── the fuel gauge (book 17.6: an invariant across every op) ────────────

store fuel {
    mut left: i64;
    inv[left >= 0];

    op burn[self: fuel] return[bool] {
        if[self.left <= 0] {
            return false;
        };
        set self.left -= 1;
        return true;
    }
}

mut budget            = fuel[left = 1];
mut evals: i64        = 0;
mut steps: i64        = 0;
mut global_frame: i64 = 0;

// ── builtin ids ─────────────────────────────────────────────────────────

const P_ADD: i64   = 1;
const P_SUB: i64   = 2;
const P_MUL: i64   = 3;
const P_DIV: i64   = 4;
const P_MOD: i64   = 5;
const P_EQ: i64    = 6;
const P_LT: i64    = 7;
const P_LE: i64    = 8;
const P_GT: i64    = 9;
const P_GE: i64    = 10;
const P_CONS: i64  = 11;
const P_CAR: i64   = 12;
const P_CDR: i64   = 13;
const P_LIST: i64  = 14;
const P_NULL: i64  = 15;
const P_LEN: i64   = 16;
const P_NOT: i64   = 17;
const P_PRINT: i64 = 18;

const PRIM_COUNT: i64 = 18;

func prim_name[id: i64] return[str] {
    return match id {
        P_ADD => "+",
        P_SUB => "-",
        P_MUL => "*",
        P_DIV => "/",
        P_MOD => "%",
        P_EQ => "=",
        P_LT => "<",
        P_LE => "<=",
        P_GT => ">",
        P_GE => ">=",
        P_CONS => "cons",
        P_CAR => "car",
        P_CDR => "cdr",
        P_LIST => "list",
        P_NULL => "null?",
        P_LEN => "length",
        P_NOT => "not",
        _ => "print",
    };
}

// 0-1 marks a variadic builtin
func prim_arity[id: i64] return[i64] {
    return match id {
        P_CAR => 1,
        P_CDR => 1,
        P_NULL => 1,
        P_LEN => 1,
        P_NOT => 1,
        P_PRINT => 1,
        P_LIST => 0 - 1,
        _ => 2,
    };
}

// ── the numeric tower ───────────────────────────────────────────────────

func is_num[i: i64] return[bool] {
    return cells::kind[i] == cells::T_INT || cells::kind[i] == cells::T_FLT;
}

func as_flt[i: i64] return[f64] {
    if[cells::kind[i] == cells::T_FLT] {
        return cells::flt_of[i];
    };
    return cells::int_of[i] as f64;
}

func arith[id: i64, a: i64, b: i64] return[i64!cells::LispError] {
    if[!is_num[a] || !is_num[b]] {
        return cells::raise[cells::LispError.Type, "arithmetic on a non-number"];
    };
    if[cells::kind[a] == cells::T_INT && cells::kind[b] == cells::T_INT] {
        if[id == P_ADD] { return cells::mk_int[cells::int_of[a] + cells::int_of[b]]; };
        if[id == P_SUB] { return cells::mk_int[cells::int_of[a] - cells::int_of[b]]; };
        if[id == P_MUL] { return cells::mk_int[cells::int_of[a] * cells::int_of[b]]; };
        if[cells::int_of[b] == 0] {
            return cells::raise[cells::LispError.DivByZero, "division by zero"];
        };
        if[id == P_DIV] {
            return cells::mk_int[cells::int_of[a] / cells::int_of[b]];
        };
        return cells::mk_int[cells::int_of[a] % cells::int_of[b]];
    };
    if[id == P_ADD] { return cells::mk_flt[as_flt[a] + as_flt[b]]; };
    if[id == P_SUB] { return cells::mk_flt[as_flt[a] - as_flt[b]]; };
    if[id == P_MUL] { return cells::mk_flt[as_flt[a] * as_flt[b]]; };
    if[as_flt[b] == 0.0] {
        return cells::raise[cells::LispError.DivByZero, "division by zero"];
    };
    return cells::mk_flt[as_flt[a] / as_flt[b]];
}

func same_text[a: i64, b: i64] return[bool] {
    return cells::text_of[a] == cells::text_of[b];
}

func cell_eq[a: i64, b: i64] return[bool] {
    if[cells::kind[a] == cells::T_INT && cells::kind[b] == cells::T_INT] {
        return cells::int_of[a] == cells::int_of[b];
    };
    if[is_num[a] && is_num[b]] {
        return as_flt[a] == as_flt[b];
    };
    if[cells::kind[a] == cells::T_BOOL && cells::kind[b] == cells::T_BOOL] {
        return cells::bool_of[a] == cells::bool_of[b];
    };
    if[cells::kind[a] == cells::T_NIL && cells::kind[b] == cells::T_NIL] {
        return true;
    };
    return same_text[a, b];
}

func order_builtin[id: i64, a: i64, b: i64] return[i64!cells::LispError] {
    if[is_num[a] && is_num[b]] {
        expr x = as_flt[a];
        expr y = as_flt[b];
        if[id == P_LT] { return cells::mk_bool[x < y]; };
        if[id == P_LE] { return cells::mk_bool[x <= y]; };
        if[id == P_GT] { return cells::mk_bool[x > y]; };
        return cells::mk_bool[x >= y];
    };
    expr ka = cells::kind[a];
    if[(ka == cells::T_STR || ka == cells::T_SYM) && ka == cells::kind[b]] {
        expr lt = cells::text_of[a] < cells::text_of[b];
        expr eq = same_text[a, b];
        if[id == P_LT] { return cells::mk_bool[lt]; };
        if[id == P_LE] { return cells::mk_bool[lt || eq]; };
        if[id == P_GT] { return cells::mk_bool[!lt && !eq]; };
        return cells::mk_bool[!lt];
    };
    return cells::raise[cells::LispError.Type, "ordering wants numbers or text"];
}

// ── environments ────────────────────────────────────────────────────────

func lookup[name: i64, env: i64] return[i64!cells::LispError] {
    mut f = env;
    limit[f != 0][f = cells::parent_of[f]] {
        mut b = cells::binds_of[f];
        limit[b != 0][b = cells::bind_next[b]] {
            if[cells::same_name[cells::bind_sym[b], name]] {
                return Ok[cells::bind_val[b]];
            };
        };
    };
    return cells::raise[cells::LispError.Unbound, cells::sym_text[name]];
}

func bind_in[env: i64, name: i64, value: i64] return[i64!cells::LispError] {
    expr b                 = cells::mk_bind[name, value, cells::binds_of[env]]?;
    set cells::heap[env].a = b;
    return Ok[value];
}

// ── evaluation ──────────────────────────────────────────────────────────

// one step of evaluation: burn fuel, then act on the cell's tag
func evaluate[e: i64, env: i64] return[i64!cells::LispError] {
    if[!budget.burn[]] {
        return cells::raise[cells::LispError.OutOfFuel, "the fuel gauge ran dry"];
    };
    set evals += 1;
    match cells::kind[e] {
        cells::T_SYM => { return lookup[e, env]; },
        cells::T_CONS => { return eval_call[e, env]; },
        cells::T_INT => { return Ok[e]; },
        cells::T_FLT => { return Ok[e]; },
        cells::T_STR => { return Ok[e]; },
        cells::T_BOOL => { return Ok[e]; },
        cells::T_NIL => { return Ok[e]; },
        cells::T_PRIM => { return Ok[e]; },
        cells::T_CLOS => { return Ok[e]; },
        cells::T_UNIT => { return Ok[e]; },
        _ => { return cells::raise[cells::LispError.Type, "that cell cannot be evaluated"]; },
    };
    return cells::raise[cells::LispError.Type, "that cell cannot be evaluated"];
}

func eval_body[body: i64, env: i64] return[i64!cells::LispError] {
    mut cur         = body;
    mut result: i64 = 0;
    limit[cells::is_pair[cur]][cur = cells::tail_of[cur]] {
        set result = evaluate[cells::head_of[cur], env]?;
        set steps += 1;
    };
    return Ok[result];
}

func eval_args[args: i64, env: i64] return[i64!cells::LispError] {
    mut cur        = args;
    mut first: i64 = 0;
    mut last: i64  = 0;
    limit[cells::is_pair[cur]][cur = cells::tail_of[cur]] {
        expr v    = evaluate[cells::head_of[cur], env]?;
        expr cell = cells::cons[v, cells::nil[]]?;
        if[last == 0] {
            set first = cell;
        } else {
            set cells::heap[last].b = cell;
        };
        set last = cell;
    };
    return Ok[first];
}

func bind_params[params: i64, args: i64, env: i64] return[i64!cells::LispError] {
    mut binds: i64 = 0;
    mut p          = params;
    mut a          = args;
    limit[cells::is_pair[p] && cells::is_pair[a]] {
        if[cells::kind[cells::head_of[p]] != cells::T_SYM] {
            return cells::raise[cells::LispError.BadForm, "a lambda parameter must be a symbol"];
        };
        expr b    = cells::mk_bind[cells::head_of[p], cells::head_of[a], binds]?;
        set binds = b;
        set p     = cells::tail_of[p];
        set a     = cells::tail_of[a];
    };
    if[cells::is_pair[p] || cells::is_pair[a]] {
        return cells::raise[cells::LispError.Arity, "wrong number of arguments"];
    };
    expr frame               = cells::mk_frame[env]?;
    set cells::heap[frame].a = binds;
    return Ok[frame];
}

func truthy[i: i64] return[bool] {
    if[cells::kind[i] == cells::T_BOOL && !cells::bool_of[i]] {
        return false;
    };
    return true;
}

func do_if[args: i64, env: i64] return[i64!cells::LispError] {
    if[cells::list_len[args] < 2] {
        return cells::raise[cells::LispError.BadForm, "if wants (if cond then else)"];
    };
    expr c = evaluate[cells::nth[args, 0], env]?;
    if[truthy[c]] {
        return evaluate[cells::nth[args, 1], env];
    };
    if[cells::list_len[args] >= 3] {
        return evaluate[cells::nth[args, 2], env];
    };
    return cells::mk_unit[];
}

func do_define[args: i64, env: i64] return[i64!cells::LispError] {
    if[cells::list_len[args] != 2] {
        return cells::raise[cells::LispError.BadForm, "define wants (define name value)"];
    };
    expr name = cells::nth[args, 0];
    if[cells::kind[name] != cells::T_SYM] {
        return cells::raise[cells::LispError.BadForm, "define wants a symbol name"];
    };
    expr val = evaluate[cells::nth[args, 1], env]?;
    return bind_in[env, name, val];
}

func do_lambda[args: i64, env: i64] return[i64!cells::LispError] {
    if[!cells::is_pair[args] || !cells::is_pair[cells::tail_of[args]]] {
        return cells::raise[cells::LispError.BadForm, "lambda wants (lambda (params) body...)"];
    };
    return cells::mk_clos[cells::head_of[args], cells::tail_of[args], env];
}

// and returns the first false value, or the last value
func do_and[args: i64, env: i64] return[i64!cells::LispError] {
    mut cur         = args;
    mut result: i64 = 0;
    limit[cells::is_pair[cur]][cur = cells::tail_of[cur]] {
        set result = evaluate[cells::head_of[cur], env]?;
        if[!truthy[result]] {
            return Ok[result];
        };
    };
    return Ok[result];
}

// or returns the first true value, or the last value
func do_or[args: i64, env: i64] return[i64!cells::LispError] {
    mut cur         = args;
    mut result: i64 = 0;
    limit[cells::is_pair[cur]][cur = cells::tail_of[cur]] {
        set result = evaluate[cells::head_of[cur], env]?;
        if[truthy[result]] {
            return Ok[result];
        };
    };
    return Ok[result];
}

func do_quote[args: i64] return[i64!cells::LispError] {
    if[cells::list_len[args] != 1] {
        return cells::raise[cells::LispError.BadForm, "quote wants one argument"];
    };
    return Ok[cells::nth[args, 0]];
}

func apply_clos[fn: i64, argv: i64] return[i64!cells::LispError] {
    expr frame = bind_params[cells::params_of[fn], argv, cells::env_of[fn]]?;
    return eval_body[cells::body_of[fn], frame];
}

func prim_print[args: i64] return[i64!cells::LispError] {
    cells::show[cells::nth[args, 0], ""];
    io::print["\n"];
    return cells::mk_unit[];
}

func apply_prim[id: i64, args: i64] return[i64!cells::LispError] {
    expr want_n = prim_arity[id];
    if[want_n >= 0 && cells::list_len[args] != want_n] {
        return cells::raise[cells::LispError.Arity, "that builtin got the wrong number of arguments"];
    };
    match id {
        P_ADD => { return arith[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_SUB => { return arith[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_MUL => { return arith[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_DIV => { return arith[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_MOD => { return arith[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_EQ => { return cells::mk_bool[cell_eq[cells::nth[args, 0], cells::nth[args, 1]]]; },
        P_LT => { return order_builtin[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_LE => { return order_builtin[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_GT => { return order_builtin[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_GE => { return order_builtin[id, cells::nth[args, 0], cells::nth[args, 1]]; },
        P_CONS => { return cells::cons[cells::nth[args, 0], cells::nth[args, 1]]; },
        P_CAR => { return car_builtin[cells::nth[args, 0]]; },
        P_CDR => { return cdr_builtin[cells::nth[args, 0]]; },
        P_LIST => { return Ok[args]; },
        P_NULL => { return cells::mk_bool[cells::nth[args, 0] == 0]; },
        P_LEN => { return cells::mk_int[cells::list_len[cells::nth[args, 0]]]; },
        P_NOT => { return cells::mk_bool[!truthy[cells::nth[args, 0]]]; },
        _ => { return prim_print[args]; },
    };
    return cells::raise[cells::LispError.Type, "no such builtin"];
}

func car_builtin[v: i64] return[i64!cells::LispError] {
    if[!cells::is_pair[v]] {
        return cells::raise[cells::LispError.Type, "car wants a non-empty list"];
    };
    return Ok[cells::head_of[v]];
}

func cdr_builtin[v: i64] return[i64!cells::LispError] {
    if[!cells::is_pair[v]] {
        return cells::raise[cells::LispError.Type, "cdr wants a non-empty list"];
    };
    return Ok[cells::tail_of[v]];
}

func eval_call[form: i64, env: i64] return[i64!cells::LispError] {
    expr head = cells::head_of[form];
    expr args = cells::tail_of[form];
    if[cells::kind[head] == cells::T_SYM] {
        if[cells::sym_is[head, "if"]] { return do_if[args, env]; };
        if[cells::sym_is[head, "define"]] { return do_define[args, env]; };
        if[cells::sym_is[head, "lambda"]] { return do_lambda[args, env]; };
        if[cells::sym_is[head, "begin"]] { return eval_body[args, env]; };
        if[cells::sym_is[head, "and"]] { return do_and[args, env]; };
        if[cells::sym_is[head, "or"]] { return do_or[args, env]; };
        if[cells::sym_is[head, "quote"]] { return do_quote[args]; };
    };
    expr fn   = evaluate[head, env]?;
    expr argv = eval_args[args, env]?;
    if[cells::kind[fn] == cells::T_PRIM] {
        return apply_prim[cells::prim_id[fn], argv];
    };
    if[cells::kind[fn] == cells::T_CLOS] {
        return apply_clos[fn, argv];
    };
    return cells::raise[cells::LispError.NotAFunction, "the head of that form is not callable"];
}

// ── the session ─────────────────────────────────────────────────────────

func define_builtin[frame: i64, name: str, id: i64] return[i64!cells::LispError] {
    expr label               = cells::mk_sym[name]?;
    expr prec                = cells::mk_prim[id]?;
    expr b                   = cells::mk_bind[label, prec, cells::binds_of[frame]]?;
    set cells::heap[frame].a = b;
    return Ok[id];
}

// a fresh global frame, every builtin bound in it, a full tank of fuel
pre[f > 0]
func boot[f: i64] return[i64!cells::LispError] {
    set evals        = 0;
    set steps        = 0;
    set budget.left  = f;
    expr frame       = cells::mk_frame[0]?;
    set global_frame = frame;
    /*
     * Bindings are prepended to the frame's chain and looked up from its
     * head, so the list is installed back to front: the operators hot code
     * calls most (+ - * ...) end up nearest the head, keywords and printing
     * last. The report's numbers say whether that ordering was worth it.
     */
    mut id: i64 = PRIM_COUNT;
    limit[id >= 1][id -= 1] {
        define_builtin[frame, prim_name[id], id]?;
    };
    return Ok[frame];
}

func eval_top[form: i64] return[i64!cells::LispError] {
    return evaluate[form, global_frame];
}

func fuel_left[] return[i64] {
    return budget.left;
}

func global_count[] return[i64] {
    return cells::binds_count[cells::binds_of[global_frame]];
}

func show_prims[] {
    mut id: i64 = 1;
    limit[id <= PRIM_COUNT][id += 1] {
        io::print[prim_name[id], " "];
    };
}

// the interpreter's own description, for the report
func describe[] {
    io::print[
        "gauge ",
        fuel_left[],
        " units left, ",
        evals,
        " cells evaluated, ",
        steps,
        " body steps, ",
        global_count[],
        " globals",
    ];
}
