/*
 * std/syntax/api — the frontend as a library (docs/internals/sigma-syntax-api.md).
 *
 *   use[std::syntax];
 *
 *   func check[p: syntax::Program] return[i64] {
 *       p.walk[p.root[], visit];
 *       return 0;
 *   }
 *
 *   func main[] return[i64] {
 *       syntax::use_sigc["build/sigc"];          // whose std and sigil the compile uses
 *       return syntax::analyze[["a.sig", "-t", "amd64"], check];
 *   }
 *
 * analyze runs the frontend through type checking; parse stops after the
 * root file is parsed (no imports, no types: Node.ty and Node.decl are none),
 * for tools such as fmt that work on code that does not check. Either one
 * runs once per process: the frontend is not reentrant, and handles are valid
 * only inside the callback.
 *
 * A program built on this package links the frontend; sigc nit compiles one
 * with `--whole -L <root> -L <root>/sigma/compiler/core` (features/build/runner).
 * There is no Builder in 1.0, but the stores leave room for one (handles
 * wrap ids, so a made node is a Node like a parsed one).
 */

use[std::alloc::heap];
use[std::process::env];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[
    F_COMPTIME,
    F_EXPORT,
    F_FOREIGN,
    F_INTERNAL,
    F_MUT,
    F_PRIVATE,
    F_PUBLIC,
    F_QUOTE,
    F_UNSAFE,
    F_UNSAFE_SEEN,
    F_UNSAFE_USED,
    PH_SEMANTIC,
    TOK_SIZE,
    from defs
];
use[N_APPLY, N_BOOL, N_IDENT, N_INT, N_MEMBER, N_OVER, N_RAWBLOCK, N_USE from syntax];
use[cstr_addr, cstr_at, cstr_len, fe_alloc, fe_copy, fe_cstr_of, mem_eq from rt];
use[
    node_a,
    node_b,
    node_c,
    node_con,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_prov,
    node_src,
    node_symbol,
    node_ty,
    from node
];
use[as_sym, as_tok, as_ty, sym_h, tok_txt, ty_h from records];
use[zork_add_source, zork_source_len, zork_source_path, zork_source_text from sigma::zork::sources];
use[zork_edit from sigma::zork::context];
use[zork_dom_add, zork_dom_known, zork_label, zork_label_add from sigma::zork::tables];
use[zork_deny, zork_drop_warnings, zork_error_count, zork_report from sigma::zork::zork];
use[lex_count, lex_set_fstr_keep, lex_source from sigma::compiler::infrastructure::lexer::scanner];
use[parse_program from sigma::compiler::infrastructure::parser::program];
use[script_path, script_set_mode from sigma::compiler::features::script::script];
use[sema_module_count, sema_module_name, sema_module_prog from sigma::compiler::infrastructure::sema::modules];
use[module_root_dir, path_abs from sigma::compiler::driver::toml];
use[drv_preset_self from sigma::compiler::driver::driver];
use[ev_module_listens from sigma::compiler::features::comptime::events];
use[fe_run, fe_set_analyzer from sigma::compiler::cli::main];

const VERSION_MAJOR: i64 = 1;
const VERSION_MINOR: i64 = 0;

// ── text ─────────────────────────────────────────────────────────────────

func view_of[p: i64, n: i64] return[str] {
    if[p == 0 || n <= 0] {
        return "";
    };
    @unsafe {
        return view[bitcast[p, ptr[u8]], n] as str;
    };
}

func cview[p: i64] return[str] {
    if[p == 0] {
        return "";
    };
    return view_of[p, cstr_len[cstr_at[p]]];
}

// s as a NUL-terminated copy (the compiler's C strings)
func to_c[s: noescape str] return[i64] {
    @unsafe {
        return fe_cstr_of[bitcast[s.data, i64], s.len as i64];
    };
}

// ── the run ──────────────────────────────────────────────────────────────

func no_program[p: Program] return[i64] {
    return 0;
}

mut G_f: func[Program] return[i64] = no_program;
mut G_toks: i64                    = 0;     // the root's tokens (TOK_SIZE records)
mut G_ntok: i64                    = 0;
mut G_path: i64                    = 0;     // the root file (C string)
mut G_parsed: bool                 = false; // parse[]: no sema
mut G_rsid: i64                    = 0 - 1; // the root file's source id

func on_tokens[toks: i64, n: i64] {
    set G_toks = toks;
    set G_ntok = n;
}

func on_level[arg: i64] {}

func on_program[prog: i64, path: i64] return[i64] {
    set G_path = path;
    set G_rsid = node_src[prog];
    return G_f[Program[prog = prog]];
}

// the sigc whose tree (std, sigil) the compile uses; before analyze / parse
// when this program is not itself in a toolchain tree
func use_sigc[path: str] {
    drv_preset_self[cstr_at[to_c[path]]];
}

