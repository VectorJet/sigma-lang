/*
 * infrastructure/context/scope — the construct stack: which construct each
 * phase is inside, for the reports it makes (book 23.12).
 *
 * The parser and the checker push what they are working on: an anchor names a
 * whole construct ("the function 'f'"), a part a piece of one ("the parameter
 * list"). Each entry is tagged with its phase, so when the checker runs the
 * parser (an @ast block, a generator) the two do not mix: ctx_construct[PH_PARSE]
 * says "the parameter list of the function 'f'", ctx_construct[PH_SEMANTIC]
 * "the condition of an if in the function 'f'". Every pusher gets the depth it
 * found and restores it with ctx_leave on every path.
 *
 * This is transient bookkeeping of the walk in progress, not a record kept for
 * later: an entry exists while the construct is being worked on.
 *
 *   ctx_enter ctx_enter_part ctx_enter_named ctx_enter_part_named
 *   ctx_enter_token ctx_rename_token ctx_leave ctx_depth ctx_construct
 */

use[PH_PARSE from defs];
use[
    buf_cstr,
    buf_cstr_copy,
    buf_mem,
    buf_new,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    from rt
];
use[as_tok, tok_txt from records];

const CTX_MAX: i64 = 128; // deeper entries count, but are not kept

/*
 * An entry's text is rendered only when a report asks for it: most entries
 * are left again without one, so a named entry keeps its kind and the name's
 * bytes, and "<kind> '<name>'" is built in ctx_text.
 */
store ctx_entry {
    mut text:  i64; // the construct's text, or the kind of a named one
    mut part:  i64;
    mut phase: i64;
    mut name:  i64; // a named entry's name bytes, else 0
    mut len:   i64;
}

const CTX_ENTRY: i64 = 40; // sizeof[ctx_entry]

mut G_stack: i64 = 0;
mut G_depth: i64 = 0;

export func ctx_depth[] return[i64] {
    return G_depth;
}

// back to depth d
export func ctx_leave[d: i64] {
    if[d >= 0 && d <= G_depth] {
        set G_depth = d;
    };
}

func ctx_at[i: i64] return[ptr[ctx_entry]] {
    @unsafe {
        return bitcast[G_stack +% CTX_ENTRY *% i, ptr[ctx_entry]];
    };
}

func ctx_push[phase: i64, text: i64, part: i64, name: i64, len: i64] return[i64] {
    if[G_stack == 0] {
        fe_perm_begin[];
        set G_stack = fe_alloc[CTX_ENTRY * CTX_MAX];
        fe_perm_end[];
    };
    expr d = G_depth;
    if[d < CTX_MAX] {
        expr e      = ctx_at[d];
        set e.text  = text;
        set e.part  = part;
        set e.phase = phase;
        set e.name  = name;
        set e.len   = len;
    };
    set G_depth = d + 1;
    return d;
}

// entry i's text: "<kind> '<name>'" for a named one, built once
func ctx_text[i: i64] return[i64] {
    expr e = ctx_at[i];
    if[e.name != 0] {
        expr b = buf_new[64];
        buf_cstr[b, cstr_at[e.text]];
        buf_cstr[b, " '"];
        buf_mem[b, e.name, e.len];
        buf_cstr[b, "'"];
        set e.text = buf_cstr_copy[b];
        set e.name = 0;
    };
    return e.text;
}

// a whole construct; returns the depth to restore
export func ctx_enter[phase: i64, text_text: cstr] return[i64] {
    return ctx_push[phase, cstr_addr[text_text], 0, 0, 0];
}

// a piece of the enclosing construct; returns the depth to restore
export func ctx_enter_part[phase: i64, text_text: cstr] return[i64] {
    return ctx_push[phase, cstr_addr[text_text], 1, 0, 0];
}

// a whole construct with a name: "<kind> '<name>'" ("the function 'f'")
export func ctx_enter_named[phase: i64, kind_text: cstr, p: i64, n: i64] return[i64] {
    return ctx_push[phase, cstr_addr[kind_text], 0, p, n];
}

// a piece with a name ("the initializer of 'x'")
export func ctx_enter_part_named[phase: i64, kind_text: cstr, p: i64, n: i64] return[i64] {
    return ctx_push[phase, cstr_addr[kind_text], 1, p, n];
}

// name the construct entered at depth d by the token t (once it is known)
export func ctx_rename_token[d: i64, kind_text: cstr, t: i64] {
    if[d < 0 || d >= G_depth || d >= CTX_MAX] {
        return;
    };
    expr e     = ctx_at[d];
    set e.text = cstr_addr[kind_text];
    set e.name = tok_txt[t];
    set e.len  = as_tok[t].len;
}

// the innermost construct of phase, a part joined to its anchor ("the
// parameter list of the function 'f'"; the checker says "in"), or 0
export func ctx_construct[phase: i64] return[i64] {
    mut top: i64 = G_depth - 1;
    if[top >= CTX_MAX] {
        set top = CTX_MAX - 1;
    };
    limit[top >= 0 && ctx_at[top].phase != phase] {
        set top -= 1;
    };
    if[top < 0] {
        return 0;
    };
    expr text = ctx_text[top];
    if[ctx_at[top].part == 0] {
        return text;
    };
    mut i: i64 = top - 1;
    limit[i >= 0 && (ctx_at[i].phase != phase || ctx_at[i].part == 1)] {
        set i -= 1;
    };
    if[i < 0] {
        return text;
    };
    expr b = buf_new[96];
    buf_cstr[b, cstr_at[text]];
    if[phase == PH_PARSE] {
        buf_cstr[b, " of "];
    } else {
        buf_cstr[b, " in "];
    };
    buf_cstr[b, cstr_at[ctx_text[i]]];
    return buf_cstr_copy[b];
}