func run_frontend[argv: noescape slice[str], f: func[Program] return[i64], mode: str] return[i64] {
    set G_f = f;
    expr n  = argv.len as i64 + 2;
    // the driver finds the environment after argv's NULL, as on the process
    // stack: argv, NULL, envp..., NULL
    expr envp   = env::block_addr[];
    mut ne: i64 = 0;
    @unsafe {
        limit[envp != 0 && deref[bitcast[envp + ne * 8, rawptr], i64] != 0][ne += 1] {};
    };
    expr av = fe_alloc[(n + ne + 2) * 8];
    @unsafe {
        set deref[bitcast[av, rawptr], i64] = to_c["sigc"];
        over[i = 0 until argv.len] {
            set deref[bitcast[av + (i as i64 + 1) * 8, rawptr], i64] = to_c[argv[i]];
        };
        set deref[bitcast[av + (n - 1) * 8, rawptr], i64] = to_c[mode];
        set deref[bitcast[av + n * 8, rawptr], i64]       = 0;
        over[j = 0 until ne] {
            set deref[bitcast[av + (n + 1 + j) * 8, rawptr], i64] = deref[bitcast[envp + j * 8, rawptr], i64];
        };
        set deref[bitcast[av + (n + 1 + ne) * 8, rawptr], i64] = 0;
    };
    fe_set_analyzer[on_program, on_tokens, on_level];
    return fe_run[n, av];
}

/*
 * the frontend through type checking with sigc's arguments (FILE, -t ARCH,
 * -L DIR, --root DIR, --fix, -Z ...), then f on the checked program. f's
 * result is the exit code; with errors in the program, f is not called and
 * it is 1. Under --fix, the edits reported are applied.
 */
func analyze[argv: noescape slice[str], f: func[Program] return[i64]] return[i64] {
    set G_parsed = false;
    return run_frontend[argv, f, "--nit"];
}

// the same through parsing only: the root file's tree, no imports, no types
func parse[argv: noescape slice[str], f: func[Program] return[i64]] return[i64] {
    set G_parsed = true;
    return run_frontend[argv, f, "--syntax-parse"];
}

// parse[] for a tool that reformats source: the same run, but the tokens are
// the lexer's and an f-string is one token (a reformatter must not see its
// pieces). tokens[], source[] and lex_text[] are what it reads.
func parse_source[argv: noescape slice[str], f: func[Program] return[i64]] return[i64] {
    set G_parsed = true;
    lex_set_fstr_keep[1];
    expr r = run_frontend[argv, f, "--syntax-parse"];
    lex_set_fstr_keep[0];
    return r;
}

func version[] return[(i64, i64)] {
    return (VERSION_MAJOR, VERSION_MINOR);
}

// ── vectors ──────────────────────────────────────────────────────────────

func push_node[v: vector[Node], n: Node] {
    match v.push[n] {
        Ok[x] => {},
        Err[e] => { panic["syntax: out of memory"]; },
    };
}

func new_nodes[] return[vector[Node]] {
    return vector_new[Node][heap::default_allocator[]];
}

// ── Program and Module ───────────────────────────────────────────────────

store Program {
    prog: i64;

    // the root module's tree (Kind.Module)
    op root[self: Program] return[Node] {
        return Node[id = self.prog];
    }

    op path[self: Program] return[str] {
        return cview[G_path];
    }

    // checked by analyze (false: parse only, no types or declarations)
    op checked[self: Program] return[bool] {
        return !G_parsed;
    }

    // the root first, then the modules it loaded (parse: the root only)
    op modules[self: Program] return[vector[Module]] {
        mut v      = vector_new[Module][heap::default_allocator[]];
        mut n: i64 = 1;
        if[!G_parsed] {
            set n = sema_module_count[];
        };
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            match v.push[Module[index = i, prog = module_prog[i, self.prog]]] {
                Ok[x] => {},
                Err[e] => { panic["syntax: out of memory"]; },
            };
        };
        return v;
    }

    // the root file's absolute, normalized path
    op abs_path[self: Program] return[str] {
        return cview[cstr_addr[path_abs[cstr_at[G_path]]]];
    }

    // the directory of the SIGMA.toml that governs the root, or ""
    op project_dir[self: Program] return[str] {
        return cview[module_root_dir[G_path]];
    }

    // depth first from `from`; f's Walk decides about each node's children
    op walk[self: Program, from: Node, f: func[Node] return[Walk]] {
        walk_node[from.id, f];
    }

    op report[self: Program, d: Diagnostic] {
        report_diag[d];
    }

    op error_count[self: Program] return[i64] {
        return zork_error_count[];
    }
}

func module_prog[i: i64, root: i64] return[i64] {
    if[G_parsed || i == 0] {
        return root;
    };
    return sema_module_prog[i];
}

store Module {
    index: i64;
    prog:  i64;

    op root[self: Module] return[Node] {
        return Node[id = self.prog];
    }

    // canonical name ("std::core::strings"; "" for the root)
    op name[self: Module] return[str] {
        if[G_parsed || self.index == 0] {
            return "";
        };
        return cview[cstr_addr[sema_module_name[self.index]]];
    }

    op path[self: Module] return[str] {
        return cview[zork_source_path[node_src[self.prog]]];
    }

    op is_root[self: Module] return[bool] {
        return self.index == 0;
    }

    op source[self: Module] return[str] {
        expr sid = node_src[self.prog];
        return view_of[zork_source_text[sid], zork_source_len[sid]];
    }
}

// ── Node ─────────────────────────────────────────────────────────────────

store Flags {
    is_public:      bool;
    is_private:     bool;
    is_internal:    bool;
    is_exported:    bool;
    is_foreign:     bool;
    is_unsafe:      bool;
    is_comptime:    bool;
    is_mutable:     bool;
    is_unsafe_seen: bool; // an @unsafe { } block sema checked
    is_unsafe_used: bool; // ... and something in it needed unsafe
    is_quoted:      bool; // an @ast { } block, or code in one
}

func flags_of[f: i64] return[Flags] {
    return Flags[
        is_public = (f & F_PUBLIC) != 0,
        is_private = (f & F_PRIVATE) != 0,
        is_internal = (f & F_INTERNAL) != 0,
        is_exported = (f & F_EXPORT) != 0,
        is_foreign = (f & F_FOREIGN) != 0,
        is_unsafe = (f & F_UNSAFE) != 0,
        is_comptime = (f & F_COMPTIME) != 0,
        is_mutable = (f & F_MUT) != 0,
        is_unsafe_seen = (f & F_UNSAFE_SEEN) != 0,
        is_unsafe_used = (f & F_UNSAFE_USED) != 0,
        is_quoted = (f & F_QUOTE) != 0,
    ];
}

func slot_val[n: i64, s: i64] return[i64] {
    if[n == 0] { return 0; };
    if[s == 1] { return node_a[n]; };
    if[s == 2] { return node_b[n]; };
    if[s == 3] { return node_c[n]; };
    if[s == 4] { return node_d[n]; };
    if[s == 5] { return node_e[n]; };
    if[s == 6] { return node_f[n]; };
    return 0;
}

store Node {
    id: i64;

    op is_none[self: Node] return[bool] {
        return self.id == 0;
    }

    op kind[self: Node] return[Kind] {
        return kind_of[self.id];
    }

    op is[self: Node, k: Kind] return[bool] {
        return self.id != 0 && kind_of[self.id] == k;
    }

    // made by a generator or a syntax extension, not written in the source
    op generated[self: Node] return[bool] {
        return self.id != 0 && node_prov[self.id] != 0;
    }

    // the child in role r (none when the kind has no such role or it is absent)
    op child[self: Node, r: Role] return[Node] {
        if[self.id == 0 || is_list_role[r]] {
            return Node[id = 0];
        };
        return Node[id = slot_val[self.id, slot_of[node_kind[self.id], r]]];
    }

    // the children in list role r, in order
    op list[self: Node, r: Role] return[vector[Node]] {
        mut v = new_nodes[];
        if[self.id == 0 || !is_list_role[r]] {
            return v;
        };
        mut x: i64 = slot_val[self.id, slot_of[node_kind[self.id], r]];
        limit[x != 0] {
            push_node[v, Node[id = x]];
            set x = node_next[x];
        };
        return v;
    }

    // the first node of list role r (walk on with next), none when empty
    op first[self: Node, r: Role] return[Node] {
        if[self.id == 0 || !is_list_role[r]] {
            return Node[id = 0];
        };
        return Node[id = slot_val[self.id, slot_of[node_kind[self.id], r]]];
    }

    // the next node of the list this node is in (Stmts, Args, Items, ...)
    op next[self: Node] return[Node] {
        if[self.id == 0] {
            return Node[id = 0];
        };
        return Node[id = node_next[self.id]];
    }

    // the attributes written on a declaration (#[...], @nit allow[...], pre/post)
    op attrs[self: Node] return[vector[Node]] {
        mut v = new_nodes[];
        if[self.id == 0] {
            return v;
        };
        mut x: i64 = node_con[self.id];
        limit[x != 0] {
            push_node[v, Node[id = x]];
            set x = node_next[x];
        };
        return v;
    }

    // a use whose module exports syntax forms or event listeners (book
    // 22.16, 22.17): it is used through them, not by name
    op is_syntax_import[self: Node] return[bool] {
        return self.id != 0 && node_kind[self.id] == N_USE && !G_parsed && ev_module_listens[self.id] != 0;
    }

    // every child, in slot order (which is source order for every kind)
    op children[self: Node] return[vector[Node]] {
        mut v = new_nodes[];
        kids_into[self.id, v];
        return v;
    }

    // the declared or referenced name (Ident, Member, Func, Param, Bind, ...)
    op name[self: Node] return[str] {
        if[self.id == 0] {
            return "";
        };
        expr k = node_kind[self.id];
        if[k == N_RAWBLOCK] {
            // "@asm" or "@sigil"
            expr at = node_a[self.id];
            if[at == 0] {
                return "";
            };
            return view_of[node_a[at], node_b[at]];
        };
        expr s = name_slot[k];
        if[s == 0] {
            return "";
        };
        if[k == N_OVER && !G_parsed && node_b[self.id] > 65535] {
            // after checking, an over's b slot holds the loop variable's
            // symbol, not the name's length (loops/check.sig over_set_sym);
            // code never checked (a generator's @ast) keeps the length
            expr vs = node_b[self.id];
            return view_of[as_sym[vs].name, as_sym[vs].len];
        };
        return view_of[slot_val[self.id, s], slot_val[self.id, s + 1]];
    }

    // a literal as written (Int, Float, Str with its quotes, Char)
    op literal[self: Node] return[str] {
        expr k = kind_of[self.id];
        if[k == Kind.Asm] {
            // the raw body
            return view_of[node_b[self.id], node_c[self.id]];
        };
        if[k == Kind.Int || k == Kind.Float || k == Kind.Str || k == Kind.CStr || k == Kind.Char] {
            return view_of[node_a[self.id], node_b[self.id]];
        };
        return "";
    }

    op bool_value[self: Node] return[bool] {
        return self.id != 0 && node_kind[self.id] == N_BOOL && node_a[self.id] != 0;
    }

    op operator[self: Node] return[Op] {
        if[self.id == 0] {
            return Op.NoOp;
        };
        expr s = op_slot[node_kind[self.id]];
        if[s == 0] {
            return Op.NoOp;
        };
        mut t = slot_val[self.id, s];
        if[s == 3 && t > 100] {
            // set x OP= v: the token is T_x + 100
            set t = t - 100;
        };
        return op_of_token[t, kind_of[self.id] == Kind.Unary];
    }

    // `set x OP= v` (Op is OP) rather than `set x = v` (Op.Assign)
    op compound[self: Node] return[bool] {
        return kind_of[self.id] == Kind.Set && node_c[self.id] > 100;
    }

    op call_kind[self: Node] return[CallKind] {
        if[self.id == 0] {
            return CallKind.NotCall;
        };
        expr k = node_kind[self.id];
        if[k != N_APPLY && k != N_MEMBER] {
            return CallKind.NotCall;
        };
        return call_kind_of[node_f[self.id]];
    }

    op flags[self: Node] return[Flags] {
        return flags_of[node_flags[self.id]];
    }

    // an expression's type after checking (none for statements, and under parse)
    op ty[self: Node] return[Type] {
        if[self.id == 0 || G_parsed] {
            return Type[id = 0];
        };
        return Type[id = node_ty[self.id]];
    }

    // what an Ident, Member or call names; a declaration's own symbol
    op decl[self: Node] return[Decl] {
        if[self.id == 0 || G_parsed] {
            return Decl[id = 0];
        };
        mut s  = sym_h[node_symbol[self.id]];
        expr k = node_kind[self.id];
        if[s == 0 && (k == N_IDENT || k == N_APPLY || k == N_MEMBER)] {
            set s = node_e[self.id];
        };
        return Decl[id = s];
    }

    // from its first token to its last (brackets balanced); empty when the
    // node is not in the root file or has no position
    op span[self: Node] return[Span] {
        return span_of[self.id, false];
    }

    // the same with a following ';'
    op stmt_span[self: Node] return[Span] {
        return span_of[self.id, true];
    }

    op text[self: Node] return[str] {
        return span_of[self.id, false].text[];
    }

    // 1-based line and column of the node's position
    op line[self: Node] return[i64] {
        return node_pos[self.id] >> 24;
    }

    op column[self: Node] return[i64] {
        return node_pos[self.id] & 16777215;
    }

    op in_root[self: Node] return[bool] {
        return self.id != 0 && G_toks != 0 && node_src[self.id] == root_sid[];
    }
}

// every node slot of n's kind: 1 node, 2 list
func slot_shape[k: i64, s: i64] return[i64] {
    mut r: i64 = 0;
    mut i: i64 = 0;
    limit[i < ROLE_COUNT][i += 1] {
        expr role = role_at[i];
        if[slot_of[k, role] == s] {
            if[is_list_role[role]] {
                return 2;
            };
            set r = 1;
        };
    };
    return r;
}

const ROLE_COUNT: i64 = 36;

func role_at[i: i64] return[Role] {
    if[i == 0] { return Role.Lhs; };
    if[i == 1] { return Role.Rhs; };
    if[i == 2] { return Role.Operand; };
    if[i == 3] { return Role.Target; };
    if[i == 4] { return Role.Value; };
    if[i == 5] { return Role.Cond; };
    if[i == 6] { return Role.Then; };
    if[i == 7] { return Role.Else; };
    if[i == 8] { return Role.Body; };
    if[i == 9] { return Role.Init; };
    if[i == 10] { return Role.Step; };
    if[i == 11] { return Role.From; };
    if[i == 12] { return Role.To; };
    if[i == 13] { return Role.Scrutinee; };
    if[i == 14] { return Role.Guard; };
    if[i == 15] { return Role.Pattern; };
    if[i == 16] { return Role.Handler; };
    if[i == 17] { return Role.Callee; };
    if[i == 18] { return Role.Object; };
    if[i == 19] { return Role.Type; };
    if[i == 20] { return Role.Return; };
    if[i == 21] { return Role.Lo; };
    if[i == 22] { return Role.Hi; };
    if[i == 23] { return Role.Alias; };
    if[i == 24] { return Role.Constraint; };
    if[i == 25] { return Role.Args; };
    if[i == 26] { return Role.Params; };
    if[i == 27] { return Role.Items; };
    if[i == 28] { return Role.Stmts; };
    if[i == 29] { return Role.Arms; };
    if[i == 30] { return Role.Captures; };
    if[i == 31] { return Role.Elems; };
    if[i == 32] { return Role.Fields; };
    if[i == 33] { return Role.Variants; };
    if[i == 34] { return Role.Path; };
    return Role.Generics;
}

// n's children appended to v, slot a..f, lists in order
func kids_into[n: i64, v: vector[Node]] {
    if[n == 0] {
        return;
    };
    expr k     = node_kind[n];
    mut s: i64 = 1;
    limit[s <= 6][s += 1] {
        expr shape = slot_shape[k, s];
        if[shape == 1] {
            expr c = slot_val[n, s];
            if[c != 0] {
                push_node[v, Node[id = c]];
            };
        } elif[shape == 2] {
            mut x: i64 = slot_val[n, s];
            limit[x != 0] {
                push_node[v, Node[id = x]];
                set x = node_next[x];
            };
        };
    };
}

// true: stop
func walk_node[n: i64, f: func[Node] return[Walk]] return[bool] {
    if[n == 0] {
        return false;
    };
    expr w = f[Node[id = n]];
    if[w == Walk.Stop] {
        return true;
    };
    if[w == Walk.Skip] {
        return false;
    };
    mut v = new_nodes[];
    kids_into[n, v];
    over[i = 0 until v.count[]] {
        if[walk_node[v.get[i].id, f]] {
            return true;
        };
    };
    return false;
}

// ── Type and Decl ────────────────────────────────────────────────────────

store Type {
    id: i64;

    op is_none[self: Type] return[bool] {
        return self.id == 0;
    }

    op kind[self: Type] return[TypeKind] {
        if[self.id == 0] {
            return TypeKind.NoType;
        };
        return type_kind_of[as_ty[self.id].kind];
    }

    // Int and Float width in bits (any width), else 0
    op bits[self: Type] return[i64] {
        if[self.id == 0] {
            return 0;
        };
        expr k = as_ty[self.id].kind;
        if[is_int_kind[k]] {
            return as_ty[self.id].a;
        };
        if[is_float_kind[k]] {
            return float_bits[k];
        };
        return 0;
    }

    op signed[self: Type] return[bool] {
        return self.id != 0 && is_int_kind[as_ty[self.id].kind] && as_ty[self.id].b != 0;
    }

    // bytes on the program's target
    op size[self: Type] return[i64] {
        if[self.id == 0] {
            return 0;
        };
        return as_ty[self.id].bytes;
    }

    // Ptr, Array, Slice: the element type
    op elem[self: Type] return[Type] {
        if[self.id == 0 || !is_elem_kind[as_ty[self.id].kind]] {
            return Type[id = 0];
        };
        return Type[id = as_ty[self.id].a];
    }

    // Array: its length
    op len[self: Type] return[i64] {
        if[self.id == 0 || !is_array_kind[as_ty[self.id].kind]] {
            return 0;
        };
        return as_ty[self.id].b;
    }

    // as diagnostics print it
    op name[self: Type] return[str] {
        if[self.id == 0] {
            return "";
        };
        return cview[as_ty[self.id].name];
    }

    // Store / Union: its declaration
    op decl_node[self: Type] return[Node] {
        if[self.id == 0 || !is_store_kind[as_ty[self.id].kind]] {
            return Node[id = 0];
        };
        return Node[id = as_ty[self.id].c];
    }
}

// the same type (types are interned: one record per type)
func same_type[a: Type, b: Type] return[bool] {
    return a.id != 0 && a.id == b.id;
}

store Decl {
    id: i64;

    op is_none[self: Decl] return[bool] {
        return self.id == 0;
    }

    op kind[self: Decl] return[DeclKind] {
        if[self.id == 0] {
            return DeclKind.NoDecl;
        };
        return decl_kind_of[as_sym[self.id].kind];
    }

    // its declaring node (none for builtins)
    op node[self: Decl] return[Node] {
        if[self.id == 0] {
            return Node[id = 0];
        };
        return Node[id = as_sym[self.id].decl];
    }

    op name[self: Decl] return[str] {
        if[self.id == 0] {
            return "";
        };
        return view_of[as_sym[self.id].name, as_sym[self.id].len];
    }

    op ty[self: Decl] return[Type] {
        if[self.id == 0] {
            return Type[id = 0];
        };
        return Type[id = ty_h[as_sym[self.id].ty]];
    }

    op flags[self: Decl] return[Flags] {
        if[self.id == 0 || as_sym[self.id].decl == 0] {
            return flags_of[0];
        };
        return flags_of[node_flags[as_sym[self.id].decl]];
    }

    // declared in the root file
    op in_root[self: Decl] return[bool] {
        return self.id != 0 && as_sym[self.id].module == root_sid[];
    }
}

// ── source, tokens, spans ────────────────────────────────────────────────

func root_sid[] return[i64] {
    return G_rsid;
}

mut G_lines: array[vector[i64], 1];
mut G_lines_for: i64 = 0 - 1;

// byte offsets of the root text's line starts
func lines[] return[vector[i64]] {
    if[G_lines_for != G_rsid] {
        mut v = vector_new[i64][heap::default_allocator[]];
        match v.push[0] {
            Ok[x] => {},
            Err[e] => { panic["syntax: out of memory"]; },
        };
        expr t = root_text[];
        over[i = 0 until t.len] {
            if[t[i] == 10 as u8] {
                match v.push[i as i64 + 1] {
                    Ok[x] => {},
                    Err[e] => { panic["syntax: out of memory"]; },
                };
            };
        };
        set G_lines[0]  = v;
        set G_lines_for = G_rsid;
    };
    return G_lines[0];
}

func root_text[] return[str] {
    return view_of[zork_source_text[G_rsid], zork_source_len[G_rsid]];
}

func root_base[] return[i64] {
    return zork_source_text[G_rsid];
}

// a byte offset in the root text as Zork's packed line << 24 | column
func pos_of_off[off: i64] return[i64] {
    expr ls     = lines[];
    mut lo: i64 = 0;
    mut hi: i64 = ls.count[] - 1;
    limit[lo < hi] {
        expr mid = (lo + hi + 1) / 2;
        if[ls.get[mid] <= off] {
            set lo = mid;
        } else {
            set hi = mid - 1;
        };
    };
    return ((lo + 1) << 24) | (off - ls.get[lo] + 1);
}

// a packed position as a byte offset in the root text
func off_of_pos[pos: i64] return[i64] {
    expr line = pos >> 24;
    expr ls   = lines[];
    if[line < 1 || line > ls.count[]] {
        return 0 - 1;
    };
    return ls.get[line - 1] + (pos & 16777215) - 1;
}

func tk_kind[i: i64] return[i64] {
    return as_tok[G_toks + i * TOK_SIZE].kind;
}

func tk_off[i: i64] return[i64] {
    return tok_txt[G_toks + i * TOK_SIZE] - root_base[];
}

func tk_len[i: i64] return[i64] {
    return as_tok[G_toks + i * TOK_SIZE].len as i64;
}

// the index of the token at or before byte offset off
func tok_at[off: i64] return[i64] {
    mut lo: i64 = 0;
    mut hi: i64 = G_ntok - 1;
    limit[lo < hi] {
        expr mid = (lo + hi + 1) / 2;
        if[tk_off[mid] <= off] {
            set lo = mid;
        } else {
            set hi = mid - 1;
        };
    };
    return lo;
}

store Span {
    start: i64; // byte offsets in the root text, end exclusive
    end:   i64;

    op is_empty[self: Span] return[bool] {
        return self.end <= self.start;
    }

    op text[self: Span] return[str] {
        if[self.end <= self.start || G_rsid < 0] {
            return "";
        };
        return view_of[root_base[] + self.start, self.end - self.start];
    }

    op line[self: Span] return[i64] {
        return pos_of_off[self.start] >> 24;
    }

    op column[self: Span] return[i64] {
        return pos_of_off[self.start] & 16777215;
    }
}

mut G_smin: i64 = 0;
mut G_smax: i64 = 0;

func note_pos[n: i64] {
    if[n == 0 || node_src[n] != G_rsid || node_pos[n] == 0] {
        return;
    };
    expr p = node_pos[n];
    if[G_smin == 0 || p < G_smin] {
        set G_smin = p;
    };
    if[p > G_smax] {
        set G_smax = p;
    };
}

func note_tree[n: i64] {
    if[n == 0] {
        return;
    };
    note_pos[n];
    mut v = new_nodes[];
    kids_into[n, v];
    over[i = 0 until v.count[]] {
        note_tree[v.get[i].id];
    };
}

// the tokens of n's subtree, widened until brackets balance; with_semi takes
// a following ';' too
func span_of[n: i64, with_semi: bool] return[Span] {
    if[G_toks == 0 || n == 0 || node_src[n] != G_rsid] {
        return Span[start = 0, end = 0];
    };
    set G_smin = 0;
    set G_smax = 0;
    note_tree[n];
    if[G_smin == 0] {
        return Span[start = 0, end = 0];
    };
    mut a: i64     = tok_at[off_of_pos[G_smin]];
    mut e: i64     = tok_at[off_of_pos[G_smax]];
    mut depth: i64 = 0;
    mut low: i64   = 0;
    mut i: i64     = a;
    limit[i <= e][i += 1] {
        expr k = tk_kind[i];
        if[is_open_tok[k]] {
            set depth += 1;
        } elif[is_close_tok[k]] {
            set depth -= 1;
            if[depth < low] {
                set low = depth;
            };
        };
    };
    mut need: i64 = 0 - low;
    limit[need > 0 && a > 0] {
        set a -= 1;
        expr k = tk_kind[a];
        if[is_open_tok[k]] {
            set need -= 1;
        } elif[is_close_tok[k]] {
            set need += 1;
        };
    };
    mut open: i64 = depth - low;
    limit[open > 0 && e + 1 < G_ntok] {
        set e += 1;
        expr k = tk_kind[e];
        if[is_open_tok[k]] {
            set open += 1;
        } elif[is_close_tok[k]] {
            set open -= 1;
        };
    };
    if[with_semi && e + 1 < G_ntok && is_semi_tok[tk_kind[e + 1]]] {
        set e += 1;
    };
    return Span[start = tk_off[a], end = tk_off[e] + tk_len[e]];
}

store Token {
    kind: TokenKind;
    span: Span;
}

// the root file's tokens
func tokens[] return[vector[Token]] {
    mut v      = vector_new[Token][heap::default_allocator[]];
    mut i: i64 = 0;
    limit[i < G_ntok][i += 1] {
        expr o = tk_off[i];
        match v.push[Token[kind = token_kind_of[tk_kind[i]], span = Span[start = o, end = o + tk_len[i]]]] {
            Ok[x] => {},
            Err[e] => { panic["syntax: out of memory"]; },
        };
    };
    return v;
}

// the root file's text
func source[] return[str] {
    return root_text[];
}

/*
 * ── text, for a tool that reformats source ───────────────────────────────
 *
 * parse[] and analyze[] run the frontend once per process; a reformatter
 * also has to look at its own output. These lex and parse source text on
 * their own, any number of times, once parse[] has initialised the
 * frontend. An f-string stays one token either way, so a tool never sees
 * its pieces.
 *
 *   syntax::parse[argv, f];                 // once: the input and its tokens
 *   expr ts = syntax::lex_text[path, out];  // the formatted text's tokens
 *   expr ok = syntax::parses[path, out];    // it still parses
 */

// the byte address of s's text
func addr_of_text[s: str] return[i64] {
    @unsafe {
        return bitcast[s.data, i64];
    };
}

// the tokens of text, lexed as path
func lex_text[path: str, text: str] return[vector[Token]] {
    expr at  = addr_of_text[text];
    expr n   = text.len as i64;
    expr c   = to_c[path];
    expr sid = zork_add_source[cstr_at[c], at, n];
    lex_set_fstr_keep[1];
    expr toks = lex_source[sid, at, n];
    lex_set_fstr_keep[0];
    expr nt = lex_count[];
    mut v   = vector_new[Token][heap::default_allocator[]];
    over[i = 0 until nt] {
        expr k  = as_tok[toks + i * TOK_SIZE].kind;
        expr o  = tok_txt[toks + i * TOK_SIZE] - at;
        expr ln = as_tok[toks + i * TOK_SIZE].len as i64;
        match v.push[Token[kind = token_kind_of[k], span = Span[start = o, end = o + ln]]] {
            Ok[x] => {},
            Err[e] => { panic["syntax: out of memory"]; },
        };
    };
    return v;
}

// does text parse as path? (the diagnostics are the compiler's)
func parses[path: str, text: str] return[bool] {
    expr at  = addr_of_text[text];
    expr n   = text.len as i64;
    expr c   = to_c[path];
    expr sid = zork_add_source[cstr_at[c], at, n];
    lex_set_fstr_keep[1];
    expr toks = lex_source[sid, at, n];
    lex_set_fstr_keep[0];
    expr nt = lex_count[];
    // the parser may rewrite the token array; the printer reads the lexer's
    expr copy = fe_alloc[nt * TOK_SIZE + TOK_SIZE];
    fe_copy[copy, toks, nt * TOK_SIZE];
    script_set_mode[script_path[c], sid];
    parse_program[copy, nt, sid, 0];
    script_set_mode[0, 0];
    zork_drop_warnings[];
    return zork_error_count[] == 0;
}

// ── diagnostics ──────────────────────────────────────────────────────────

store Edit {
    span:        Span;
    replacement: str;
}

store Diagnostic {
    domain:  str;   // Zork's banner word: "Nit" gives [Zork][Nit]
    code:    str;   // "N002"; its letters are the domain's prefix
    label:   str;   // the badge, "nit[self-assign]" ("" for none)
    level:   Level; // Error makes the code an error; Warning and Note keep the catalog's severity
    span:    Span;
    message: str;
    edits:   vector[Edit];
}

func no_edits[] return[vector[Edit]] {
    return vector_new[Edit][heap::default_allocator[]];
}

func one_edit[e: Edit] return[vector[Edit]] {
    mut v = no_edits[];
    match v.push[e] {
        Ok[x] => {},
        Err[er] => { panic["syntax: out of memory"]; },
    };
    return v;
}

func report_diag[d: Diagnostic] {
    mut p: i64 = 0;
    limit[p < d.code.len as i64 && d.code[p] >= 65 as u8 && d.code[p] <= 90 as u8][p += 1] {};
    if[d.domain.len > 0 && p > 0] {
        // once per prefix: a file can have more findings than the table has rows
        expr prefix = to_c[d.code[0 until p] as str];
        if[zork_dom_known[prefix] == 0] {
            zork_dom_add[cstr_at[prefix], cstr_at[to_c[d.domain]]];
        };
    };
    expr code = to_c[d.code];
    if[d.label.len > 0 && zork_label[code] == 0] {
        zork_label_add[code, to_c[d.label]];
    };
    if[d.level == Level.Error] {
        zork_deny[code];
    };
    over[i = 0 until d.edits.count[]] {
        expr e = d.edits.get[i];
        zork_edit[pos_of_off[e.span.start], pos_of_off[e.span.end], cstr_at[to_c[e.replacement]], 0];
    };
    mut pos: i64 = 0;
    if[d.span.end > d.span.start || d.span.start > 0] {
        set pos = pos_of_off[d.span.start];
    };
    zork_report[PH_SEMANTIC, cstr_at[code], cstr_at[to_c[d.message]], G_rsid, pos];
}

// a diagnostic at node n
func at[n: Node, code: str, message: str] return[Diagnostic] {
    mut sp = n.span[];
    if[sp.is_empty[] && n.id != 0 && node_src[n.id] == G_rsid] {
        expr o = off_of_pos[node_pos[n.id]];
        set sp = Span[start = o, end = o];
    };
    return Diagnostic[
        domain = "",
        code = view_of[
            to_c[code],
            code.len as i64,
        ],
        label = "",
        level = Level.Warning,
        span = sp,
        message = view_of[to_c[message], message.len as i64],
        edits = no_edits[],
    ];
}

// ── edits and helpers ────────────────────────────────────────────────────

// remove statement n: the whole line when nothing else is on it
func delete_stmt[n: Node] return[Edit] {
    expr sp = n.stmt_span[];
    if[sp.is_empty[]] {
        return Edit[span = sp, replacement = ""];
    };
    expr t      = root_text[];
    expr tn     = t.len as i64;
    mut s: i64  = sp.start;
    mut e: i64  = sp.end;
    mut ls: i64 = s;
    limit[ls > 0 && (t[ls - 1] == 32 as u8 || t[ls - 1] == 9 as u8)][ls -= 1] {};
    mut le: i64 = e;
    limit[le < tn && (t[le] == 32 as u8 || t[le] == 9 as u8)][le += 1] {};
    if[(ls == 0 || t[ls - 1] == 10 as u8) && (le == tn || t[le] == 10 as u8)] {
        set s = ls;
        set e = le;
        if[e < tn] {
            set e += 1;
        };
    };
    return Edit[span = Span[start = s, end = e], replacement = ""];
}

func replace[n: Node, text: str] return[Edit] {
    return Edit[span = n.span[], replacement = view_of[to_c[text], text.len as i64]];
}

func text_eq[a: i64, an: i64, b: i64, bn: i64] return[bool] {
    return an == bn && mem_eq[a, an, cstr_at[b], bn] == 1;
}

// a and b are the same side-effect-free expression, written the same way:
// names, literals, members, unary and binary operators, indexing
func same_expr[a: Node, b: Node] return[bool] {
    if[a.id == 0 || b.id == 0] {
        return false;
    };
    expr k = node_kind[a.id];
    if[k != node_kind[b.id]] {
        return false;
    };
    expr ka = kind_of[a.id];
    if[ka == Kind.Ident || ka == Kind.Int] {
        return text_eq[node_a[a.id], node_b[a.id], node_a[b.id], node_b[b.id]];
    };
    if[ka == Kind.Bool] {
        return node_a[a.id] == node_a[b.id];
    };
    if[ka == Kind.Member] {
        return text_eq[node_b[a.id], node_c[a.id], node_b[b.id], node_c[b.id]]
            && same_expr[a.child[Role.Object], b.child[Role.Object]];
    };
    if[ka == Kind.Unary] {
        return node_a[a.id] == node_a[b.id] && same_expr[a.child[Role.Operand], b.child[Role.Operand]];
    };
    if[ka == Kind.Binary] {
        return node_a[a.id] == node_a[b.id] && same_expr[a.child[Role.Lhs], b.child[Role.Lhs]]
            && same_expr[a.child[Role.Rhs], b.child[Role.Rhs]];
    };
    if[ka == Kind.Apply && a.call_kind[] == CallKind.Index && b.call_kind[] == CallKind.Index] {
        if[!same_expr[a.child[Role.Callee], b.child[Role.Callee]]] {
            return false;
        };
        expr xs = a.list[Role.Args];
        expr ys = b.list[Role.Args];
        if[xs.count[] != ys.count[]] {
            return false;
        };
        over[i = 0 until xs.count[]] {
            if[!same_expr[xs.get[i], ys.get[i]]] {
                return false;
            };
        };
        return true;
    };
    return false;
}
