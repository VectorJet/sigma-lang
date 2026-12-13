// compiler/production/gen.sig — sigIL code generation (book 28.2.5, ch. 29).
//
//   gen_program(program) -> output buffer (sigIL text)
//
// Every local lives in a stack slot allocated in the entry block (sigil's
// promote pass turns scalar slots into SSA values). Expression values are
// "handles": %t<n> temporaries, %v<n> local slots, %p<n> incoming
// parameters. A value of an aggregate type (store, array, str) is the
// address of its storage.
//
// Runtime checks the book requires: + - * and unary - trap on overflow
// (R010), indexing is bounds-checked (R001), checked `as` narrowing uses
// sigil's chk range (R013).

declare op[gen_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

const[int][HV] = 1099511627776;      // 1 << 40: %v<n> local slots
const[int][HP] = 2199023255552;      // 2 << 40: %p<n> parameters

expr[G_types] = 0;     // type definitions
expr[G_data] = 0;      // data definitions
expr[G_funcs] = 0;     // function definitions
expr[G_uses_c] = 0;    // a foreign C function is called
expr[G_fb] = 0;        // the current function's body
expr[G_ab] = 0;        // the current function's entry-block allocas
expr[G_tmp] = 0;
expr[G_lbl] = 0;
expr[G_term] = 0;      // the current block has ended
expr[G_mt_min] = 0;    // match_plan: the lowest value in the jump table
expr[G_mt_n] = 0;      // match_plan: the number of table slots
expr[G_nstr] = 0;
expr[G_loopframes] = 0; // [break target, continue target, defer depth]
expr[G_loopcap] = 0;
expr[G_loopd] = 0;
expr[G_gret] = 0;      // return type of the current function
expr[G_gmain] = 0;     // the current function is main
expr[G_ginst] = 0;     // the current function is a generic instance (weak, book 18.12.3)
expr[G_dpfx] = 0;      // string-literal data prefix: a module compiled alone names its own
expr[G_curfn] = 0;     // the function being generated
expr[G_defers] = 0;    // pending defers: [statement, block depth] pairs
expr[G_defercap] = 0;
expr[G_ndefer] = 0;
expr[G_depth] = 0;     // block nesting depth in the current function
expr[G_prog_items] = 0; // the program's declarations (global initializers)

// ── emission helpers ────────────────────────────────────────────────────

declare func[e(s[ptr])] return[void] {
    eval buf_cstr[G_fb, s];
}

declare func[ei(v[int])] return[void] {
    eval buf_int[G_fb, v];
}

declare func[ev(h[int])] return[void] {
    if[h >= HP] {
        eval buf_cstr[G_fb, "%p"];
        eval buf_int[G_fb, h - HP];
    } elif[h >= HV] {
        eval buf_cstr[G_fb, "%v"];
        eval buf_int[G_fb, h - HV];
    } else {
        eval buf_cstr[G_fb, "%t"];
        eval buf_int[G_fb, h];
    };
}

declare func[ety(t[ptr])] return[void] {
    expr[k] = qword[t];
    if[k == TY_ULIT || k == TY_ERROR || k == TY_NULL] {
        eval e["i64"];
        return;
    };
    if[k == TY_FLIT] {
        eval e["f64"];
        return;
    };
    eval e[ty_sig[t]];
}

// start an instruction line (a new block first if the last one ended)
declare func[ln()] return[void] {
    if[G_term == 1] {
        op set[G_lbl] += 1;
        eval e["@D"];
        eval ei[G_lbl];
        eval e[":\n"];
        op set[G_term] = 0;
    };
    eval e["    "];
}

declare func[nl()] return[void] {
    eval e["\n"];
}

declare func[tmp()] return[int] {
    op set[G_tmp] += 1;
    return G_tmp;
}

declare func[label()] return[int] {
    op set[G_lbl] += 1;
    return G_lbl;
}

declare func[place_label(l[int])] return[void] {
    if[G_term == 0] {
        eval e["    jmp @L"];
        eval ei[l];
        eval nl[];
    };
    eval e["@L"];
    eval ei[l];
    eval e[":\n"];
    op set[G_term] = 0;
}

declare func[jmp(l[int])] return[void] {
    if[G_term == 1] {
        return;
    };
    eval ln[];
    eval e["jmp @L"];
    eval ei[l];
    eval nl[];
    op set[G_term] = 1;
}

declare func[jnz(c[int], a[int], b[int])] return[void] {
    eval ln[];
    eval e["jnz "];
    eval ev[c];
    eval e[", @L"];
    eval ei[a];
    eval e[", @L"];
    eval ei[b];
    eval nl[];
    op set[G_term] = 1;
}

// %d = op T a, b
declare func[i2(op_name[ptr], t[ptr], a[int], b[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = "];
    eval e[op_name];
    eval e[" "];
    eval ety[t];
    eval e[" "];
    eval ev[a];
    eval e[", "];
    eval ev[b];
    eval nl[];
    return d;
}

// %d = op T a
declare func[i1(op_name[ptr], t[ptr], a[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = "];
    eval e[op_name];
    eval e[" "];
    eval ety[t];
    eval e[" "];
    eval ev[a];
    eval nl[];
    return d;
}

// %d = op S a to D
declare func[iconv(op_name[ptr], s[ptr], a[int], dt[ptr])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = "];
    eval e[op_name];
    eval e[" "];
    eval ety[s];
    eval e[" "];
    eval ev[a];
    eval e[" to "];
    eval ety[dt];
    eval nl[];
    return d;
}

// %d = copy T <integer>
declare func[imm(t[ptr], v[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = copy "];
    eval ety[t];
    eval e[" "];
    eval ei[v];
    eval nl[];
    return d;
}

// %d = copy T <text>
declare func[imm_text(t[ptr], p[ptr], n[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = copy "];
    eval ety[t];
    eval e[" "];
    eval buf_mem[G_fb, p, n];
    eval nl[];
    return d;
}

declare func[iload(t[ptr], a[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = load "];
    eval ety[t];
    eval e[", ptr("];
    eval ety[t];
    eval e[") "];
    eval ev[a];
    eval nl[];
    return d;
}

// volatile forms: sigil keeps these exactly as written
declare func[ivload(t[ptr], a[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = load volatile "];
    eval ety[t];
    eval e[", ptr("];
    eval ety[t];
    eval e[") "];
    eval ev[a];
    eval nl[];
    return d;
}

declare func[ivstore(t[ptr], v[int], a[int])] return[void] {
    eval ln[];
    eval e["store volatile "];
    eval ety[t];
    eval e[" "];
    eval ev[v];
    eval e[", ptr("];
    eval ety[t];
    eval e[") "];
    eval ev[a];
    eval nl[];
}

declare func[istore(t[ptr], v[int], a[int])] return[void] {
    eval ln[];
    eval e["store "];
    eval ety[t];
    eval e[" "];
    eval ev[v];
    eval e[", ptr("];
    eval ety[t];
    eval e[") "];
    eval ev[a];
    eval nl[];
}

// field i of the aggregate of type t at address a
declare func[ifield(t[ptr], a[int], idx[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = field ptr("];
    eval ety[t];
    eval e[") "];
    eval ev[a];
    eval e[", i32 "];
    eval ei[idx];
    eval nl[];
    return d;
}

declare func[ioffset(a[int], bytes[int])] return[int] {
    expr[d] = tmp[];
    expr[base8] = tmp[];
    eval ln[];
    eval ev[base8];
    eval e[" = bitcast ptr(void) "];
    eval ev[a];
    eval e[" to ptr(u8)\n"];
    eval ln[];
    eval ln[];
    eval ev[d];
    eval e[" = offset ptr(u8) "];
    eval ev[base8];
    eval e[", i64 "];
    eval ev[bytes];
    eval nl[];
    return d;
}

declare func[iaddr(symname[ptr])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = addr @"];
    eval e[symname];
    eval nl[];
    return d;
}

// an entry-block slot of type t -> handle
declare func[slot(t[ptr])] return[int] {
    expr[d] = tmp[];
    eval buf_cstr[G_ab, "    %t"];
    eval buf_int[G_ab, d];
    eval buf_cstr[G_ab, " = alloca "];
    if[qword[t] == TY_ULIT] {
        eval buf_cstr[G_ab, "i64"];
    } else {
        eval buf_cstr[G_ab, ty_sig[t]];
    };
    eval buf_cstr[G_ab, "\n"];
    return d;
}

// call a runtime/void function with typed handles
declare func[call_void1(fn[ptr], t1[ptr], a1[int])] return[void] {
    eval ln[];
    eval e["call void @"];
    eval e[fn];
    eval e["("];
    eval ety[t1];
    eval e[" "];
    eval ev[a1];
    eval e[")\n"];
}

declare func[call_void0(fn[ptr])] return[void] {
    eval ln[];
    eval e["call void @"];
    eval e[fn];
    eval e["()\n"];
}

// jnz bad -> a block that calls panic_fn and halts
declare func[check_trap(bad[int], panic_fn[ptr])] return[void] {
    if[opt_on[OPT_CONTRACT_OFF] == 1 && cstr_eq[panic_fn, "__sigma_panic_contract"] == 1] {
        // -Z contract-off: no contract checks (book 17.4)
        return;
    };
    expr[lp] = label[];
    expr[lk] = label[];
    eval jnz[bad, lp, lk];
    eval place_label[lp];
    eval call_void0[panic_fn];
    eval ln[];
    eval e["halt\n"];
    op set[G_term] = 1;
    eval place_label[lk];
}

// ── program ─────────────────────────────────────────────────────────────

declare func[gen_program(prog[ptr])] return[ptr] {
    op set[G_types] = buf_new[4096];
    op set[G_data] = buf_new[4096];
    op set[G_funcs] = buf_new[65536];
    op set[G_loopframes] = fe_alloc[64 * 24];
    op set[G_loopcap] = 64;
    op set[G_defers] = fe_alloc[256 * 16];
    op set[G_defercap] = 256;
    op set[G_prog_items] = qword[prog + NA];
    // the initializers of every module's globals run at the start of main
    op set[G_prog_items] = 0;
    eval buf_cstr[G_types, "// generated by sigc (book 32.4)\n"];
    eval buf_cstr[G_types, "type @str = { ptr(u8), i64 };\n"];
    eval buf_cstr[G_types, "type @clo = { ptr(void), ptr(void) };\n"];
    eval buf_cstr[G_types, "type @any = { i64, ptr(void) };\n"];
    // union types first (their payload is an opaque aligned byte area),
    // then store types, dependencies first (sema_stores lists newest first)
    mut expr[ul] = types_unions[];
    limit[][ul != 0][] {
        eval gen_union_type[qword[ul + TA]];
        op set[ul] = qword[ul + TB];
    };
    eval gen_store_types[sema_stores[]];
    op set[G_dpfx] = "";
    if[sema_unit[] != 0] {
        // separate compilation (book 18.12): this module's code only; the
        // modules it imports are linked from their own objects
        if[sema_module_prefixed[0] == 1] {
            op set[G_dpfx] = cat_dot[sema_module_sym[0]];
        };
        eval gen_module[sema_module_prog[0]];
        if[sema_unit[] == 1] {
            eval gen_unit_init[];
        };
    } else {
        mut expr[mod] = 0;
        limit[][mod < sema_module_count[]][mod += 1] {
            eval gen_module[sema_module_prog[mod]];
        };
    };
    // closures (book 13.16): each body is its own function
    mut expr[cl] = sema_closures[];
    limit[][cl != 0][] {
        eval gen_closure_fn[qword[cl + TA]];
        op set[cl] = qword[cl + TB];
    };
    // generic instances (book 16.2.3): one function per instantiation
    mut expr[il] = sema_instances[];
    limit[][il != 0][] {
        expr[rec] = qword[il + TA];
        expr[clone] = qword[rec + 16];
        if[(qword[clone] == N_FUNC || qword[clone] == N_OPDECL) && qword[clone + NE] != 0] {
            op set[G_ginst] = 1;
            eval gen_function[clone, qword[rec + 32]];
            op set[G_ginst] = 0;
        };
        op set[il] = qword[il + TB];
    };
    expr[out] = buf_new[buf_len[G_types] + buf_len[G_data] + buf_len[G_funcs] + 16];
    if[sema_entry_wrap[] == 1] {
        eval gen_entry[];
    };
    if[G_uses_c == 1] {
        // the driver links the C library for foreign calls (book 26.8)
        eval buf_cstr[out, "# sigma-link: libc\n"];
    };
    eval buf_mem[out, buf_data[G_types], buf_len[G_types]];
    eval buf_mem[out, buf_data[G_data], buf_len[G_data]];
    eval buf_mem[out, buf_data[G_funcs], buf_len[G_funcs]];
    if[G_asm != 0] {
        eval buf_mem[out, buf_data[G_asm], buf_len[G_asm]];
    };
    return out;
}

declare func[gen_module(prog[ptr])] return[void] {
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        expr[k] = qword[it];
        if[is_generic_decl[it] == 1] {
            // generic: emitted per instance
        } elif[k == N_FUNC && qword[it + NE] != 0 && (qword[it + NFLAGS] & F_MACRO) == 0] {
            eval gen_function[it, 0];
        } elif[k == N_STORE] {
            mut expr[m] = qword[it + NC];
            limit[][m != 0][] {
                if[(qword[m] == N_OPDECL || qword[m] == N_FUNC) && qword[m + NE] != 0] {
                    eval gen_function[m, it];
                };
                op set[m] = qword[m + NNEXT];
            };
        } elif[k == N_BIND && qword[qword[qword[it + NSYM] + STYPE]] != TY_SYM && (qword[it + NFLAGS] & F_FOREIGN) == 0] {
            // a foreign global is the C library's storage: no definition here
            eval gen_global[it];
        };
        op set[it] = qword[it + NNEXT];
    };
}

declare func[gen_store_types(l[ptr])] return[void] {
    if[l == 0] {
        return;
    };
    eval gen_store_types[qword[l + TB]];
    expr[st] = qword[l + TA];
    expr[t] = qword[st + NTY];
    if[is_bitfield_store[st] == 1] {
        // a bitfield is its backing integer (book 5.2, 14.1)
        mut expr[bits] = qword[t + TA];
        if[bits < 1] {
            op set[bits] = 8;
        };
        expr[bt] = ty_int[bits, 0];
        eval buf_cstr[G_types, "type "];
        eval buf_cstr[G_types, ty_sig[t]];
        eval buf_cstr[G_types, " = "];
        eval buf_cstr[G_types, ty_sig[bt]];
        eval buf_cstr[G_types, ";\n"];
        return;
    };
    eval buf_cstr[G_types, "type "];
    eval buf_cstr[G_types, ty_sig[t]];
    eval buf_cstr[G_types, " = "];
    if[(qword[st + NFLAGS] & F_UNION) != 0] {
        // every field at offset 0: a C union (book 26.4.3)
        eval buf_cstr[G_types, "overlap "];
    } elif[(qword[st + NFLAGS] & F_PACKED) != 0] {
        // no padding between the fields (book 26.5)
        eval buf_cstr[G_types, "packed "];
    };
    eval buf_cstr[G_types, "{"];
    mut expr[first] = 1;
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            if[first == 0] {
                eval buf_cstr[G_types, ","];
            };
            eval buf_cstr[G_types, " "];
            expr[fty] = qword[m + NTY];
            if[qword[fty] == TY_PTR && qword[qword[fty + TA]] == TY_STORE] {
                // a pointer to a store (itself, or one defined later): sigil
                // types cannot refer forward, and every pointer is one word
                eval buf_cstr[G_types, "ptr(void)"];
            } else {
                eval buf_cstr[G_types, ty_sig[fty]];
            };
            op set[first] = 0;
        };
        op set[m] = qword[m + NNEXT];
    };
    if[first == 1] {
        // an empty store still needs a field for sigil
        eval buf_cstr[G_types, " u8"];
    };
    eval buf_cstr[G_types, " };\n"];
}

// the sigIL symbol of a global variable
declare func[global_sym(s[ptr])] return[ptr] {
    expr[b] = buf_new[32];
    if[(qword[qword[s + SDECL] + NFLAGS] & F_FOREIGN) != 0] {
        // a C library's global keeps its C name (book 26.4.3), and using
        // it means the program links the C library
        op set[G_uses_c] = 1;
        eval buf_mem[b, qword[qword[s + SDECL] + NA], qword[qword[s + SDECL] + NB]];
        return buf_cstr_copy[b];
    };
    eval buf_cstr[b, "g."];
    if[sema_module_prefixed[qword[qword[s + SDECL] + NSRC]] == 1] {
        eval buf_cstr[b, sema_module_sym[qword[qword[s + SDECL] + NSRC]]];
        eval buf_byte[b, 46];
    };
    eval buf_mem[b, qword[qword[s + SDECL] + NA], qword[qword[s + SDECL] + NB]];
    return buf_cstr_copy[b];
}

// a global: zeroed static storage; a constant initializer is stored
// directly, anything else at the start of main
declare func[gen_global(n[ptr])] return[void] {
    expr[s] = qword[n + NSYM];
    expr[t] = qword[s + STYPE];
    eval buf_cstr[G_data, "data @"];
    eval buf_cstr[G_data, global_sym[s]];
    eval buf_cstr[G_data, " = { "];
    if[qword[n + ND] != 0 && global_is_static[n] == 1 && eval_const[qword[n + ND]] == 1] {
        eval buf_cstr[G_data, ty_sig[t]];
        eval buf_byte[G_data, 32];
        eval buf_int[G_data, sema_const_value[]];
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_RAW;
    } else {
        eval buf_cstr[G_data, "skip "];
        mut expr[sz] = ty_size[t];
        if[sz < 1] {
            op set[sz] = 1;
        };
        eval buf_int[G_data, sz];
    };
    eval buf_cstr[G_data, " }\n"];
}

// the sigIL name of a function or op
declare func[func_sym(fn[ptr], owner[ptr])] return[ptr] {
    expr[b] = buf_new[32];
    if[owner == 0 && qword[fn + NSRC] == 0 && range_is[qword[fn + NA], qword[fn + NB], "main"] == 1 && sema_entry_wrap[] == 1] {
        // the user's main under an entry that runs hooks / the timeline
        return "__sigma_user_main";
    };
    if[owner == 0 && (qword[fn + NFLAGS] & (F_FOREIGN | F_EXPORT)) != 0] {
        // foreign and exported functions keep their C names (book 26.3)
        eval buf_mem[b, qword[fn + NA], qword[fn + NB]];
        return buf_cstr_copy[b];
    };
    if[sema_module_prefixed[qword[fn + NSRC]] == 1] {
        // a function of another module: <module>.<name> (main stays main)
        if[owner != 0 || range_is[qword[fn + NA], qword[fn + NB], "main"] == 0] {
            eval buf_cstr[b, sema_module_sym[qword[fn + NSRC]]];
            eval buf_byte[b, 46];
        };
    };
    if[owner != 0] {
        eval buf_mem[b, qword[owner + NA], qword[owner + NB]];
        eval buf_byte[b, 46];
    };
    eval buf_mem[b, qword[fn + NA], qword[fn + NB]];
    return buf_cstr_copy[b];
}

// how a value of type t is passed: by address (store, array) or by value
declare func[param_sig(t[ptr])] return[ptr] {
    expr[k] = qword[t];
    if[k == TY_STORE || k == TY_ARRAY] {
        return ty_sig[ty_ptr[t]];
    };
    if[k == TY_ULIT] {
        return "i64";
    };
    return ty_sig[t];
}

declare func[gen_function(fn[ptr], owner[ptr])] return[void] {
    expr[asmb] = asm_body_here[fn];
    if[asmb != 0] {
        eval gen_asm_body[fn, owner, asmb];
        return;
    };
    expr[fs] = qword[fn + NSYM];
    op set[G_fb] = buf_new[8192];
    op set[G_ab] = buf_new[1024];
    op set[G_tmp] = 0;
    op set[G_lbl] = 0;
    op set[G_term] = 0;
    op set[G_loopd] = 0;
    op set[G_gret] = qword[fn + NTY];
    op set[G_gmain] = 0;
    if[owner == 0 && range_is[qword[fn + NA], qword[fn + NB], "main"] == 1 && sema_entry_wrap[] == 0] {
        op set[G_gmain] = 1;
    };
    // header
    expr[h] = G_funcs;
    if[G_gmain == 1] {
        eval buf_cstr[h, "pub func i64 @main("];
    } else {
        if[G_ginst == 1 && sema_unit[] != 0] {
            // every module that uses an instance defines it (book 18.12.3)
            eval buf_cstr[h, "weak "];
        } elif[(qword[fn + NFLAGS] & F_EXPORT) != 0 || sema_unit[] != 0] {
            // compiled alone, a module's functions are linked from others
            eval buf_cstr[h, "pub "];
        };
        eval buf_cstr[h, "func "];
        expr[rt] = G_gret;
        if[qword[rt] == TY_STORE || qword[rt] == TY_ARRAY] {
            eval buf_cstr[h, ty_sig[rt]];
        } else {
            eval buf_cstr[h, param_sig[rt]];
        };
        eval buf_cstr[h, " @"];
        eval buf_cstr[h, func_sym[fn, owner]];
        eval buf_cstr[h, "("];
    };
    mut expr[p] = qword[fn + NC];
    mut expr[first] = 1;
    if[G_gmain == 1 && p == 0] {
        // a main without parameters still receives (argc, argv) from the
        // entry stub; the runtime keeps them for std/process/args
        eval buf_cstr[h, "i64 %argc, ptr(ptr(u8)) %argv"];
    };
    limit[][p != 0][] {
        expr[ps] = qword[p + NE];
        expr[pt] = qword[ps + STYPE];
        if[first == 0] {
            eval buf_cstr[h, ", "];
        };
        op set[first] = 0;
        eval buf_cstr[h, param_sig[pt]];
        eval buf_cstr[h, " %p"];
        eval buf_int[h, qword[ps + SID]];
        op set[p] = qword[p + NNEXT];
    };
    eval buf_cstr[h, ") {\n@entry:\n"];
    if[G_gmain == 1] {
        if[qword[fn + NC] == 0] {
            eval buf_cstr[h, "    call void @__sigma_args_set(i64 %argc, ptr(ptr(u8)) %argv)\n"];
        } elif[qword[qword[fn + NC] + NNEXT] != 0] {
            // main[argc, argv]: record the parameters under their own names
            expr[a0] = qword[qword[fn + NC] + NE];
            expr[a1] = qword[qword[qword[fn + NC] + NNEXT] + NE];
            eval buf_cstr[h, "    call void @__sigma_args_set(i64 %p"];
            eval buf_int[h, qword[a0 + SID]];
            eval buf_cstr[h, ", "];
            eval buf_cstr[h, param_sig[qword[a1 + STYPE]]];
            eval buf_cstr[h, " %p"];
            eval buf_int[h, qword[a1 + SID]];
            eval buf_cstr[h, ")\n"];
        };
    };
    // parameter slots: scalars are copied into a slot; aggregates are used
    // through the address they arrive with
    op set[p] = qword[fn + NC];
    limit[][p != 0][] {
        expr[ps] = qword[p + NE];
        expr[pt] = qword[ps + STYPE];
        if[ty_is_agg[pt] == 0] {
            eval buf_cstr[G_ab, "    %v"];
            eval buf_int[G_ab, qword[ps + SID]];
            eval buf_cstr[G_ab, " = alloca "];
            eval buf_cstr[G_ab, param_sig[pt]];
            eval buf_cstr[G_ab, "\n"];
            eval istore[pt, HP + qword[ps + SID], HV + qword[ps + SID]];
        };
        op set[p] = qword[p + NNEXT];
    };
    // globals whose initializers are not constants, and mixed-mode
    // top-level statements, run first in main
    if[G_gmain == 1] {
        eval gen_module_inits[];
    };
    // preconditions (book 17.2, runtime-checked mode: R011)
    op set[G_curfn] = fn;
    op set[G_ndefer] = 0;
    op set[G_depth] = 0;
    mut expr[pc] = qword[fn + NCON];
    if[(qword[fn + NFLAGS] & F_CONTRACT_OFF) != 0] {
        op set[pc] = 0;
    };
    limit[][pc != 0][] {
        if[range_is[qword[pc + NA], qword[pc + NB], "pre"] == 1] {
            expr[pv] = gen_expr[qword[pc + NC]];
            eval check_trap[i2["xor", ty_bool[], pv, imm[ty_bool[], 1]], "__sigma_panic_contract"];
        } elif[range_is[qword[pc + NA], qword[pc + NB], "post"] == 1] {
            // old[...] values are taken before the body (book 17.7)
            eval gen_old_captures[qword[pc + NC]];
        };
        op set[pc] = qword[pc + NNEXT];
    };
    // the body
    expr[body] = qword[fn + NE];
    if[(qword[fn + NFLAGS] & F_RAWBODY) != 0] {
        eval gen_raw_body[fn];
        eval buf_mem[h, buf_data[G_ab], buf_len[G_ab]];
        eval buf_mem[h, buf_data[G_fb], buf_len[G_fb]];
        eval buf_cstr[h, "}\n\n"];
        return;
    };
    eval gen_stmts[qword[body + NA], 1];
    if[G_term == 0] {
        if[qword[G_gret] == TY_VOID] {
            eval gen_posts[0];
        };
        eval run_defers[0, 0];
        eval ln[];
        if[G_gmain == 1] {
            eval e["ret i64 0\n"];
        } elif[qword[G_gret] == TY_VOID] {
            eval e["ret void\n"];
        } else {
            eval e["halt\n"];
        };
        op set[G_term] = 1;
    };
    eval buf_mem[h, buf_data[G_ab], buf_len[G_ab]];
    eval buf_mem[h, buf_data[G_fb], buf_len[G_fb]];
    eval buf_cstr[h, "}\n\n"];
}

// the slot handle of a local/param symbol
declare func[sym_slot(s[ptr])] return[int] {
    expr[t] = qword[s + STYPE];
    if[qword[s] == SK_PARAM && ty_is_agg[t] == 1] {
        return HP + qword[s + SID];
    };
    return HV + qword[s + SID];
}

// declare a local's slot (entry block)
declare func[declare_local(s[ptr])] return[void] {
    expr[t] = qword[s + STYPE];
    eval buf_cstr[G_ab, "    %v"];
    eval buf_int[G_ab, qword[s + SID]];
    eval buf_cstr[G_ab, " = alloca "];
    if[qword[t] == TY_ULIT || qword[t] == TY_ERROR] {
        eval buf_cstr[G_ab, "i64"];
    } elif[qword[t] == TY_FLIT] {
        eval buf_cstr[G_ab, "f64"];
    } else {
        eval buf_cstr[G_ab, ty_sig[t]];
    };
    eval buf_cstr[G_ab, "\n"];
}

// ── statements ──────────────────────────────────────────────────────────

declare func[gen_stmts(first[ptr], top[int])] return[void] {
    mut expr[s] = first;
    limit[][s != 0][] {
        if[top == 1 && qword[s + NNEXT] == 0 && qword[s] == N_EXPRSTMT && (qword[s + NFLAGS] & F_RAW) != 0] {
            // the implicit return
            eval gen_return_value[qword[s + NA]];
        } else {
            eval gen_stmt[s];
        };
        op set[s] = qword[s + NNEXT];
    };
}

declare func[gen_return_value(v[ptr])] return[void] {
    expr[h] = gen_value_as[v, G_gret];
    eval gen_posts[h];
    eval run_defers[0, is_err_return[v]];
    eval ln[];
    if[G_gmain == 1] {
        expr[w] = widen_i64[h, G_gret];
        eval e["ret i64 "];
        eval ev[w];
    } else {
        eval e["ret "];
        eval ety[G_gret];
        eval e[" "];
        eval ev[h];
    };
    eval nl[];
    op set[G_term] = 1;
}

// an integer handle as i64 (main's exit code, io.out)
declare func[widen_i64(h[int], t[ptr])] return[int] {
    expr[k] = qword[t];
    if[k == TY_INT && qword[t + TA] < 64] {
        if[qword[t + TB] == 1] {
            return iconv["sext", t, h, ty_i64[]];
        };
        return iconv["zext", t, h, ty_i64[]];
    };
    if[k == TY_INT && qword[t + TA] > 64] {
        return iconv["trunc", t, h, ty_i64[]];
    };
    if[k == TY_BOOL || k == TY_CHAR] {
        return iconv["zext", t, h, ty_i64[]];
    };
    return h;
}

declare func[gen_stmt(s[ptr])] return[void] {
    expr[k] = qword[s];
    if[k == N_BIND && qword[s + NE] != 0 && qword[qword[qword[s + NE] + STYPE]] == TY_SYM] {
        // a formula: compile time only (book 21.4)
        return;
    };
    if[k == N_BIND] {
        expr[ls] = qword[s + NE];
        eval declare_local[ls];
        if[qword[s + ND] != 0] {
            eval gen_init[sym_slot[ls], qword[ls + STYPE], qword[s + ND]];
        } else {
            eval gen_zero[sym_slot[ls], qword[ls + STYPE]];
        };
        return;
    };
    if[k == N_CONST] {
        return;
    };
    if[k == N_SET || k == N_ASSIGN] {
        if[k == N_ASSIGN && (qword[s + NFLAGS] & F_RAW) != 0] {
            // limit[i = 0]: declares i
            expr[id] = qword[s + NA];
            expr[ls] = qword[id + NE];
            eval declare_local[ls];
            eval gen_init[sym_slot[ls], qword[ls + STYPE], qword[s + NB]];
            return;
        };
        eval gen_set[s];
        return;
    };
    if[k == N_RETURN] {
        if[qword[s + NA] == 0] {
            eval gen_posts[0];
            eval run_defers[0, 0];
            eval ln[];
            if[G_gmain == 1] {
                eval e["ret i64 0\n"];
            } else {
                eval e["ret void\n"];
            };
            op set[G_term] = 1;
            return;
        };
        eval gen_return_value[qword[s + NA]];
        return;
    };
    if[k == N_BREAK] {
        eval run_defers[G_loop_depth_at[], 0];
        if[G_loopd > 0] {
            eval jmp[qword[G_loopframes + (G_loopd - 1) * 24]];
        };
        return;
    };
    if[k == N_CONTINUE] {
        eval run_defers[G_loop_depth_at[], 0];
        if[G_loopd > 0] {
            eval jmp[qword[G_loopframes + (G_loopd - 1) * 24 + 8]];
        };
        return;
    };
    if[k == N_GUARD] {
        expr[c] = gen_expr[qword[s + NA]];
        expr[lsuccess] = label[];
        expr[lfailure] = label[];
        eval jnz[c, lsuccess, lfailure];
        eval place_label[lfailure];
        eval gen_block[qword[s + NB]];
        // The failure block is required to terminate. Do not let label
        // placement synthesize a fallthrough edge into the success path.
        op set[G_term] = 1;
        eval place_label[lsuccess];
        return;
    };
    if[k == N_HALT] {
        eval call_void0["__sigma_halt"];
        eval ln[];
        eval e["halt\n"];
        op set[G_term] = 1;
        return;
    };
    if[k == N_IF] {
        eval gen_if[s];
        return;
    };
    if[k == N_LIMIT] {
        eval gen_limit[s];
        return;
    };
    if[k == N_OVER] {
        eval gen_over[s];
        return;
    };
    if[k == N_MATCH] {
        eval gen_match[s, 0];
        return;
    };
    if[k == N_EXPRSTMT && qword[s + NA] != 0 && qword[qword[s + NA]] == N_RAWBLOCK] {
        eval gen_raw_inline[qword[s + NA]];
        return;
    };
    if[k == N_EVAL || k == N_OPSTMT || k == N_EXPRSTMT] {
        eval gen_expr[qword[s + NA]];
        return;
    };
    if[k == N_BLOCK] {
        eval gen_block[s];
        return;
    };
    if[k == N_DEFER] {
        // defer / errdefer (book 23.7): remembered, run at scope exit
        if[G_ndefer >= G_defercap] {
            op set[G_defers] = fe_grow[G_defers, G_defercap * 16];
            op set[G_defercap] = G_defercap * 2;
        };
        op set[qword[G_defers + G_ndefer * 16]] = s;
        op set[qword[G_defers + G_ndefer * 16 + 8]] = G_depth;
        op set[G_ndefer] += 1;
        return;
    };
    if[k == N_BLOCKEXPR] {
        eval gen_block[qword[s + NA]];
        return;
    };
    if[k == N_ASSERT] {
        // a refinement check (book 2.3.3): R011 when it fails
        expr[av] = gen_expr[qword[s + NA]];
        eval check_trap[i2["xor", ty_bool[], av, imm[ty_bool[], 1]], "__sigma_panic_contract"];
        return;
    };
}

// initialize the storage at dst (of type t) from expression v
declare func[gen_init(dst[int], t[ptr], v[ptr])] return[void] {
    if[ty_is_agg[t] == 1] {
        expr[src] = gen_value_as[v, t];
        eval gen_copy[dst, src, t];
        return;
    };
    expr[h] = gen_value_as[v, t];
    eval istore[t, h, dst];
}

// zero the storage at dst
declare func[gen_zero(dst[int], t[ptr])] return[void] {
    expr[k] = qword[t];
    if[k == TY_UNION || k == TY_TUPLE || k == TY_CLOSURE] {
        expr[byte_dst] = tmp[];
        eval ln[];
        eval ev[byte_dst];
        eval e[" = bitcast ptr(void) "];
        eval ev[dst];
        eval e[" to ptr(u8)\n"];
        eval ln[];
        eval e["call void @__sigma_memzero(ptr(u8) "];
        eval ev[byte_dst];
        eval e[", i64 "];
        eval ei[ty_size[t]];
        eval e[")\n"];
        return;
    };
    if[k == TY_STORE] {
        if[is_bitfield_store[qword[t + TC]] == 1] {
            // the backing integer; defaults set their bits afterwards
            mut expr[bits] = qword[t + TA];
            if[bits < 1] {
                op set[bits] = 8;
            };
            if[bits <= 64] {
                expr[bt] = ty_int[bits, 0];
                eval istore[bt, imm[bt, 0], dst];
            } else {
                expr[byte_dst] = tmp[];
                eval ln[];
                eval ev[byte_dst];
                eval e[" = bitcast ptr(void) "];
                eval ev[dst];
                eval e[" to ptr(u8)\n"];
                eval ln[];
                eval e["call void @__sigma_memzero(ptr(u8) "];
                eval ev[byte_dst];
                eval e[", i64 "];
                eval ei[ty_size[t]];
                eval e[")\n"];
            };
            expr[st] = qword[t + TC];
            mut expr[m] = qword[st + NC];
            limit[][m != 0][] {
                if[qword[m] == N_FIELD && qword[m + ND] != 0] {
                    expr[ft] = qword[m + NTY];
                    expr[df] = gen_value_as[qword[m + ND], ft];
                    eval bf_set_addr[dst, t, qword[m + NSYM], df];
                };
                op set[m] = qword[m + NNEXT];
            };
            return;
        };
        expr[st] = qword[t + TC];
        mut expr[idx] = 0;
        mut expr[m] = qword[st + NC];
        limit[][m != 0][] {
            if[qword[m] == N_FIELD] {
                expr[f] = ifield[t, dst, idx];
                expr[ft] = qword[m + NTY];
                if[qword[m + ND] != 0] {
                    // the field's default (book 14.2.3)
                    eval gen_init[f, ft, qword[m + ND]];
                } else {
                    eval gen_zero[f, ft];
                };
                op set[idx] += 1;
            };
            op set[m] = qword[m + NNEXT];
        };
        return;
    };
    if[k == TY_ARRAY] {
        expr[et] = qword[t + TA];
        expr[cnt] = qword[t + TB];
        if[cnt <= 16] {
            mut expr[i] = 0;
            limit[][i < cnt][i += 1] {
                expr[ih] = imm[ty_i64[], i];
                expr[ep] = ielem[t, dst, ih];
                eval gen_zero[ep, et];
            };
            return;
        };
        // a loop for long arrays
        expr[ctr] = slot[ty_i64[]];
        eval istore[ty_i64[], imm[ty_i64[], 0], ctr];
        expr[lh] = label[];
        expr[lb] = label[];
        expr[lx] = label[];
        eval place_label[lh];
        expr[iv] = iload[ty_i64[], ctr];
        expr[c] = i2["cslt", ty_i64[], iv, imm[ty_i64[], cnt]];
        eval jnz[c, lb, lx];
        eval place_label[lb];
        expr[ep] = ielem[t, dst, iv];
        eval gen_zero[ep, et];
        eval istore[ty_i64[], i2["add", ty_i64[], iv, imm[ty_i64[], 1]], ctr];
        eval jmp[lh];
        eval place_label[lx];
        return;
    };
    if[k == TY_SLICE] {
        eval gen_zero[dst, ty_str[]];
        return;
    };
    if[k == TY_ANY] {
        eval istore[ty_i64[], imm[ty_i64[], 0], ifield[t, dst, 0]];
        eval istore[ty_rawptr[], imm[ty_rawptr[], 0], ifield[t, dst, 1]];
        return;
    };
    if[k == TY_STR] {
        eval istore[ty_rawptr[], imm[ty_rawptr[], 0], ifield[t, dst, 0]];
        eval istore[ty_i64[], imm[ty_i64[], 0], ifield[t, dst, 1]];
        return;
    };
    if[k == TY_F32 || k == TY_F64] {
        eval istore[t, imm_text[t, "0.0", 3], dst];
        return;
    };
    eval istore[t, imm[t, 0], dst];
}

declare func[ielem(t[ptr], a[int], idx[int])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = elem ptr("];
    eval ety[t];
    eval e[") "];
    eval ev[a];
    eval e[", i64 "];
    eval ev[idx];
    eval nl[];
    return d;
}

// copy an aggregate of type t from src to dst, field by field
declare func[gen_copy(dst[int], src[int], t[ptr])] return[void] {
    expr[k] = qword[t];
    if[k == TY_UNION || k == TY_TUPLE || k == TY_CLOSURE || k == TY_ANY] {
        eval gen_memcpy[dst, src, ty_size[t]];
        return;
    };
    if[k == TY_STORE] {
        if[is_bitfield_store[qword[t + TC]] == 1] {
            // one backing integer (its limbs for widths above 64)
            mut expr[bits] = qword[t + TA];
            if[bits < 1] {
                op set[bits] = 8;
            };
            if[bits <= 64] {
                expr[bt] = ty_int[bits, 0];
                eval istore[bt, iload[bt, src], dst];
            } else {
                eval gen_memcpy[dst, src, ty_size[t]];
            };
            return;
        };
        expr[st] = qword[t + TC];
        mut expr[idx] = 0;
        mut expr[m] = qword[st + NC];
        limit[][m != 0][] {
            if[qword[m] == N_FIELD] {
                expr[ft] = qword[m + NTY];
                expr[df] = ifield[t, dst, idx];
                expr[sf] = ifield[t, src, idx];
                if[ty_is_agg[ft] == 1] {
                    eval gen_copy[df, sf, ft];
                } else {
                    eval istore[ft, iload[ft, sf], df];
                };
                op set[idx] += 1;
            };
            op set[m] = qword[m + NNEXT];
        };
        return;
    };
    if[k == TY_SLICE] {
        eval gen_copy[dst, src, ty_str[]];
        return;
    };
    if[k == TY_STR] {
        eval istore[ty_rawptr[], iload[ty_rawptr[], ifield[t, src, 0]], ifield[t, dst, 0]];
        eval istore[ty_i64[], iload[ty_i64[], ifield[t, src, 1]], ifield[t, dst, 1]];
        return;
    };
    if[k == TY_ARRAY] {
        expr[et] = qword[t + TA];
        expr[cnt] = qword[t + TB];
        expr[ctr] = slot[ty_i64[]];
        eval istore[ty_i64[], imm[ty_i64[], 0], ctr];
        expr[lh] = label[];
        expr[lb] = label[];
        expr[lx] = label[];
        eval place_label[lh];
        expr[iv] = iload[ty_i64[], ctr];
        expr[c] = i2["cslt", ty_i64[], iv, imm[ty_i64[], cnt]];
        eval jnz[c, lb, lx];
        eval place_label[lb];
        expr[dp] = ielem[t, dst, iv];
        expr[sp] = ielem[t, src, iv];
        if[ty_is_agg[et] == 1] {
            eval gen_copy[dp, sp, et];
        } else {
            eval istore[et, iload[et, sp], dp];
        };
        eval istore[ty_i64[], i2["add", ty_i64[], iv, imm[ty_i64[], 1]], ctr];
        eval jmp[lh];
        eval place_label[lx];
        return;
    };
    eval istore[t, iload[t, src], dst];
}

// set place = v / set place op= v (the value is evaluated first, 10.3)
declare func[gen_set(s[ptr])] return[void] {
    expr[place] = qword[s + NA];
    expr[pt] = qword[place + NTY];
    expr[o] = qword[s + NC];
    if[qword[place] == N_MEMBER && qword[place + NF] == AK_FIELD && qword[place + NE] != 0] {
        // a bitfield field: update its bits in the backing integer
        expr[bf] = qword[place + NE];
        expr[bt] = qword[qword[bf + SOWNER] + NTY];
        if[is_bitfield_store[qword[bf + SOWNER]] == 1] {
            expr[ba] = gen_field_base[place];
            if[o == T_EQ] {
                eval bf_set_addr[ba, bt, qword[place + NE], gen_value_as[qword[s + NB], pt]];
                return;
            };
            expr[cur] = bf_get_addr[ba, bt, qword[place + NE]];
            expr[v] = gen_value_as[qword[s + NB], pt];
            eval bf_set_addr[ba, bt, qword[place + NE], gen_arith[o - T_ASSIGN_OFS, pt, cur, v]];
            return;
        };
    };
    if[o == T_EQ] {
        if[ty_is_agg[pt] == 1] {
            expr[src] = gen_value_as[qword[s + NB], pt];
            expr[dst] = gen_addr[place];
            eval gen_copy[dst, src, pt];
            return;
        };
        expr[v] = gen_value_as[qword[s + NB], pt];
        expr[dst] = gen_addr[place];
        eval istore[pt, v, dst];
        return;
    };
    expr[v] = gen_value_as[qword[s + NB], pt];
    expr[dst] = gen_addr[place];
    expr[cur] = iload[pt, dst];
    expr[r] = gen_arith[o - T_ASSIGN_OFS, pt, cur, v];
    eval istore[pt, r, dst];
}

declare func[gen_if(s[ptr])] return[void] {
    expr[c] = gen_expr[qword[s + NA]];
    expr[lt] = label[];
    expr[le] = label[];
    expr[lx] = label[];
    eval jnz[c, lt, le];
    eval place_label[lt];
    eval gen_block[qword[s + NB]];
    eval jmp[lx];
    eval place_label[le];
    expr[el] = qword[s + NC];
    if[el != 0] {
        if[qword[el] == N_IF] {
            eval gen_if[el];
        } else {
            eval gen_block[el];
        };
    };
    eval jmp[lx];
    eval place_label[lx];
}

declare func[push_loop(break_target[int], continue_target[int])] return[void] {
    if[G_loopd >= G_loopcap] {
        op set[G_loopframes] = fe_grow[G_loopframes, G_loopcap * 24];
        op set[G_loopcap] = G_loopcap * 2;
    };
    op set[qword[G_loopframes + G_loopd * 24]] = break_target;
    op set[qword[G_loopframes + G_loopd * 24 + 8]] = continue_target;
    op set[qword[G_loopframes + G_loopd * 24 + 16]] = G_depth;
    op set[G_loopd] += 1;
}

// the block depth of the innermost loop (break runs defers above it)
declare func[G_loop_depth_at()] return[int] {
    if[G_loopd > 0] {
        return qword[G_loopframes + (G_loopd - 1) * 24 + 16] + 1;
    };
    return 0;
}

declare func[gen_limit(s[ptr])] return[void] {
    if[qword[s + NA] != 0] {
        eval gen_stmt[qword[s + NA]];
    };
    expr[lc] = label[];
    expr[lb] = label[];
    expr[ls] = label[];
    expr[lx] = label[];
    eval place_label[lc];
    eval gen_loop_invariants[s];
    if[qword[s + NB] != 0] {
        expr[c] = gen_expr[qword[s + NB]];
        eval jnz[c, lb, lx];
    } else {
        eval jmp[lb];
    };
    eval place_label[lb];
    eval push_loop[lx, ls];
    eval gen_block[qword[s + ND]];
    op set[G_loopd] -= 1;
    eval jmp[ls];
    eval place_label[ls];
    if[qword[s + NC] != 0] {
        eval gen_stmt[qword[s + NC]];
    };
    eval jmp[lc];
    eval place_label[lx];
}

// over[i = a to b step k reverse]: inclusive bounds (book 10.x)
declare func[gen_over(s[ptr])] return[void] {
    expr[vs] = qword[s + NB];
    expr[t] = qword[s + NTY];
    eval declare_local[vs];
    expr[iv] = sym_slot[vs];
    expr[from] = gen_value_as[qword[s + NC], t];
    expr[to_v] = gen_value_as[qword[s + ND], t];
    mut expr[stepv] = 0;
    if[qword[s + NE] != 0] {
        op set[stepv] = gen_value_as[qword[s + NE], t];
    } else {
        op set[stepv] = imm[t, 1];
    };
    // the bound and step are evaluated once
    expr[tos] = slot[t];
    eval istore[t, to_v, tos];
    expr[sts] = slot[t];
    eval istore[t, stepv, sts];
    eval istore[t, from, iv];
    expr[lc] = label[];
    expr[lb] = label[];
    expr[ls] = label[];
    expr[lx] = label[];
    eval place_label[lc];
    eval gen_loop_invariants[s];
    expr[cur] = iload[t, iv];
    expr[bound] = iload[t, tos];
    mut expr[cmp] = "csle";
    expr[rev] = (qword[s + NFLAGS] & F_REVERSE);
    expr[half] = (qword[s + NFLAGS] & F_UNTIL);
    if[ty_signed[t] == 0] {
        op set[cmp] = "cule";
    };
    if[rev != 0] {
        if[ty_signed[t] == 0] {
            op set[cmp] = "cuge";
        } else {
            op set[cmp] = "csge";
        };
    };
    if[half != 0] {
        // until: the bound itself is excluded
        if[rev != 0 && ty_signed[t] == 0] {
            op set[cmp] = "cugt";
        } elif[rev != 0] {
            op set[cmp] = "csgt";
        } elif[ty_signed[t] == 0] {
            op set[cmp] = "cult";
        } else {
            op set[cmp] = "cslt";
        };
    };
    expr[c] = i2[cmp, t, cur, bound];
    eval jnz[c, lb, lx];
    eval place_label[lb];
    eval push_loop[lx, ls];
    eval gen_block[qword[s + NF]];
    op set[G_loopd] -= 1;
    eval jmp[ls];
    eval place_label[ls];
    // stop at the bound itself, so i never steps past the type's range
    expr[cur2] = iload[t, iv];
    if[half == 0] {
        expr[bound2] = iload[t, tos];
        expr[at_end] = i2["ceq", t, cur2, bound2];
        expr[lstep] = label[];
        eval jnz[at_end, lx, lstep];
        eval place_label[lstep];
    };
    expr[st2] = iload[t, sts];
    mut expr[nx] = 0;
    if[rev != 0] {
        op set[nx] = i2["sub", t, cur2, st2];
    } else {
        op set[nx] = i2["add", t, cur2, st2];
    };
    eval istore[t, nx, iv];
    eval jmp[lc];
    eval place_label[lx];
}

// is p a pattern that names one constant value (not a range, a wildcard
// or a binding)? its value is then G_cv
declare func[mt_const_pat(p[ptr])] return[int] {
    expr[k] = qword[p];
    if[k == N_WILD || k == N_RANGE || k == N_TYPEUNION] {
        return 0;
    };
    if[k == N_IDENT && (qword[p + NFLAGS] & F_RAW) != 0] {
        return 0;
    };
    return eval_const[p];
}

// a catch-all arm: _ or a binding
declare func[mt_default_pat(p[ptr])] return[int] {
    expr[k] = qword[p];
    if[k == N_WILD || (k == N_IDENT && (qword[p + NFLAGS] & F_RAW) != 0)] {
        return 1;
    };
    return 0;
}

// Jump-table plan for a match (book 10.18). Applies when the scrutinee is
// an integer or char of at most 64 bits, no arm has a guard or a range pattern,
// every other pattern is a constant, there are at least 4 constant values,
// and the values are dense (max - min <= 256, at least 25% of the slots).
// Returns the table, one qword per slot holding the (1-based) arm that
// owns that value or 0 for the default, with G_mt_min / G_mt_n set; 0 when
// the match is lowered as a chain of tests.
declare func[match_plan(s[ptr], st[ptr])] return[ptr] {
    if[(qword[st] != TY_INT && qword[st] != TY_CHAR) || ty_bits[st] > 64] {
        return 0;
    };
    mut expr[nv] = 0;
    mut expr[arm] = qword[s + NB];
    limit[][arm != 0][] {
        if[qword[arm + NB] != 0] {
            return 0;
        };
        expr[pat] = qword[arm + NA];
        if[mt_default_pat[pat] == 1] {
            break;
        };
        if[qword[pat] == N_TYPEUNION] {
            mut expr[alt] = qword[pat + NA];
            limit[][alt != 0][] {
                if[mt_const_pat[alt] == 0] {
                    return 0;
                };
                op set[nv] += 1;
                op set[alt] = qword[alt + NNEXT];
            };
        } else {
            if[mt_const_pat[pat] == 0] {
                return 0;
            };
            op set[nv] += 1;
        };
        op set[arm] = qword[arm + NNEXT];
    };
    if[nv < 4] {
        return 0;
    };
    expr[vals] = fe_alloc[nv * 8];
    expr[owner] = fe_alloc[nv * 8];
    mut expr[k] = 0;
    mut expr[ai] = 0;
    op set[arm] = qword[s + NB];
    limit[][arm != 0][] {
        expr[pat] = qword[arm + NA];
        if[mt_default_pat[pat] == 1] {
            break;
        };
        op set[ai] += 1;
        if[qword[pat] == N_TYPEUNION] {
            mut expr[alt] = qword[pat + NA];
            limit[][alt != 0][] {
                eval mt_const_pat[alt];
                op set[qword[vals + k * 8]] = sema_const_value[];
                op set[qword[owner + k * 8]] = ai;
                op set[k] += 1;
                op set[alt] = qword[alt + NNEXT];
            };
        } else {
            eval mt_const_pat[pat];
            op set[qword[vals + k * 8]] = sema_const_value[];
            op set[qword[owner + k * 8]] = ai;
            op set[k] += 1;
        };
        op set[arm] = qword[arm + NNEXT];
    };
    mut expr[lo] = qword[vals];
    mut expr[hi] = qword[vals];
    mut expr[j] = 1;
    limit[][j < nv][j += 1] {
        expr[v] = qword[vals + j * 8];
        if[v < lo] { op set[lo] = v; };
        if[v > hi] { op set[hi] = v; };
    };
    // an unsigned 64-bit value past 2^63 reads as negative: keep it simple
    if[qword[st] == TY_INT && ty_signed[st] == 0 && lo < 0] {
        return 0;
    };
    expr[span] = hi - lo;
    if[span < 0 || span > 256 || nv * 4 < span + 1] {
        return 0;
    };
    expr[tab] = fe_alloc[(span + 1) * 8];
    op set[j] = 0;
    limit[][j <= span][j += 1] {
        op set[qword[tab + j * 8]] = 0;
    };
    op set[j] = 0;
    limit[][j < nv][j += 1] {
        expr[slot_i] = qword[vals + j * 8] - lo;
        if[qword[tab + slot_i * 8] == 0] {
            op set[qword[tab + slot_i * 8]] = qword[owner + j * 8];
        };
    };
    op set[G_mt_min] = lo;
    op set[G_mt_n] = span + 1;
    return tab;
}

// switch idx, @default, @t0, @t1, ...: the sigIL jump table
declare func[jump_table(idx[int], ldef[int], tab[ptr], n[int], alab[ptr])] return[void] {
    eval ln[];
    eval e["switch "];
    eval ev[idx];
    eval e[", @L"];
    eval ei[ldef];
    mut expr[j] = 0;
    limit[][j < n][j += 1] {
        expr[owner] = qword[tab + j * 8];
        eval e[", @L"];
        if[owner == 0] {
            eval ei[ldef];
        } else {
            eval ei[qword[alab + (owner - 1) * 8]];
        };
    };
    eval nl[];
    op set[G_term] = 1;
}

// match on an integer, char, or bool; as a value when want != 0
declare func[gen_match(s[ptr], want[ptr])] return[int] {
    expr[st] = qword[s + NE];
    if[qword[st] == TY_UNION] {
        return gen_match_union[s, want];
    };
    expr[sv] = gen_value_as[qword[s + NA], st];
    expr[rt] = qword[s + NTY];
    mut expr[res] = 0;
    if[want != 0] {
        op set[res] = slot[want];
    };
    expr[lx] = label[];
    // a dense match on constants dispatches through a jump table
    expr[plan] = match_plan[s, st];
    mut expr[alab] = 0;
    mut expr[lnone] = 0;
    mut expr[ai] = 0;
    if[plan != 0] {
        expr[tn] = G_mt_n;
        expr[tmin] = G_mt_min;
        mut expr[narm] = 0;
        mut expr[a0] = qword[s + NB];
        limit[][a0 != 0][] {
            op set[narm] += 1;
            op set[a0] = qword[a0 + NNEXT];
        };
        op set[alab] = fe_alloc[narm * 8];
        expr[ld0] = label[];
        mut expr[ldef] = ld0;
        op set[a0] = qword[s + NB];
        mut expr[ak] = 0;
        limit[][a0 != 0][] {
            expr[al] = label[];
            op set[qword[alab + ak * 8]] = al;
            if[mt_default_pat[qword[a0 + NA]] == 1 && ldef == ld0] {
                op set[ldef] = al;
            };
            op set[ak] += 1;
            op set[a0] = qword[a0 + NNEXT];
        };
        if[ldef == ld0] {
            // no catch-all arm: the default edge reaches the halt below
            op set[lnone] = ld0;
        };
        // the index: the value widened to 64 bits, less the lowest value
        mut expr[wide] = sv;
        if[qword[st] == TY_CHAR] {
            op set[wide] = iconv["zext", st, sv, ty_i64[]];
        } elif[ty_bits[st] < 64] {
            if[ty_signed[st] == 1] {
                op set[wide] = iconv["sext", st, sv, ty_i64[]];
            } else {
                op set[wide] = iconv["zext", st, sv, ty_i64[]];
            };
        };
        expr[idx] = i2["sub", ty_i64[], wide, imm[ty_i64[], tmin]];
        eval jump_table[idx, ldef, plan, tn, alab];
    };
    mut expr[arm] = qword[s + NB];
    limit[][arm != 0][] {
        expr[pat] = qword[arm + NA];
        mut expr[lthen] = 0;
        mut expr[lnext] = 0;
        if[plan != 0] {
            op set[lthen] = qword[alab + ai * 8];
            op set[ai] += 1;
        } else {
            op set[lthen] = label[];
            op set[lnext] = label[];
            eval gen_pattern_test[pat, st, sv, lthen, lnext];
        };
        eval place_label[lthen];
        if[qword[pat] == N_IDENT && (qword[pat + NFLAGS] & F_RAW) != 0] {
            // a binding pattern
            expr[bs] = qword[pat + NE];
            eval declare_local[bs];
            eval istore[st, sv, sym_slot[bs]];
        };
        if[qword[arm + NB] != 0] {
            expr[g] = gen_expr[qword[arm + NB]];
            expr[lg] = label[];
            eval jnz[g, lg, lnext];
            eval place_label[lg];
        };
        expr[body] = qword[arm + NC];
        expr[bk] = qword[body];
        if[bk == N_BLOCK] {
            eval gen_block[body];
        } elif[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_GUARD || bk == N_HALT || bk == N_OPSTMT || bk == N_EVAL] {
            eval gen_stmt[body];
        } elif[want != 0] {
            if[ty_is_agg[want] == 1] {
                eval gen_copy[res, gen_expr[body], want];
            } else {
                eval istore[want, gen_value_as[body, want], res];
            };
        } else {
            eval gen_expr[body];
        };
        eval jmp[lx];
        if[plan == 0] {
            eval place_label[lnext];
        };
        op set[arm] = qword[arm + NNEXT];
    };
    // no arm matched (sema demands a _ arm for non-bool scrutinees)
    if[plan != 0 && lnone != 0] {
        // the table's default when no arm is a catch-all
        eval place_label[lnone];
    };
    eval call_void0["__sigma_halt"];
    eval ln[];
    eval e["halt\n"];
    op set[G_term] = 1;
    eval place_label[lx];
    if[want != 0] {
        if[ty_is_agg[want] == 1] {
            return res;
        };
        return iload[want, res];
    };
    return 0 - 1;
}

// jump to yes when the pattern matches the scrutinee value sv, else no
declare func[gen_pattern_test(pat[ptr], st[ptr], sv[int], yes[int], no[int])] return[void] {
    expr[pk] = qword[pat];
    if[pk == N_WILD || (pk == N_IDENT && (qword[pat + NFLAGS] & F_RAW) != 0)] {
        eval jmp[yes];
        return;
    };
    if[pk == N_RANGE] {
        mut expr[ok] = 0;
        mut expr[lo_cmp] = "csge";
        mut expr[hi_cmp] = "csle";
        if[ty_signed[st] == 0 || qword[st] == TY_CHAR] {
            op set[lo_cmp] = "cuge";
            op set[hi_cmp] = "cule";
        };
        expr[lmid] = label[];
        if[qword[pat + NA] != 0] {
            expr[lo] = gen_value_as[qword[pat + NA], st];
            expr[c1] = i2[lo_cmp, st, sv, lo];
            eval jnz[c1, lmid, no];
        } else {
            eval jmp[lmid];
        };
        eval place_label[lmid];
        if[qword[pat + NB] != 0] {
            expr[hi] = gen_value_as[qword[pat + NB], st];
            expr[c2] = i2[hi_cmp, st, sv, hi];
            eval jnz[c2, yes, no];
        } else {
            eval jmp[yes];
        };
        return;
    };
    if[pk == N_TYPEUNION] {
        mut expr[alt] = qword[pat + NA];
        limit[][alt != 0][] {
            expr[lnext] = label[];
            eval gen_pattern_test[alt, st, sv, yes, lnext];
            eval place_label[lnext];
            op set[alt] = qword[alt + NNEXT];
        };
        eval jmp[no];
        return;
    };
    expr[pv] = gen_value_as[pat, st];
    if[qword[st] == TY_STR || qword[st] == TY_SLICE] {
        // a str pattern: the bytes compare (book 10.9)
        eval jnz[gen_str_eq[sv, pv], yes, no];
        return;
    };
    expr[c] = i2["ceq", st, sv, pv];
    eval jnz[c, yes, no];
}

// memcmp order of two str values: -1, 0, 1 (an i64)
declare func[gen_str_cmp(a[int], b[int])] return[int] {
    expr[ap] = iload[ty_rawptr[], ifield[ty_str[], a, 0]];
    expr[al] = iload[ty_i64[], ifield[ty_str[], a, 1]];
    expr[bp] = iload[ty_rawptr[], ifield[ty_str[], b, 0]];
    expr[bl] = iload[ty_i64[], ifield[ty_str[], b, 1]];
    expr[ap8] = tmp[];
    expr[bp8] = tmp[];
    eval ln[];
    eval ev[ap8];
    eval e[" = bitcast ptr(void) "];
    eval ev[ap];
    eval e[" to ptr(u8)\n"];
    eval ln[];
    eval ev[bp8];
    eval e[" = bitcast ptr(void) "];
    eval ev[bp];
    eval e[" to ptr(u8)\n"];
    expr[r] = tmp[];
    eval ln[];
    eval ev[r];
    eval e[" = call i64 @__sigma_str_cmp(ptr(u8) "];
    eval ev[ap8];
    eval e[", i64 "];
    eval ev[al];
    eval e[", ptr(u8) "];
    eval ev[bp8];
    eval e[", i64 "];
    eval ev[bl];
    eval e[")\n"];
    return r;
}

// two str values have the same bytes: an i1
declare func[gen_str_eq(a[int], b[int])] return[int] {
    expr[ap] = iload[ty_rawptr[], ifield[ty_str[], a, 0]];
    expr[al] = iload[ty_i64[], ifield[ty_str[], a, 1]];
    expr[bp] = iload[ty_rawptr[], ifield[ty_str[], b, 0]];
    expr[bl] = iload[ty_i64[], ifield[ty_str[], b, 1]];
    expr[ap8] = tmp[];
    expr[bp8] = tmp[];
    eval ln[];
    eval ev[ap8];
    eval e[" = bitcast ptr(void) "];
    eval ev[ap];
    eval e[" to ptr(u8)\n"];
    eval ln[];
    eval ev[bp8];
    eval e[" = bitcast ptr(void) "];
    eval ev[bp];
    eval e[" to ptr(u8)\n"];
    expr[r] = tmp[];
    eval ln[];
    eval ev[r];
    eval e[" = call i64 @__sigma_str_eq(ptr(u8) "];
    eval ev[ap8];
    eval e[", i64 "];
    eval ev[al];
    eval e[", ptr(u8) "];
    eval ev[bp8];
    eval e[", i64 "];
    eval ev[bl];
    eval e[")\n"];
    return i2["cne", ty_i64[], r, imm[ty_i64[], 0]];
}

// ── expressions ─────────────────────────────────────────────────────────

// the value of n converted to type t (implicit widening, book 3/7.1)
declare func[gen_value_as(n[ptr], t[ptr])] return[int] {
    if[t != 0 && qword[t] == TY_ANY && qword[n + NTY] != 0 && qword[qword[n + NTY]] != TY_ANY] {
        // an any points at the value's own storage (book 5.3)
        return make_any[gen_addr[n], qword[n + NTY]];
    };
    expr[h] = gen_expr[n];
    return coerce[h, qword[n + NTY], t];
}

declare func[coerce(h[int], src_t[ptr], dst_t[ptr])] return[int] {
    if[src_t == dst_t || dst_t == 0 || src_t == 0] {
        return h;
    };
    expr[fk] = qword[src_t];
    expr[tk] = qword[dst_t];
    if[fk == TY_INT && tk == TY_INT && qword[src_t + TA] < qword[dst_t + TA]] {
        if[qword[src_t + TB] == 1] {
            return iconv["sext", src_t, h, dst_t];
        };
        return iconv["zext", src_t, h, dst_t];
    };
    if[fk == TY_F32 && tk == TY_F64] {
        return iconv["fext", src_t, h, dst_t];
    };
    if[(fk == TY_PTR || fk == TY_RAWPTR) && (tk == TY_PTR || tk == TY_RAWPTR)] {
        // Explicit pointer `as` conversions are sigIL bitcasts. Exact
        // pointee typing is otherwise preserved by the operand checker.
        return iconv["bitcast", src_t, h, dst_t];
    };
    if[fk == TY_INT && (tk == TY_F64 || tk == TY_F32)] {
        if[qword[src_t + TB] == 1] {
            return iconv["sitofp", src_t, h, dst_t];
        };
        return iconv["uitofp", src_t, h, dst_t];
    };
    if[fk == TY_CSTR && tk == TY_STR] {
        // a cstr into a str: measure it (book 8.3)
        return gen_cstr_to_str[h];
    };
    if[tk == TY_SLICE && fk == TY_ARRAY] {
        // array[T, N] viewed as slice[T]: { addr, N }
        expr[sv] = slot[ty_str[]];
        eval istore[ty_rawptr[], h, ifield[ty_str[], sv, 0]];
        eval istore[ty_i64[], imm[ty_i64[], qword[src_t + TB]], ifield[ty_str[], sv, 1]];
        return sv;
    };
    if[tk == TY_SLICE && fk == TY_STR] {
        return h;
    };
    if[fk == TY_SLICE && (tk == TY_PTR || tk == TY_RAWPTR)] {
        return iload[ty_rawptr[], ifield[ty_str[], h, 0]];
    };
    if[tk == TY_UNION && fk == TY_UNION] {
        return union_convert[h, src_t, dst_t];
    };
    if[tk == TY_ANY && fk != TY_ANY] {
        if[ty_is_agg[src_t] == 1] {
            return make_any[h, src_t];
        };
        expr[asl] = slot[src_t];
        eval istore[src_t, h, asl];
        return make_any[asl, src_t];
    };
    if[tk == TY_UNION] {
        // a variant's value: tag it (book 12.4)
        expr[v] = union_find_type[dst_t, src_t];
        if[v == 0] {
            return h;
        };
        expr[sl] = slot[dst_t];
        eval union_set_tag[sl, dst_t, qword[v + VIDX]];
        if[qword[v + VPAY] != 0 && qword[qword[v + VPAY]] != TY_NULL] {
            eval union_store_payload[sl, dst_t, coerce[h, src_t, qword[v + VPAY]], qword[v + VPAY]];
        };
        return sl;
    };
    return h;
}

declare func[gen_cstr_to_str(h[int])] return[int] {
    expr[s] = slot[ty_str[]];
    expr[ctr] = slot[ty_i64[]];
    eval istore[ty_i64[], imm[ty_i64[], 0], ctr];
    expr[lh] = label[];
    expr[lb] = label[];
    expr[lx] = label[];
    eval place_label[lh];
    expr[iv] = iload[ty_i64[], ctr];
    expr[q] = ioffset[h, iv];
    expr[ch] = iload[ty_u8[], q];
    expr[z] = i2["ceq", ty_u8[], ch, imm[ty_u8[], 0]];
    eval jnz[z, lx, lb];
    eval place_label[lb];
    eval istore[ty_i64[], i2["add", ty_i64[], iv, imm[ty_i64[], 1]], ctr];
    eval jmp[lh];
    eval place_label[lx];
    expr[n] = iload[ty_i64[], ctr];
    eval istore[ty_rawptr[], h, ifield[ty_str[], s, 0]];
    eval istore[ty_i64[], n, ifield[ty_str[], s, 1]];
    return s;
}

// a literal (or a fold of literals) of type t
declare func[gen_literal(n[ptr], t[ptr])] return[int] {
    if[qword[n] == N_INT && lit_is_wide[qword[n + NA], qword[n + NB]] == 1] {
        // wider than 64 bits: sigil reads the literal exactly
        expr[b] = buf_new[64];
        mut expr[k] = 0;
        limit[][k < qword[n + NB]][k += 1] {
            if[deref[qword[n + NA] + k] != 95] {
                eval buf_byte[b, deref[qword[n + NA] + k]];
            };
        };
        return imm_text[t, buf_data[b], buf_len[b]];
    };
    if[eval_const[n] == 1] {
        return imm[t, sema_const_value[]];
    };
    return imm[t, 0];
}

declare func[gen_expr(n[ptr])] return[int] {
    expr[k] = qword[n];
    expr[t] = qword[n + NTY];
    if[k == N_INT || k == N_CHAR || k == N_BYTE || k == N_BOOL] {
        if[ty_is_float[t] == 1] {
            // an integer literal in a float slot: n.0
            expr[fb] = buf_new[32];
            eval buf_int[fb, lit_int_value[qword[n + NA], qword[n + NB]]];
            eval buf_cstr[fb, ".0"];
            return imm_text[t, buf_data[fb], buf_len[fb]];
        };
        return gen_literal[n, t];
    };
    if[k == N_FLOAT] {
        expr[b] = buf_new[32];
        mut expr[i] = 0;
        limit[][i < qword[n + NB]][i += 1] {
            if[deref[qword[n + NA] + i] != 95] {
                eval buf_byte[b, deref[qword[n + NA] + i]];
            };
        };
        return imm_text[t, buf_data[b], buf_len[b]];
    };
    if[k == N_NULL] {
        return imm[t, 0];
    };
    if[k == N_STR] {
        return gen_string[n, t];
    };
    if[k == N_ARRAYLIT] {
        // each element stored in place
        expr[al] = slot[t];
        expr[aet] = qword[t + TA];
        mut expr[ai] = 0;
        mut expr[ax] = qword[n + NA];
        limit[][ax != 0][] {
            eval store_payload[ielem[t, al, imm[ty_i64[], ai]], gen_value_as[ax, aet], aet];
            op set[ai] += 1;
            op set[ax] = qword[ax + NNEXT];
        };
        return al;
    };
    if[k == N_IDENT] {
        if[qword[n + NF] == AK_VARIANT] {
            return gen_variant[n, qword[n + NE], t, 0];
        };
        return gen_ident[n];
    };
    if[k == N_MEMBER] {
        return gen_member[n];
    };
    if[k == N_APPLY] {
        return gen_apply[n];
    };
    if[k == N_UNARY] {
        if[is_literal_tree[n] == 1 && eval_const[n] == 1 && ty_is_int[t] == 1 && ty_bits[t] <= 64] {
            return imm[t, sema_const_value[]];
        };
        return gen_unary[n];
    };
    if[k == N_BINARY] {
        if[is_literal_tree[n] == 1 && eval_const[n] == 1 && ty_is_int[t] == 1 && ty_bits[t] <= 64] {
            return imm[t, sema_const_value[]];
        };
        return gen_binary[n];
    };
    if[k == N_AS] {
        return gen_as[n];
    };
    if[k == N_EVALEXPR] {
        return gen_expr[qword[n + NA]];
    };
    if[k == N_ADDR] {
        return gen_addr[qword[n + NA]];
    };
    if[k == N_DEREF] {
        expr[p] = union_typed_addr[gen_expr[qword[n + NA]], t];
        if[ty_is_agg[t] == 1] {
            return p;
        };
        return iload[t, p];
    };
    if[k == N_CLOSURE] {
        return gen_closure_value[n];
    };
    if[k == N_MATCH] {
        mut expr[w] = t;
        if[qword[t] == TY_VOID] {
            op set[w] = 0;
        };
        return gen_match[n, w];
    };
    if[k == N_IF] {
        eval gen_if[n];
        return 0 - 1;
    };
    if[k == N_TRY] {
        return gen_try[n];
    };
    if[k == N_CATCH] {
        return gen_catch[n];
    };
    return imm[ty_i64[], 0];
}

// a string literal: its bytes in .data; a str is { data, len } in a slot
declare func[gen_string(n[ptr], t[ptr])] return[int] {
    op set[G_nstr] += 1;
    expr[id] = G_nstr;
    expr[bytes] = buf_new[64];
    eval decode_string[n, bytes];
    eval buf_cstr[G_data, "data @s."];
    eval buf_cstr[G_data, G_dpfx];
    eval buf_int[G_data, id];
    eval buf_cstr[G_data, " = { "];
    mut expr[i] = 0;
    limit[][i < buf_len[bytes]][i += 1] {
        eval buf_cstr[G_data, "b "];
        eval buf_int[G_data, deref[buf_data[bytes] + i]];
        eval buf_cstr[G_data, ", "];
    };
    eval buf_cstr[G_data, "b 0 }\n"];
    expr[nb] = buf_new[16];
    eval buf_cstr[nb, "s."];
    eval buf_cstr[nb, G_dpfx];
    eval buf_int[nb, id];
    expr[p] = iaddr[buf_cstr_copy[nb]];
    if[qword[t] == TY_CSTR] {
        return p;
    };
    expr[s] = slot[ty_str[]];
    eval istore[ty_rawptr[], p, ifield[ty_str[], s, 0]];
    eval istore[ty_i64[], imm[ty_i64[], buf_len[bytes]], ifield[ty_str[], s, 1]];
    return s;
}

// the bytes of a string literal, escapes decoded (book 4.5)
declare func[decode_string(n[ptr], out[ptr])] return[void] {
    expr[p] = qword[n + NA];
    expr[len] = qword[n + NB];
    mut expr[raw] = 0;
    mut expr[i] = 1;
    mut expr[end] = len - 1;
    if[deref[p] == 114] {
        op set[raw] = 1;
        op set[i] = 2;
    };
    if[len - i >= 6 && deref[p + i] == 34 && deref[p + i + 1] == 34 && deref[p + i + 2] == 34] {
        op set[i] += 2;
        op set[end] = len - 3;
    };
    limit[][i < end][] {
        expr[c] = deref[p + i];
        if[raw == 0 && c == 92 && i + 1 < end] {
            expr[x] = deref[p + i + 1];
            if[x == 110] {
                eval buf_byte[out, 10];
            } elif[x == 116] {
                eval buf_byte[out, 9];
            } elif[x == 114] {
                eval buf_byte[out, 13];
            } elif[x == 48] {
                eval buf_byte[out, 0];
            } elif[x == 120 && i + 3 < end] {
                eval buf_byte[out, hex_val[deref[p + i + 2]] * 16 + hex_val[deref[p + i + 3]]];
                op set[i] += 2;
            } else {
                eval buf_byte[out, x];
            };
            op set[i] += 2;
        } elif[raw == 1 && c == 34 && i + 1 < end && deref[p + i + 1] == 34] {
            eval buf_byte[out, 34];
            op set[i] += 2;
        } else {
            eval buf_byte[out, c];
            op set[i] += 1;
        };
    };
}

declare func[gen_ident(n[ptr])] return[int] {
    expr[s] = qword[n + NE];
    expr[t] = qword[n + NTY];
    if[s == 0] {
        return imm[ty_i64[], 0];
    };
    expr[sk] = qword[s];
    if[sk == SK_CONST] {
        if[qword[s + SKNOWN] == 1] {
            return imm[t, qword[s + SVAL]];
        };
        // a non-integer constant: its initializer
        return gen_value_as[qword[qword[s + SDECL] + ND], t];
    };
    if[(qword[s + SFLAGS] & SF_CAPTURE) != 0] {
        expr[ca] = capture_addr[s];
        if[ty_is_agg[t] == 1] {
            return ca;
        };
        return iload[t, ca];
    };
    if[sk == SK_LOCAL || sk == SK_PARAM] {
        expr[sl] = sym_slot[s];
        if[ty_is_agg[t] == 1] {
            return sl;
        };
        return iload[t, sl];
    };
    if[sk == SK_GLOBAL] {
        expr[a] = iaddr[global_sym[s]];
        if[ty_is_agg[t] == 1] {
            return a;
        };
        return iload[t, a];
    };
    if[sk == SK_FUNC] {
        return iaddr[func_sym[qword[s + SDECL], 0]];
    };
    return imm[ty_i64[], 0];
}

// the address of a place
declare func[gen_addr(n[ptr])] return[int] {
    expr[k] = qword[n];
    if[k == N_IDENT && qword[n + NE] != 0 && qword[qword[n + NE]] == SK_CONST] {
        // a constant has no storage: its value, materialized in a slot
        expr[ct] = qword[n + NTY];
        expr[cv] = gen_ident[n];
        if[ty_is_agg[ct] == 1] {
            return cv;
        };
        expr[csl] = slot[ct];
        eval istore[ct, cv, csl];
        return csl;
    };
    if[k == N_IDENT] {
        expr[s] = qword[n + NE];
        if[qword[s] == SK_GLOBAL] {
            return iaddr[global_sym[s]];
        };
        if[(qword[s + SFLAGS] & SF_CAPTURE) != 0] {
            return capture_addr[s];
        };
        return sym_slot[s];
    };
    if[k == N_MEMBER && qword[n + NF] == AK_MODREF] {
        return iaddr[global_sym[qword[n + NE]]];
    };
    if[k == N_MEMBER] {
        return gen_field_addr[n];
    };
    if[k == N_APPLY && qword[n + NF] == AK_INDEX] {
        return gen_index_addr[n];
    };
    if[k == N_DEREF] {
        return union_typed_addr[gen_expr[qword[n + NA]], qword[n + NTY]];
    };
    // an rvalue (a call, a computed aggregate): materialize it in a slot
    expr[t] = qword[n + NTY];
    expr[v] = gen_expr[n];
    if[ty_is_agg[t] == 1] {
        return v;
    };
    expr[sl] = slot[t];
    eval istore[t, v, sl];
    return sl;
}

// the address of the object an inst.field expression names
declare func[gen_field_base(n[ptr])] return[int] {
    expr[obj] = qword[n + NA];
    expr[ot] = qword[obj + NTY];
    if[qword[ot] == TY_PTR] {
        return gen_expr[obj];
    };
    return gen_addr[obj];
}

// a bitfield field's value: the backing integer shifted and masked
// (book 5.2)
declare func[bf_get_addr(at[int], t[ptr], f[ptr])] return[int] {
    mut expr[total] = qword[t + TA];
    if[total < 1] {
        op set[total] = 8;
    };
    expr[bt] = ty_int[total, 0];
    expr[width] = bitfield_field_bits[qword[f + STYPE]];
    expr[off] = qword[f + SID];
    expr[ft] = qword[f + STYPE];
    expr[raw] = iload[bt, at];
    mut expr[w] = raw;
    if[total < 64] {
        op set[w] = iconv["zext", bt, raw, ty_u64[]];
    };
    if[off > 0] {
        op set[w] = i2["shr", ty_u64[], w, imm[ty_u64[], off]];
    };
    if[width < 64] {
        op set[w] = i2["and", ty_u64[], w, imm[ty_u64[], (1 << width) - 1]];
    };
    return iconv["trunc", ty_u64[], w, ft];
}

// assign v to a bitfield field at base, leaving the other bits alone
declare func[bf_set_addr(at[int], t[ptr], f[ptr], v[int])] return[void] {
    mut expr[total] = qword[t + TA];
    if[total < 1] {
        op set[total] = 8;
    };
    expr[bt] = ty_int[total, 0];
    expr[width] = bitfield_field_bits[qword[f + STYPE]];
    expr[off] = qword[f + SID];
    expr[ft] = qword[f + STYPE];
    expr[raw] = iload[bt, at];
    mut expr[w] = raw;
    if[total < 64] {
        op set[w] = iconv["zext", bt, raw, ty_u64[]];
    };
    mut expr[m] = imm[ty_u64[], 0 - 1];
    if[width < 64] {
        op set[m] = imm[ty_u64[], (1 << width) - 1];
    };
    mut expr[sm] = m;
    if[off > 0] {
        op set[sm] = i2["shl", ty_u64[], m, imm[ty_u64[], off]];
    };
    // clear the field, then place the low `width` bits of v
    op set[w] = i2["and", ty_u64[], w, i2["xor", ty_u64[], imm[ty_u64[], 0 - 1], sm]];
    expr[ut] = ty_int[width, 0];
    expr[v0] = iconv["trunc", ft, v, ut];
    mut expr[v1] = iconv["zext", ut, v0, ty_u64[]];
    if[off > 0] {
        op set[v1] = i2["shl", ty_u64[], v1, imm[ty_u64[], off]];
    };
    op set[w] = i2["or", ty_u64[], w, v1];
    eval istore[bt, iconv["trunc", ty_u64[], w, bt], at];
}

// the value of inst.field for a bitfield store
declare func[gen_bitfield_field(n[ptr])] return[int] {
    expr[f] = qword[n + NE];
    expr[t] = qword[f + SOWNER];
    return bf_get_addr[gen_field_base[n], qword[t + NTY], f];
}

// the address of inst.field
declare func[gen_field_addr(n[ptr])] return[int] {
    expr[f] = qword[n + NE];
    if[f == 0] {
        // str.data: field 0 of the fat pointer
        return ifield[ty_str[], gen_expr[qword[n + NA]], 0];
    };
    expr[obj] = qword[n + NA];
    expr[ot] = qword[obj + NTY];
    mut expr[base_a] = 0;
    mut expr[st] = ot;
    if[qword[ot] == TY_PTR] {
        op set[base_a] = gen_expr[obj];
        op set[st] = qword[ot + TA];
    } else {
        op set[base_a] = gen_addr[obj];
    };
    return ifield[st, base_a, qword[f + SAUX]];
}

declare func[gen_member(n[ptr])] return[int] {
    expr[ak] = qword[n + NF];
    expr[t] = qword[n + NTY];
    if[ak == AK_VARIANT] {
        return gen_variant[n, qword[n + NE], t, 0];
    };
    if[ak == AK_TAG] {
        return union_tag[gen_expr[qword[n + NA]], qword[qword[n + NA] + NTY]];
    };
    if[ak == AK_FIELD] {
        expr[f] = qword[n + NE];
        if[f != 0 && is_bitfield_store[qword[f + SOWNER]] == 1] {
            // a bitfield: extract its bits instead of loading a byte
            return gen_bitfield_field[n];
        };
        expr[a] = gen_field_addr[n];
        if[ty_is_agg[t] == 1] {
            return a;
        };
        return iload[t, a];
    };
    if[ak == AK_CONSTREF] {
        expr[s] = qword[n + NE];
        if[qword[s + SKNOWN] == 1] {
            return imm[t, qword[s + SVAL]];
        };
        return gen_value_as[qword[qword[s + SDECL] + ND], t];
    };
    if[ak == AK_LEN] {
        expr[obj] = qword[n + NA];
        expr[ot] = qword[obj + NTY];
        if[qword[ot] == TY_ARRAY] {
            return imm[t, qword[ot + TB]];
        };
        expr[sa] = gen_expr[obj];
        return iload[ty_i64[], ifield[ty_str[], sa, 1]];
    };
    if[ak == AK_FUNCREF] {
        expr[s] = qword[n + NE];
        return iaddr[func_sym[qword[s + SDECL], qword[s + SOWNER]]];
    };
    if[ak == AK_MODREF] {
        // module.member: the member's value, as an identifier would give it
        expr[ms] = qword[n + NE];
        expr[mk] = qword[ms];
        if[mk == SK_CONST] {
            if[qword[ms + SKNOWN] == 1] {
                return imm[t, qword[ms + SVAL]];
            };
            return gen_value_as[qword[qword[ms + SDECL] + ND], t];
        };
        if[mk == SK_GLOBAL] {
            expr[ga] = iaddr[global_sym[ms]];
            if[ty_is_agg[t] == 1] {
                return ga;
            };
            return iload[t, ga];
        };
        if[mk == SK_FUNC] {
            return iaddr[func_sym[qword[ms + SDECL], 0]];
        };
    };
    return imm[ty_i64[], 0];
}

// the address of a[i], bounds-checked against an array's length or a
// str's len (R001); a pointer is indexed without a check
declare func[gen_index_addr(n[ptr])] return[int] {
    expr[base_n] = qword[n + NA];
    expr[bt] = qword[base_n + NTY];
    expr[idx_n] = qword[n + NB];
    expr[it] = qword[idx_n + NTY];
    expr[iv0] = gen_expr[idx_n];
    mut expr[iv] = iv0;
    if[qword[it] == TY_INT && qword[it + TA] != 64] {
        if[qword[it + TA] > 64] {
            op set[iv] = iconv["trunc", it, iv0, ty_i64[]];
        } elif[qword[it + TB] == 1] {
            op set[iv] = iconv["sext", it, iv0, ty_i64[]];
        } else {
            op set[iv] = iconv["zext", it, iv0, ty_i64[]];
        };
    };
    expr[bk] = qword[bt];
    mut expr[want_chk] = 1;
    if[(qword[n + NFLAGS] & F_NOCHECK) != 0 || opt_on[OPT_NO_BOUNDS] == 1 || (G_curfn != 0 && (qword[G_curfn + NFLAGS] & F_UNCHECKED) != 0)] {
        // proven, #[unchecked], or -C bounds-check=off (book 27.5.1)
        op set[want_chk] = 0;
    };
    if[bk == TY_ARRAY && eval_const[idx_n] == 1 && sema_const_value[] >= 0 && sema_const_value[] < qword[bt + TB]] {
        op set[want_chk] = 0;
    };
    if[bk == TY_ARRAY] {
        expr[base_a] = gen_addr[base_n];
        if[want_chk == 1] {
            expr[bad] = i2["cuge", ty_i64[], iv, imm[ty_i64[], qword[bt + TB]]];
            eval check_trap[bad, "__panic_bounds"];
        };
        return ielem[bt, base_a, iv];
    };
    if[bk == TY_STR || bk == TY_SLICE] {
        expr[sa] = gen_expr[base_n];
        expr[len] = iload[ty_i64[], ifield[ty_str[], sa, 1]];
        if[want_chk == 1] {
            expr[bad] = i2["cuge", ty_i64[], iv, len];
            eval check_trap[bad, "__panic_bounds"];
        };
        expr[data] = iload[ty_rawptr[], ifield[ty_str[], sa, 0]];
        if[bk == TY_SLICE] {
            expr[esz] = ty_size[qword[bt + TA]];
            return union_typed_addr[ioffset[data, i2["mul", ty_i64[], iv, imm[ty_i64[], esz]]], qword[bt + TA]];
        };
        return ioffset[data, iv];
    };
    // ptr[T] / cstr: base + i * sizeof(T)
    expr[p] = gen_expr[base_n];
    mut expr[esz] = 1;
    if[bk == TY_PTR] {
        op set[esz] = ty_size[qword[bt + TA]];
    };
    expr[bytes] = i2["mul", ty_i64[], iv, imm[ty_i64[], esz]];
    if[bk == TY_PTR] {
        return union_typed_addr[ioffset[p, bytes], qword[bt + TA]];
    };
    return ioffset[p, bytes];
}

declare func[gen_apply(n[ptr])] return[int] {
    expr[ak] = qword[n + NF];
    expr[t] = qword[n + NTY];
    if[ak == AK_SLICE] {
        return gen_slicing[n];
    };
    if[ak == AK_TAKE || ak == AK_SWAP] {
        return gen_take_swap[n, ak];
    };
    if[ak == AK_MATH] {
        return gen_math_builtin[n];
    };
    if[ak == AK_VLOAD || ak == AK_VSTORE] {
        expr[va] = qword[n + NB];
        expr[vpt] = ty_default[qword[va + NTY]];
        expr[vet] = qword[vpt + TA];
        expr[vaddr] = gen_value_as[va, vpt];
        if[ak == AK_VLOAD] {
            return ivload[vet, vaddr];
        };
        eval ivstore[vet, gen_value_as[qword[va + NNEXT], vet], vaddr];
        return 0;
    };
    if[ak == AK_BITCAST] {
        // bitcast[v, T] (book 7.9): the same bits as T
        expr[ba] = qword[n + NB];
        expr[bst] = ty_default[qword[ba + NTY]];
        return iconv["bitcast", bst, gen_value_as[ba, bst], qword[n + NE]];
    };
    if[ak == AK_VIEW] {
        // view[p, n] (book 3.3.5): { p, n }
        expr[va] = qword[n + NB];
        expr[vp] = gen_expr[va];
        expr[vn] = gen_value_as[qword[va + NNEXT], ty_i64[]];
        expr[vs] = slot[ty_str[]];
        eval istore[ty_rawptr[], vp, ifield[ty_str[], vs, 0]];
        eval istore[ty_i64[], vn, ifield[ty_str[], vs, 1]];
        return vs;
    };
    if[ak == AK_RTCALL] {
        // a runtime refinement helper: i64 0 / 1
        expr[ra] = qword[n + NB];
        if[qword[n + NE] == 5] {
            // __sigma_mkstr[p, n] -> { p, n }
            expr[mp] = gen_value_as[ra, ty_rawptr[]];
            expr[ml] = gen_value_as[qword[ra + NNEXT], ty_i64[]];
            expr[ms] = slot[ty_str[]];
            eval istore[ty_rawptr[], mp, ifield[ty_str[], ms, 0]];
            eval istore[ty_i64[], ml, ifield[ty_str[], ms, 1]];
            return ms;
        };
        expr[rd] = tmp[];
        if[qword[n + NE] == 1] {
            expr[iv] = gen_value_as[ra, ty_i64[]];
            eval ln[];
            eval ev[rd];
            eval e[" = call i64 @__sigma_is_prime(i64 "];
            eval ev[iv];
            eval e[")\n"];
        } else {
            expr[sv] = gen_value_as[ra, ty_str[]];
            expr[dp] = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
            expr[dl] = iload[ty_i64[], ifield[ty_str[], sv, 1]];
            expr[dp8] = tmp[];
            eval ln[];
            eval ev[dp8];
            eval e[" = bitcast ptr(void) "];
            eval ev[dp];
            eval e[" to ptr(u8)\n"];
            eval ln[];
            eval ev[rd];
            if[qword[n + NE] == 2] {
                eval e[" = call i64 @__sigma_is_ascii(ptr(u8) "];
            } elif[qword[n + NE] == 3] {
                eval e[" = call i64 @__sigma_is_utf8(ptr(u8) "];
            } else {
                eval e[" = call i64 @__sigma_is_printable(ptr(u8) "];
            };
            eval ev[dp8];
            eval e[", i64 "];
            eval ev[dl];
            eval e[")\n"];
        };
        return i2["cne", ty_i64[], rd, imm[ty_i64[], 0]];
    };
    if[ak == AK_OLD] {
        return payload_value[sym_slot[qword[n + NE]], t];
    };
    if[ak == AK_LEN] {
        // len[x]
        expr[lo] = qword[n + NA];
        expr[lot] = qword[lo + NTY];
        if[qword[lot] == TY_ARRAY] {
            return imm[t, qword[lot + TB]];
        };
        return iload[ty_i64[], ifield[ty_str[], gen_expr[lo], 1]];
    };
    if[ak == AK_INDEX] {
        expr[a] = gen_index_addr[n];
        if[ty_is_agg[t] == 1] {
            return a;
        };
        return iload[t, a];
    };
    if[ak == AK_OUT] {
        eval gen_out[qword[n + NB]];
        return 0 - 1;
    };
    if[ak == AK_PRINT] {
        // io.print[a, b, ...]: io.out for each argument, in order
        mut expr[pa] = qword[n + NB];
        limit[][pa != 0][] {
            eval gen_out[pa];
            op set[pa] = qword[pa + NNEXT];
        };
        return 0 - 1;
    };
    if[ak == AK_IN] {
        return i2["cne", ty_i64[], gen_in_one[qword[n + NB]], imm[ty_i64[], 0]];
    };
    if[ak == AK_SCAN] {
        // io.scan[p, q, ...]: io.in for each place; true when every one was read
        mut expr[sa] = qword[n + NB];
        mut expr[all] = imm[ty_i64[], 1];
        limit[][sa != 0][] {
            expr[okv] = gen_in_one[sa];
            op set[all] = i2["and", ty_i64[], all, okv];
            op set[sa] = qword[sa + NNEXT];
        };
        return i2["cne", ty_i64[], all, imm[ty_i64[], 0]];
    };
    if[ak == AK_PANIC] {
        // panic[msg]: the message on stderr, exit R012
        expr[pa] = qword[n + NB];
        if[pa != 0] {
            expr[sv] = gen_expr[pa];
            expr[d0] = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
            expr[l0] = iload[ty_i64[], ifield[ty_str[], sv, 1]];
            expr[d08] = tmp[];
            eval ln[];
            eval ev[d08];
            eval e[" = bitcast ptr(void) "];
            eval ev[d0];
            eval e[" to ptr(u8)\n"];
            eval ln[];
            eval e["call void @__sigma_panic(ptr(u8) "];
            eval ev[d08];
            eval e[", i64 "];
            eval ev[l0];
            eval e[", i64 12)\n"];
        } else {
            eval call_void0["__sigma_panic_explicit"];
        };
        eval ln[];
        eval e["halt\n"];
        op set[G_term] = 1;
        return 0 - 1;
    };
    if[ak == AK_SIZEOF] {
        return imm[t, ty_size[qword[n + NE]]];
    };
    if[ak == AK_INSTANCE] {
        return gen_instance[n];
    };
    if[ak == AK_CALL] {
        return gen_call[n];
    };
    if[ak == AK_VARIANT] {
        return gen_variant[n, qword[n + NE], t, qword[n + NB]];
    };
    return imm[ty_i64[], 0];
}

// io.in[place]: the runtime reads one token into an i64 (or f64) scratch
// slot and answers 1 when it parsed; the slot's value is narrowed into the
// place. Returns the success flag as a bool-width handle's i64 (1 / 0).
declare func[gen_in_one(p[ptr])] return[int] {
    expr[t] = qword[p + NTY];
    expr[k] = qword[t];
    expr[dst] = gen_addr[p];
    expr[sl] = slot[ty_i64[]];
    expr[r] = tmp[];
    mut expr[fn] = "__sigma_in_i64";
    if[k == TY_BOOL] {
        op set[fn] = "__sigma_in_bool";
    };
    if[k == TY_CHAR] {
        op set[fn] = "__sigma_in_char";
    };
    if[k == TY_F32 || k == TY_F64] {
        op set[fn] = "__sigma_in_f64";
    };
    eval ln[];
    eval ev[r];
    eval e[" = call i64 @"];
    eval e[fn];
    eval e["(ptr(void) "];
    eval ev[sl];
    eval e[")\n"];
    if[k == TY_F64] {
        eval istore[t, iload[ty_f64[], sl], dst];
    } elif[k == TY_F32] {
        eval istore[t, iconv["ftrunc", ty_f64[], iload[ty_f64[], sl], t], dst];
    } else {
        expr[v] = iload[ty_i64[], sl];
        if[k == TY_INT && qword[t + TA] == 64] {
            eval istore[t, v, dst];
        } elif[k == TY_BOOL] {
            eval istore[t, iconv["trunc", ty_i64[], v, t], dst];
        } else {
            eval istore[t, iconv["trunc", ty_i64[], v, t], dst];
        };
    };
    return r;
}

// io.out[x]: one runtime call per printable type
declare func[gen_out(v[ptr])] return[void] {
    expr[t] = qword[v + NTY];
    expr[k] = qword[t];
    expr[h] = gen_expr[v];
    if[k == TY_STR || k == TY_SLICE] {
        expr[data] = iload[ty_rawptr[], ifield[ty_str[], h, 0]];
        expr[len] = iload[ty_i64[], ifield[ty_str[], h, 1]];
        expr[data8] = tmp[];
        eval ln[];
        eval ev[data8];
        eval e[" = bitcast ptr(void) "];
        eval ev[data];
        eval e[" to ptr(u8)\n"];
        eval ln[];
        eval e["call void @__sigma_out_str(ptr(u8) "];
        eval ev[data8];
        eval e[", i64 "];
        eval ev[len];
        eval e[")\n"];
        return;
    };
    if[k == TY_CSTR] {
        eval call_void1["__sigma_out_cstr", ty_cstr[], h];
        return;
    };
    if[k == TY_BOOL] {
        eval call_void1["__sigma_out_bool", ty_i64[], widen_i64[h, t]];
        return;
    };
    if[k == TY_CHAR] {
        eval call_void1["__sigma_out_char", ty_i64[], widen_i64[h, t]];
        return;
    };
    if[k == TY_F32] {
        eval call_void1["__sigma_out_f64", ty_f64[], iconv["fext", t, h, ty_f64[]]];
        return;
    };
    if[k == TY_F64] {
        eval call_void1["__sigma_out_f64", ty_f64[], h];
        return;
    };
    if[k == TY_PTR || k == TY_RAWPTR] {
        eval call_void1["__sigma_out_hex", ty_i64[], h];
        return;
    };
    if[k == TY_INT && qword[t + TA] > 64] {
        eval gen_out_wide[h, t];
        return;
    };
    if[k == TY_STORE && ty_is_complex[t] == 1] {
        eval gen_out_complex[h, t];
        return;
    };
    if[k == TY_INT && qword[t + TB] == 0] {
        eval call_void1["__sigma_out_u64", ty_i64[], widen_i64[h, t]];
        return;
    };
    eval call_void1["__sigma_out_i64", ty_i64[], widen_i64[h, t]];
}

// Store[field = v, ...]: a zeroed slot (field defaults applied), then the
// entries left to right (book 14.3.1)
declare func[gen_instance(n[ptr])] return[int] {
    expr[t] = qword[n + NTY];
    expr[sl] = slot[t];
    eval gen_zero[sl, t];
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        expr[f] = qword[a + NE];
        if[f != 0] {
            expr[ft] = qword[f + STYPE];
            if[is_bitfield_store[qword[t + TC]] == 1] {
                // the field is a bit range of the backing integer
                if[qword[a + ND] == T_EQ] {
                    eval bf_set_addr[sl, t, f, gen_value_as[qword[a + NC], ft]];
                } else {
                    expr[cur] = bf_get_addr[sl, t, f];
                    expr[v] = gen_value_as[qword[a + NC], ft];
                    eval bf_set_addr[sl, t, f, gen_arith[qword[a + ND] - T_ASSIGN_OFS, ft, cur, v]];
                };
            } else {
                expr[fa] = ifield[t, sl, qword[f + SAUX]];
                if[qword[a + ND] == T_EQ] {
                    eval gen_init[fa, ft, qword[a + NC]];
                } else {
                    expr[v] = gen_value_as[qword[a + NC], ft];
                    expr[cur] = iload[ft, fa];
                    eval istore[ft, gen_arith[qword[a + ND] - T_ASSIGN_OFS, ft, cur, v], fa];
                };
            };
        };
        op set[a] = qword[a + NNEXT];
    };
    // invariants hold for the new instance (book 17.6)
    expr[sd] = qword[t + TC];
    if[qword[t] == TY_STORE && sd != 0] {
        mut expr[im] = qword[sd + NC];
        limit[][im != 0][] {
            if[qword[im] == N_OPDECL && range_is[qword[im + NA], qword[im + NB], "__inv"] == 1] {
                eval ln[];
                eval e["call void @"];
                eval e[func_sym[im, sd]];
                eval e["("];
                eval e[param_sig[t]];
                eval e[" "];
                eval ev[sl];
                eval e[")\n"];
            };
            op set[im] = qword[im + NNEXT];
        };
    };
    return sl;
}

// a direct, op, or indirect call
declare func[gen_call(n[ptr])] return[int] {
    expr[callee] = qword[n + NA];
    expr[ct] = qword[callee + NTY];
    expr[rt] = qword[ct + TC];
    expr[params] = qword[ct + TA];
    // the arguments first, left to right (book 11.x); each takes at most
    // two slots (a str to C), plus one for an instance
    expr[na] = count_args[qword[n + NB]] * 2 + 1;
    expr[hs] = fe_alloc[na * 8];
    expr[ts] = fe_alloc[na * 8];    // each argument's type
    expr[bvt] = fe_alloc[na * 8];   // ... when passed as a C aggregate
    mut expr[nh] = 0;
    mut expr[p] = params;
    mut expr[target] = 0;
    mut expr[cdecl] = 0;            // a foreign callee's declaration
    mut expr[indirect] = 0 - 1;
    mut expr[clov] = 0 - 1;
    if[qword[callee] == N_MEMBER && qword[callee + NF] == AK_OPCALL] {
        // inst.op[args]: the instance is the first argument
        expr[os] = qword[callee + NE];
        op set[target] = func_sym[qword[os + SDECL], qword[os + SOWNER]];
        expr[obj] = qword[callee + NA];
        expr[ot] = qword[obj + NTY];
        if[qword[ot] == TY_PTR] {
            op set[qword[hs]] = gen_expr[obj];
        } else {
            op set[qword[hs]] = gen_addr[obj];
        };
        op set[nh] = 1;
        if[p != 0] {
            op set[p] = qword[p + TB];
        };
    } elif[qword[callee] == N_IDENT && qword[callee + NE] != 0 && qword[qword[callee + NE]] == SK_FUNC] {
        op set[target] = func_sym[qword[qword[callee + NE] + SDECL], 0];
        if[(qword[qword[qword[callee + NE] + SDECL] + NFLAGS] & F_FOREIGN) != 0] {
            op set[cdecl] = qword[qword[callee + NE] + SDECL];
            if[(qword[cdecl + NFLAGS] & F_INTERNC) == 0] {
                op set[G_uses_c] = 1;
            };
        };
    } elif[qword[callee] == N_MEMBER && qword[callee + NF] == AK_MODREF && qword[qword[callee + NE]] == SK_FUNC] {
        op set[target] = func_sym[qword[qword[callee + NE] + SDECL], 0];
        if[(qword[qword[qword[callee + NE] + SDECL] + NFLAGS] & F_FOREIGN) != 0] {
            op set[cdecl] = qword[qword[callee + NE] + SDECL];
            op set[G_uses_c] = 1;
        };
    } elif[qword[callee] == N_APPLY && qword[callee + NF] == AK_FUNCREF] {
        // f[T][args]: the instance
        op set[target] = func_sym[qword[qword[callee + NE] + SDECL], 0];
    } elif[qword[callee] == N_MEMBER && qword[callee + NF] == AK_FUNCREF] {
        expr[fs] = qword[callee + NE];
        op set[target] = func_sym[qword[fs + SDECL], qword[fs + SOWNER]];
        if[(qword[n + NFLAGS] & F_RAW) != 0] {
            // a namespace store's op: a scratch instance stands in for self
            expr[st0] = qword[fs + SOWNER];
            op set[qword[hs]] = slot[qword[st0 + NTY]];
            op set[nh] = 1;
            if[p != 0] {
                op set[p] = qword[p + TB];
            };
        };
    } elif[qword[ct] == TY_CLOSURE] {
        op set[clov] = gen_expr[callee];
    } else {
        op set[indirect] = gen_expr[callee];
    };
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        mut expr[pt] = qword[a + NTY];
        if[p != 0] {
            op set[pt] = qword[p + TA];
            op set[p] = qword[p + TB];
        };
        if[cdecl != 0 && qword[pt] == TY_STR] {
            // a str to C: struct { data, len } in two registers (book 26.2)
            expr[sv] = gen_value_as[a, pt];
            op set[qword[hs + nh * 8]] = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
            op set[qword[ts + nh * 8]] = ty_rawptr[];
            op set[nh] += 1;
            expr[slen_addr] = union_typed_addr[ifield[ty_str[], sv, 1], ty_u64[]];
            op set[qword[hs + nh * 8]] = iload[ty_u64[], slen_addr];
            op set[qword[ts + nh * 8]] = ty_u64[];
        } elif[cdecl != 0 && (qword[pt] == TY_STORE || qword[pt] == TY_UNION)] {
            // a struct by value to C: the aggregate type, its address
            op set[qword[hs + nh * 8]] = gen_expr[a];
            op set[qword[ts + nh * 8]] = 0 - 1;
            op set[qword[bvt + nh * 8]] = pt;
        } elif[qword[pt] == TY_STORE || qword[pt] == TY_ARRAY] {
            op set[qword[hs + nh * 8]] = gen_addr[a];
            op set[qword[ts + nh * 8]] = pt;
        } else {
            op set[qword[hs + nh * 8]] = gen_value_as[a, pt];
            op set[qword[ts + nh * 8]] = pt;
        };
        op set[nh] += 1;
        op set[a] = qword[a + NNEXT];
    };
    // the call
    mut expr[d] = 0 - 1;
    mut expr[cenv] = 0 - 1;
    if[clov >= 0] {
        // closure: code and env out of the { code, env } pair
        expr[cc] = iload[ty_rawptr[], ifield[ty_closure_any[], clov, 0]];
        op set[cenv] = iload[ty_rawptr[], ifield[ty_closure_any[], clov, 1]];
        op set[indirect] = cc;
    };
    eval ln[];
    if[qword[rt] != TY_VOID] {
        op set[d] = tmp[];
        eval ev[d];
        eval e[" = call "];
        if[qword[rt] == TY_STORE || qword[rt] == TY_ARRAY || qword[rt] == TY_UNION] {
            eval e[ty_sig[rt]];
        } else {
            eval e[param_sig[rt]];
        };
    } else {
        eval e["call void"];
    };
    if[indirect >= 0] {
        eval e[" ptr(func) "];
        eval ev[indirect];
    } else {
        eval e[" @"];
        eval e[target];
    };
    eval e["("];
    if[cenv >= 0] {
        eval e["env ptr(void) "];
        eval ev[cenv];
        if[nh > 0] {
            eval e[", "];
        };
    };
    mut expr[i] = 0;
    limit[][i < nh][i += 1] {
        if[i > 0] {
            eval e[", "];
        };
        expr[at0] = qword[ts + i * 8];
        if[at0 == 0 - 1] {
            eval e[ty_sig[qword[bvt + i * 8]]];
        } elif[at0 != 0] {
            eval e[param_sig[at0]];
        } elif[i == 0 && params != 0] {
            // the instance of an op call
            eval e[param_sig[qword[params + TA]]];
        } else {
            eval e["i64"];
        };
        eval e[" "];
        eval ev[qword[hs + i * 8]];
    };
    eval e[")\n"];
    return d;
}

declare func[gen_unary(n[ptr])] return[int] {
    expr[o] = qword[n + NA];
    expr[t] = qword[n + NTY];
    if[qword[n + NF] == 7] {
        // -z for complex: both parts
        expr[zv] = gen_expr[qword[n + NB]];
        expr[zs] = slot[t];
        expr[f64t] = ty_f64[];
        eval istore[f64t, i1["neg", f64t, iload[f64t, ifield[t, zv, 0]]], ifield[t, zs, 0]];
        eval istore[f64t, i1["neg", f64t, iload[f64t, ifield[t, zv, 1]]], ifield[t, zs, 1]];
        return zs;
    };
    expr[v] = gen_value_as[qword[n + NB], t];
    if[o == T_BANG] {
        return i2["xor", t, v, imm[t, 1]];
    };
    if[o == T_TILDE] {
        return i1["not", t, v];
    };
    if[ty_is_float[t] == 1] {
        return i1["neg", t, v];
    };
    if[o == T_MINUSW] {
        return i1["neg", t, v];
    };
    // checked negation (R010): signed MIN, or any nonzero unsigned value
    expr[r] = i1["neg", t, v];
    if[ty_signed[t] == 1] {
        expr[x] = i2["and", t, v, r];
        expr[bad] = i2["cslt", t, x, imm[t, 0]];
        eval check_trap[bad, "__sigma_panic_overflow"];
    } else {
        expr[bad] = i2["cne", t, v, imm[t, 0]];
        eval check_trap[bad, "__sigma_panic_overflow"];
    };
    return r;
}

// the high 64 bits of the product of two 64-bit values (the unsigned high
// half): one native umulh / mulhu / mulq on every target. sigil lowers
// arithmetic wider than 64 bits to limb helpers (__sigil_w_mul) that run
// through memory and calls, so the checked multiply stays at 64 bits here.
declare func[mul_hi64(t[ptr], a[int], b[int])] return[int] {
    return i2["umulh", t, a, b];
}

// a binary arithmetic/bitwise operation at type t on handles a, b
declare func[gen_arith(o[int], t[ptr], a[int], b[int])] return[int] {
    expr[fl] = ty_is_float[t];
    expr[sg] = ty_signed[t];
    if[o == T_PLUSW] { return i2["add", t, a, b]; };
    if[o == T_MINUSW] { return i2["sub", t, a, b]; };
    if[o == T_STARW] { return i2["mul", t, a, b]; };
    if[o == T_SLASH] {
        if[fl == 0 && sg == 0] {
            return i2["udiv", t, a, b];
        };
        return i2["div", t, a, b];
    };
    if[o == T_PERCENT] {
        if[sg == 0] {
            return i2["urem", t, a, b];
        };
        return i2["rem", t, a, b];
    };
    if[o == T_AMP] { return i2["and", t, a, b]; };
    if[o == T_PIPE] { return i2["or", t, a, b]; };
    if[o == T_XOR] { return i2["xor", t, a, b]; };
    if[o == T_SHL] { return i2["shl", t, a, b]; };
    if[o == T_SHR] {
        if[sg == 1] {
            return i2["sar", t, a, b];
        };
        return i2["shr", t, a, b];
    };
    if[o == T_ROTL || o == T_ROTR] {
        expr[w] = imm[t, ty_bits[t]];
        expr[nb] = i2["sub", t, w, b];
        if[o == T_ROTL] {
            return i2["or", t, i2["shl", t, a, b], i2["shr", t, a, nb]];
        };
        return i2["or", t, i2["shr", t, a, b], i2["shl", t, a, nb]];
    };
    if[o == T_CARET] {
        if[fl == 1] {
            return i2["mul", t, a, b];
        };
        expr[a64] = widen_i64[a, t];
        expr[b64] = widen_i64[b, t];
        expr[r] = tmp[];
        eval ln[];
        eval ev[r];
        eval e[" = call i64 @__sigma_pow_i64(i64 "];
        eval ev[a64];
        eval e[", i64 "];
        eval ev[b64];
        eval e[")\n"];
        if[qword[t] == TY_INT && qword[t + TA] < 64] {
            return iconv["trunc", ty_i64[], r, t];
        };
        return r;
    };
    if[fl == 1] {
        if[o == T_PLUS || o == T_PLUSS] { return i2["add", t, a, b]; };
        if[o == T_MINUS || o == T_MINUSS] { return i2["sub", t, a, b]; };
        return i2["mul", t, a, b];
    };
    // checked integer arithmetic (book 6.3: R010)
    if[o == T_PLUS || o == T_PLUSS] {
        expr[r] = i2["add", t, a, b];
        if[sg == 1] {
            expr[x] = i2["and", t, i2["xor", t, a, r], i2["xor", t, b, r]];
            eval check_trap[i2["cslt", t, x, imm[t, 0]], "__sigma_panic_overflow"];
        } else {
            eval check_trap[i2["cult", t, r, a], "__sigma_panic_overflow"];
        };
        return r;
    };
    if[o == T_MINUS || o == T_MINUSS] {
        expr[r] = i2["sub", t, a, b];
        if[sg == 1] {
            expr[x] = i2["and", t, i2["xor", t, a, b], i2["xor", t, a, r]];
            eval check_trap[i2["cslt", t, x, imm[t, 0]], "__sigma_panic_overflow"];
        } else {
            eval check_trap[i2["cult", t, a, b], "__sigma_panic_overflow"];
        };
        return r;
    };
    // checked multiply
    mut expr[r] = i2["mul", t, a, b];
    if[qword[t] == TY_INT && qword[t + TA] == 64] {
        if[sg == 1] {
            // the product fits exactly when the signed high half is the
            // sign extension of the truncated product
            expr[shi] = i2["smulh", t, a, b];
            expr[sr] = i2["sar", t, r, imm[t, 63]];
            eval check_trap[i2["cne", t, shi, sr], "__sigma_panic_overflow"];
        } else {
            expr[hi] = mul_hi64[t, a, b];
            eval check_trap[i2["cne", t, hi, imm[t, 0]], "__sigma_panic_overflow"];
        };
        return r;
    };
    // narrower widths: in twice the width, then the product must fit
    expr[wt] = ty_int[ty_bits[t] * 2, sg];
    mut expr[ext] = "zext";
    if[sg == 1] {
        op set[ext] = "sext";
    };
    expr[wa] = iconv[ext, t, a, wt];
    expr[wb] = iconv[ext, t, b, wt];
    expr[wm] = i2["mul", wt, wa, wb];
    op set[r] = iconv["trunc", wt, wm, t];
    expr[back] = iconv[ext, t, r, wt];
    eval check_trap[i2["cne", wt, back, wm], "__sigma_panic_overflow"];
    return r;
}

declare func[cmp_name(o[int], t[ptr])] return[ptr] {
    if[o == T_EQEQ] { return "ceq"; };
    if[o == T_NE] { return "cne"; };
    mut expr[uns] = 0;
    expr[k] = qword[t];
    if[(k == TY_INT && qword[t + TB] == 0) || k == TY_CHAR || k == TY_BOOL || k == TY_PTR || k == TY_RAWPTR] {
        op set[uns] = 1;
    };
    if[o == T_LT] {
        if[uns == 1] { return "cult"; };
        return "cslt";
    };
    if[o == T_LE] {
        if[uns == 1] { return "cule"; };
        return "csle";
    };
    if[o == T_GT] {
        if[uns == 1] { return "cugt"; };
        return "csgt";
    };
    if[uns == 1] { return "cuge"; };
    return "csge";
}

declare func[gen_binary(n[ptr])] return[int] {
    expr[o] = qword[n + NA];
    expr[t] = qword[n + NTY];
    expr[l] = qword[n + NB];
    expr[r] = qword[n + NC];
    if[qword[n + NF] == 7] {
        return gen_complex_binary[n];
    };
    if[qword[n + NF] != 0 && qword[t] == TY_ARRAY] {
        return gen_math_binary[n];
    };
    if[o == T_ANDAND || o == T_OROR] {
        // short-circuit through a bool slot
        expr[sl] = slot[ty_bool[]];
        expr[lv] = gen_expr[l];
        eval istore[ty_bool[], lv, sl];
        expr[lr] = label[];
        expr[lx] = label[];
        if[o == T_ANDAND] {
            eval jnz[lv, lr, lx];
        } else {
            eval jnz[lv, lx, lr];
        };
        eval place_label[lr];
        expr[rv] = gen_expr[r];
        eval istore[ty_bool[], rv, sl];
        eval jmp[lx];
        eval place_label[lx];
        return iload[ty_bool[], sl];
    };
    if[o == KW_XOR || o == KW_NOR] {
        expr[lv] = gen_expr[l];
        expr[rv] = gen_expr[r];
        if[o == KW_XOR] {
            return i2["xor", ty_bool[], lv, rv];
        };
        return i2["xor", ty_bool[], i2["or", ty_bool[], lv, rv], imm[ty_bool[], 1]];
    };
    if[is_compare_op[o] == 1] {
        if[(qword[n + NFLAGS] & F_RAW) != 0] {
            // a chain a < b < c = (a < b) && (b < c), b evaluated once
            expr[ct] = qword[l + NE];
            expr[a] = gen_value_as[qword[l + NB], ct];
            expr[b] = gen_value_as[qword[l + NC], ct];
            expr[c1] = i2[cmp_name[qword[l + NA], ct], ct, a, b];
            expr[c] = gen_value_as[r, ct];
            expr[c2] = i2[cmp_name[o, ct], ct, b, c];
            return i2["and", ty_bool[], c1, c2];
        };
        expr[ct] = qword[n + NE];
        expr[a] = gen_value_as[l, ct];
        expr[b] = gen_value_as[r, ct];
        if[qword[ct] == TY_STR && (o == T_EQEQ || o == T_NE)] {
            expr[se] = gen_str_eq[a, b];
            if[o == T_NE] {
                return i2["xor", ty_bool[], se, imm[ty_bool[], 1]];
            };
            return se;
        };
        if[qword[ct] == TY_STR] {
            // lexicographic by bytes (book 6.5): memcmp's sign against 0
            return i2[cmp_name[o, ty_i64[]], ty_i64[], gen_str_cmp[a, b], imm[ty_i64[], 0]];
        };
        return i2[cmp_name[o, ct], ct, a, b];
    };
    expr[a] = gen_value_as[l, t];
    expr[b] = gen_value_as[r, t];
    return gen_arith[o, t, a, b];
}

// x as T (book 7.x): checked narrowing (R013) unless as[truncate, T]
declare func[gen_as(n[ptr])] return[int] {
    if[qword[qword[qword[n + NA] + NTY]] == TY_CLOSURE] {
        // zero-capture closure -> its code pointer
        expr[cv0] = gen_expr[qword[n + NA]];
        return iload[ty_rawptr[], ifield[ty_closure_any[], cv0, 0]];
    };
    if[qword[n + NF] == AK_ANYAS] {
        // any as T: R003 unless the carried id is T's (book 3.3.10)
        expr[anv] = gen_expr[qword[n + NA]];
        expr[aid] = iload[ty_i64[], ifield[ty_any[], anv, 0]];
        eval check_trap[i2["cne", ty_i64[], aid, imm[ty_i64[], ty_any_id[qword[n + NE]]]], "__panic_union"];
        return payload_value[iload[ty_rawptr[], ifield[ty_any[], anv, 1]], qword[n + NE]];
    };
    if[qword[n + NF] == AK_VARIANT && qword[n + NSYM] != 0] {
        // u as T: R003 unless the tag is T (book 12.6)
        expr[uv] = gen_expr[qword[n + NA]];
        expr[ut] = qword[qword[n + NA] + NTY];
        expr[av] = qword[n + NSYM];
        if[opt_on[OPT_UNSAFE_UNION] == 0] {
            // (-C unsafe-union-cast drops the check, book 5.15)
            expr[tt] = union_tag_type[ut];
            expr[bad] = i2["cne", tt, union_tag[uv, ut], imm[tt, qword[av + VIDX]]];
            eval check_trap[bad, "__panic_union"];
        };
        return payload_value[union_payload_ptr[uv, ut], qword[av + VPAY]];
    };
    expr[target] = qword[n + NE];
    expr[src_n] = qword[n + NA];
    expr[st] = qword[src_n + NTY];
    expr[v] = gen_expr[src_n];
    if[st == target || (qword[st] == TY_SLICE && qword[target] == TY_STR) || (qword[st] == TY_STR && qword[target] == TY_SLICE) || (qword[st] == TY_ARRAY && qword[target] == TY_ARRAY)] {
        return v;
    };
    expr[sk] = qword[st];
    expr[dk] = qword[target];
    expr[trunc_ok] = (qword[n + NFLAGS] & F_ERR);
    if[(sk == TY_INT || sk == TY_CHAR || sk == TY_BOOL) && (dk == TY_INT || dk == TY_CHAR)] {
        expr[sb] = int_view_bits[st];
        expr[db] = int_view_bits[target];
        mut expr[ss] = ty_signed[st];
        if[sk == TY_CHAR || sk == TY_BOOL] {
            op set[ss] = 0;
        };
        expr[ds] = ty_signed[target];
        if[db >= sb && (ss == ds || db > sb || ss == 0)] {
            if[db == sb && sk == dk] {
                return iconv["bitcast", st, v, target];
            };
            if[db == sb] {
                return iconv["bitcast", st, v, target];
            };
            if[ss == 1] {
                return iconv["sext", st, v, target];
            };
            return iconv["zext", st, v, target];
        };
        if[trunc_ok == 0 && sb <= 64 && db < 64] {
            // range check in the source's terms (R013)
            mut expr[lo] = 0;
            mut expr[hi] = 0;
            if[ds == 1] {
                op set[lo] = 0 - (1 << (db - 1));
                op set[hi] = (1 << (db - 1)) - 1;
            } else {
                op set[hi] = (1 << db) - 1;
            };
            mut expr[cv] = v;
            if[sk == TY_BOOL] {
                op set[cv] = iconv["zext", st, v, ty_i64[]];
            };
            eval ln[];
            eval e["chk range "];
            if[sk == TY_BOOL] {
                eval e["i64"];
            } else {
                eval ety[st];
            };
            eval e[" "];
            eval ev[cv];
            eval e[", i64 "];
            eval ei[lo];
            eval e[", i64 "];
            eval ei[hi];
            eval nl[];
        };
        if[db == sb] {
            return iconv["bitcast", st, v, target];
        };
        return iconv["trunc", st, v, target];
    };
    if[ty_is_int[st] == 1 && ty_is_float[target] == 1] {
        if[ty_signed[st] == 1] {
            return iconv["sitofp", st, v, target];
        };
        return iconv["uitofp", st, v, target];
    };
    if[ty_is_float[st] == 1 && ty_is_int[target] == 1] {
        if[ty_signed[target] == 1] {
            return iconv["fptosi", st, v, target];
        };
        return iconv["fptoui", st, v, target];
    };
    if[sk == TY_F32 && dk == TY_F64] {
        return iconv["fext", st, v, target];
    };
    if[sk == TY_F64 && dk == TY_F32] {
        return iconv["ftrunc", st, v, target];
    };
        if[(sk == TY_PTR || sk == TY_RAWPTR || sk == TY_CSTR) && (dk == TY_PTR || dk == TY_RAWPTR || dk == TY_CSTR)] {
            // Explicit pointer `as` conversions are sigIL bitcasts.
            return iconv["bitcast", st, v, target];
        };
        return v;
}

declare func[int_view_bits(t[ptr])] return[int] {
    expr[k] = qword[t];
    if[k == TY_CHAR] {
        return 32;
    };
    if[k == TY_BOOL] {
        return 1;
    };
    return ty_bits[t];
}

// ── sum types (book 12, 23) ─────────────────────────────────────────────

declare func[gen_union_type(t[ptr])] return[void] {
    expr[niche] = union_niche[t];
    if[niche != 0] {
        // T | null as T itself (book 12.3): one word, or str's two
        eval buf_cstr[G_types, "type "];
        eval buf_cstr[G_types, ty_sig[t]];
        expr[nsz] = ty_size[qword[niche + VPAY]];
        if[nsz > 8] {
            eval buf_cstr[G_types, " = { u64, u64 };\n"];
        } elif[nsz == 1] {
            eval buf_cstr[G_types, " = { u8 };\n"];
        } elif[nsz == 2] {
            eval buf_cstr[G_types, " = { u16 };\n"];
        } elif[nsz == 4] {
            eval buf_cstr[G_types, " = { u32 };\n"];
        } else {
            eval buf_cstr[G_types, " = { u64 };\n"];
        };
        return;
    };
    expr[a] = union_payload_align[t];
    expr[sz] = union_payload_size[t];
    eval buf_cstr[G_types, "type "];
    eval buf_cstr[G_types, ty_sig[t]];
    eval buf_cstr[G_types, " = { "];
    eval buf_cstr[G_types, union_tag_sig[t]];
    if[sz > 0] {
        // the payload: an area of the right size and alignment
        mut expr[unit] = "u8";
        if[a == 2] { op set[unit] = "u16"; };
        if[a == 4] { op set[unit] = "u32"; };
        if[a == 8] { op set[unit] = "u64"; };
        if[a >= 16] { op set[unit] = "u128"; };
        mut expr[ua] = a;
        if[ua > 16] {
            op set[ua] = 16;
        };
        eval buf_cstr[G_types, ", ["];
        eval buf_cstr[G_types, unit];
        eval buf_cstr[G_types, " x "];
        eval buf_int[G_types, (sz + ua - 1) / ua];
        eval buf_cstr[G_types, "]"];
    };
    eval buf_cstr[G_types, " };\n"];
}

declare func[gen_memcpy(dst[int], src[int], n[int])] return[void] {
    expr[byte_dst] = tmp[];
    expr[byte_src] = tmp[];
    eval ln[];
    eval ev[byte_dst];
    eval e[" = bitcast ptr(void) "];
    eval ev[dst];
    eval e[" to ptr(u8)\n"];
    eval ln[];
    eval ev[byte_src];
    eval e[" = bitcast ptr(void) "];
    eval ev[src];
    eval e[" to ptr(u8)\n"];
    eval ln[];
    eval e["call void @__sigma_memcpy(ptr(u8) "];
    eval ev[byte_dst];
    eval e[", ptr(u8) "];
    eval ev[byte_src];
    eval e[", i64 "];
    eval ei[n];
    eval e[")\n"];
}

// the sigIL spelling of a union's tag: its declared width (an imported
// C enum keeps its backing width, book 26.4.3)
declare func[union_tag_sig(ut[ptr])] return[ptr] {
    expr[w] = union_tag_size[ut];
    if[w == 2] {
        return "u16";
    };
    if[w == 4] {
        return "u32";
    };
    if[w == 8] {
        return "u64";
    };
    return "u8";
}

// Recover the concrete type of an address into union storage before a typed
// payload load/store. The union's outer pointer type is not the payload type.
declare func[union_typed_addr(a[int], t[ptr])] return[int] {
    expr[d] = tmp[];
    eval ln[];
    eval ev[d];
    eval e[" = bitcast ptr(void) "];
    eval ev[a];
    eval e[" to ptr("];
    eval ety[t];
    eval e[")\n"];
    return d;
}

// the tag of the union at uaddr: the tag, or for a niche union
// (book 12.3) null's index when the address word is zero
declare func[union_tag(uaddr[int], ut[ptr])] return[int] {
    expr[tt] = union_tag_type[ut];
    expr[nv] = union_niche[ut];
    if[nv == 0] {
        return iload[tt, union_typed_addr[uaddr, tt]];
    };
    mut expr[wt] = ty_i64[];
    if[qword[qword[nv + VPAY]] == TY_INT] {
        op set[wt] = qword[nv + VPAY];
    };
    expr[w] = iload[wt, union_typed_addr[uaddr, wt]];
    expr[isnull] = iconv["zext", ty_bool[], i2["ceq", wt, w, imm[wt, 0]], tt];
    if[qword[nv + VIDX] == 0] {
        // the pointer is variant 0, null variant 1
        return isnull;
    };
    return i2["xor", tt, isnull, imm[tt, 1]];
}

declare func[union_set_tag(uaddr[int], ut[ptr], idx[int])] return[void] {
    expr[nv] = union_niche[ut];
    if[nv == 0] {
        expr[tt] = union_tag_type[ut];
        expr[tag_addr] = tmp[];
        eval ln[];
        eval ev[tag_addr];
        eval e[" = bitcast ptr(void) "];
        eval ev[uaddr];
        eval e[" to ptr("];
        eval ety[tt];
        eval e[")\n"];
        eval istore[tt, imm[tt, idx], tag_addr];
        return;
    };
    if[idx != qword[nv + VIDX]] {
        // null: the zero word (the payload store sets anything else)
        mut expr[wt] = ty_i64[];
        if[qword[qword[nv + VPAY]] == TY_INT] {
            op set[wt] = qword[nv + VPAY];
        };
        expr[zero_addr] = tmp[];
        eval ln[];
        eval ev[zero_addr];
        eval e[" = bitcast ptr(void) "];
        eval ev[uaddr];
        eval e[" to ptr("];
        eval ety[wt];
        eval e[")\n"];
        eval istore[wt, imm[wt, 0], zero_addr];
    };
}

declare func[union_payload_ptr(uaddr[int], ut[ptr])] return[int] {
    expr[inv] = union_int_niche[ut];
    if[inv != 0] {
        // an offset integer: the decoded value, in a temporary
        expr[it] = qword[inv + VPAY];
        expr[dec] = slot[it];
        eval istore[it, i2["sub", it, iload[it, union_typed_addr[uaddr, it]], imm[it, 1]], dec];
        return dec;
    };
    if[union_niche[ut] != 0] {
        return uaddr;
    };
    return ioffset[uaddr, imm[ty_i64[], union_payload_off[ut]]];
}

// store payload h (of type pt) into the union at uaddr
declare func[union_store_payload(uaddr[int], ut[ptr], h[int], pt[ptr])] return[void] {
    if[union_int_niche[ut] != 0] {
        eval istore[pt, i2["add", pt, h, imm[pt, 1]], union_typed_addr[uaddr, pt]];
        return;
    };
    eval store_payload[union_payload_ptr[uaddr, ut], h, pt];
}

declare func[store_payload(pp[int], h[int], pt[ptr])] return[void] {
    expr[typed_pp] = union_typed_addr[pp, pt];
    if[ty_is_agg[pt] == 1] {
        eval gen_copy[typed_pp, h, pt];
    } else {
        eval istore[pt, h, typed_pp];
    };
}

// the payload at pp as a value (scalars loaded, aggregates by address)
declare func[payload_value(pp[int], pt[ptr])] return[int] {
    expr[typed_pp] = union_typed_addr[pp, pt];
    if[ty_is_agg[pt] == 1] {
        return typed_pp;
    };
    return iload[pt, typed_pp];
}

// a snapshot of the payload at pp in a fresh local of its type
declare func[bind_snapshot(bs[ptr], pp[int])] return[void] {
    expr[bt] = qword[bs + STYPE];
    eval declare_local[bs];
    expr[typed_pp] = union_typed_addr[pp, bt];
    if[ty_is_agg[bt] == 1] {
        eval gen_copy[sym_slot[bs], typed_pp, bt];
    } else {
        eval istore[bt, iload[bt, typed_pp], sym_slot[bs]];
    };
}

// Variant / Variant[args]: a union value with that tag
declare func[gen_variant(n[ptr], v[ptr], ut[ptr], args[ptr])] return[int] {
    expr[sl] = slot[ut];
    eval union_set_tag[sl, ut, qword[v + VIDX]];
    expr[pay] = qword[v + VPAY];
    if[pay == 0 || args == 0] {
        return sl;
    };
    expr[pp] = union_payload_ptr[sl, ut];
    if[qword[pay] == TY_TUPLE] {
        mut expr[i] = 0;
        mut expr[m] = qword[pay + TA];
        mut expr[a] = args;
        limit[][m != 0 && a != 0][] {
            mut expr[av] = a;
            if[qword[a] == N_NAMEDARG] {
                op set[av] = qword[a + NC];
            };
            expr[mt] = qword[m + TA];
            expr[mp] = ioffset[pp, imm[ty_i64[], tuple_offset[pay, i]]];
            expr[typed_mp] = union_typed_addr[mp, mt];
            if[ty_is_agg[mt] == 1] {
                eval gen_copy[typed_mp, gen_expr[av], mt];
            } else {
                eval istore[mt, gen_value_as[av, mt], typed_mp];
            };
            op set[i] += 1;
            op set[m] = qword[m + TB];
            op set[a] = qword[a + NNEXT];
        };
        return sl;
    };
    if[ty_is_agg[pay] == 1] {
        eval gen_copy[union_typed_addr[pp, pay], coerce[gen_expr[args], qword[args + NTY], pay], pay];
    } else {
        eval union_store_payload[sl, ut, gen_value_as[args, pay], pay];
    };
    return sl;
}

// a union value into a wider union (or a Result with a wider error set):
// the matching target variant for each source tag, payload converted
declare func[union_convert(h[int], st[ptr], dt[ptr])] return[int] {
    if[st == dt] {
        return h;
    };
    expr[sl] = slot[dt];
    expr[tag] = union_tag[h, st];
    expr[stt] = union_tag_type[st];
    expr[lx] = label[];
    mut expr[v] = qword[st + TA];
    limit[][v != 0][] {
        mut expr[dv] = 0;
        if[qword[v + VNAME] != 0] {
            op set[dv] = union_find_named[dt, qword[v + VNAME], qword[v + VLEN]];
        } else {
            op set[dv] = union_find_type[dt, qword[v + VPAY]];
        };
        expr[lyes] = label[];
        expr[lno] = label[];
        expr[c] = i2["ceq", stt, tag, imm[stt, qword[v + VIDX]]];
        eval jnz[c, lyes, lno];
        eval place_label[lyes];
        if[dv != 0] {
            eval union_set_tag[sl, dt, qword[dv + VIDX]];
            expr[sp] = qword[v + VPAY];
            expr[dp] = qword[dv + VPAY];
            if[sp != 0 && dp != 0 && qword[sp] != TY_NULL] {
                expr[spp] = union_payload_ptr[h, st];
                eval union_store_payload[sl, dt, coerce[payload_value[spp, sp], sp, dp], dp];
            };
        };
        eval jmp[lx];
        eval place_label[lno];
        op set[v] = qword[v + VNEXT];
    };
    eval jmp[lx];
    eval place_label[lx];
    return sl;
}

declare func[gen_match_union(s[ptr], want[ptr])] return[int] {
    expr[st] = qword[s + NE];
    expr[sv] = gen_expr[qword[s + NA]];
    expr[tag] = union_tag[sv, st];
    expr[stt] = union_tag_type[st];
    mut expr[res] = 0;
    if[want != 0] {
        op set[res] = slot[want];
    };
    expr[lx] = label[];
    mut expr[arm] = qword[s + NB];
    limit[][arm != 0][] {
        expr[pat] = qword[arm + NA];
        expr[lthen] = label[];
        expr[lnext] = label[];
        expr[v] = qword[pat + NSYM];
        if[qword[pat] == N_WILD || v == 0] {
            eval jmp[lthen];
        } else {
            expr[c] = i2["ceq", stt, tag, imm[stt, qword[v + VIDX]]];
            eval jnz[c, lthen, lnext];
        };
        eval place_label[lthen];
        if[v != 0] {
            eval gen_variant_bindings[pat, v, sv, st];
        } elif[qword[pat] == N_IDENT && (qword[pat + NFLAGS] & F_RAW) != 0] {
            // a catch-all binding of the whole union
            eval bind_snapshot[qword[pat + NE], sv];
        };
        if[qword[arm + NB] != 0] {
            expr[g] = gen_expr[qword[arm + NB]];
            expr[lg] = label[];
            eval jnz[g, lg, lnext];
            eval place_label[lg];
        };
        expr[body] = qword[arm + NC];
        expr[bk] = qword[body];
        if[bk == N_BLOCK] {
            eval gen_block[body];
        } elif[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_GUARD || bk == N_HALT || bk == N_OPSTMT || bk == N_EVAL] {
            eval gen_stmt[body];
        } elif[want != 0] {
            if[ty_is_agg[want] == 1] {
                eval gen_copy[res, coerce[gen_expr[body], qword[body + NTY], want], want];
            } else {
                eval istore[want, gen_value_as[body, want], res];
            };
        } else {
            eval gen_expr[body];
        };
        eval jmp[lx];
        eval place_label[lnext];
        op set[arm] = qword[arm + NNEXT];
    };
    // exhaustive by construction: unreachable
    eval ln[];
    eval e["halt\n"];
    op set[G_term] = 1;
    eval place_label[lx];
    if[want != 0] {
        if[ty_is_agg[want] == 1] {
            return res;
        };
        return iload[want, res];
    };
    return 0 - 1;
}

// payload snapshots for a matched variant's bindings
declare func[gen_variant_bindings(pat[ptr], v[ptr], sv[int], st[ptr])] return[void] {
    expr[pay] = qword[v + VPAY];
    if[pay == 0 || qword[pay] == TY_NULL] {
        return;
    };
    expr[pp] = union_payload_ptr[sv, st];
    if[qword[pat] == N_APPLY] {
        mut expr[a] = qword[pat + NB];
        if[qword[pay] == TY_TUPLE] {
            mut expr[i] = 0;
            limit[][a != 0][] {
                if[qword[a] == N_IDENT && qword[a + NE] != 0] {
                    eval bind_snapshot[qword[a + NE], ioffset[pp, imm[ty_i64[], tuple_offset[pay, i]]]];
                };
                op set[i] += 1;
                op set[a] = qword[a + NNEXT];
            };
            return;
        };
        if[a != 0 && qword[a] == N_IDENT && qword[a + NE] != 0] {
            eval bind_snapshot[qword[a + NE], pp];
        };
        return;
    };
    if[qword[pat + NE] != 0] {
        // i64 => : the scrutinee's name is the payload here
        eval bind_snapshot[qword[pat + NE], pp];
    };
}

// e? : the Ok payload; on Err (or null) return it from this function
declare func[gen_try(n[ptr])] return[int] {
    expr[inner] = qword[n + NA];
    expr[it] = qword[inner + NTY];
    expr[uv] = gen_expr[inner];
    expr[tag] = union_tag[uv, it];
    expr[itt] = union_tag_type[it];
    mut expr[failv] = 0;
    if[ty_is_result[it] == 1] {
        op set[failv] = qword[qword[it + TA] + VNEXT];
    } else {
        op set[failv] = union_find_type[it, ty_null[]];
    };
    expr[lfail] = label[];
    expr[lok] = label[];
    eval jnz[i2["ceq", itt, tag, imm[itt, qword[failv + VIDX]]], lfail, lok];
    eval place_label[lfail];
    // build the function's own failure value and return it
    eval run_defers[0, 1];
    expr[rt] = G_gret;
    expr[rs] = slot[rt];
    if[ty_is_result[it] == 1] {
        expr[rerr] = qword[qword[rt + TA] + VNEXT];
        eval union_set_tag[rs, rt, qword[rerr + VIDX]];
        expr[ep] = qword[failv + VPAY];
        expr[dp] = qword[rerr + VPAY];
        eval union_store_payload[rs, rt, coerce[payload_value[union_payload_ptr[uv, it], ep], ep, dp], dp];
    } else {
        eval union_set_tag[rs, rt, qword[union_find_type[rt, ty_null[]] + VIDX]];
    };
    eval ln[];
    eval e["ret "];
    eval ety[rt];
    eval e[" "];
    eval ev[rs];
    eval nl[];
    op set[G_term] = 1;
    eval place_label[lok];
    expr[t] = qword[n + NTY];
    if[ty_is_result[it] == 1] {
        return payload_value[union_payload_ptr[uv, it], qword[qword[it + TA] + VPAY]];
    };
    // T | null minus null: the remaining variant(s)
    if[qword[t] == TY_UNION] {
        return union_convert[uv, it, t];
    };
    return payload_value[union_payload_ptr[uv, it], t];
}

// e catch[...]: the Ok payload, else the recovery value
declare func[gen_catch(n[ptr])] return[int] {
    expr[inner] = qword[n + NA];
    expr[it] = qword[n + NE];
    expr[okt] = qword[n + NTY];
    expr[uv] = gen_expr[inner];
    expr[tag] = union_tag[uv, it];
    expr[itt] = union_tag_type[it];
    mut expr[failv] = 0;
    mut expr[okv] = 0;
    if[ty_is_result[it] == 1] {
        op set[okv] = qword[it + TA];
        op set[failv] = qword[okv + VNEXT];
    } else {
        op set[failv] = union_find_type[it, ty_null[]];
    };
    expr[res] = slot[okt];
    expr[lfail] = label[];
    expr[lok] = label[];
    expr[lx] = label[];
    eval jnz[i2["ceq", itt, tag, imm[itt, qword[failv + VIDX]]], lfail, lok];
    eval place_label[lok];
    if[okv != 0] {
        eval store_payload[res, payload_value[union_payload_ptr[uv, it], okt], okt];
    } elif[qword[okt] == TY_UNION] {
        eval gen_copy[res, union_convert[uv, it, okt], okt];
    } else {
        eval store_payload[res, payload_value[union_payload_ptr[uv, it], okt], okt];
    };
    eval jmp[lx];
    eval place_label[lfail];
    expr[ep] = qword[failv + VPAY];
    if[qword[n + NC] != 0] {
        // catch[e] { handler }
        expr[args] = qword[n + NB];
        if[args != 0 && qword[args] == N_IDENT && qword[args + NE] != 0 && ep != 0 && qword[ep] != TY_NULL] {
            eval bind_snapshot[qword[args + NE], union_payload_ptr[uv, it]];
        };
        eval gen_value_block[qword[n + NC], res, okt];
    } else {
        mut expr[a] = qword[n + NB];
        limit[][a != 0][] {
            if[qword[a] == N_ARM] {
                expr[pat] = qword[a + NA];
                expr[pv] = qword[pat + NSYM];
                expr[lyes] = label[];
                expr[lno] = label[];
                if[pv != 0 && ep != 0 && qword[ep] == TY_UNION] {
                    expr[etag] = union_tag[union_payload_ptr[uv, it], ep];
                    expr[ett] = union_tag_type[ep];
                    eval jnz[i2["ceq", ett, etag, imm[ett, qword[pv + VIDX]]], lyes, lno];
                } else {
                    eval jmp[lyes];
                };
                eval place_label[lyes];
                expr[body] = qword[a + NC];
                expr[bk] = qword[body];
                if[bk == N_RETURN || bk == N_HALT || bk == N_BREAK || bk == N_CONTINUE || bk == N_GUARD] {
                    eval gen_stmt[body];
                } else {
                    eval store_payload[res, coerce[gen_expr[body], qword[body + NTY], okt], okt];
                };
                eval jmp[lx];
                eval place_label[lno];
            } else {
                eval store_payload[res, coerce[gen_expr[a], qword[a + NTY], okt], okt];
                eval jmp[lx];
            };
            op set[a] = qword[a + NNEXT];
        };
        // no arm matched: the error is not handled here
        if[G_term == 0] {
            eval call_void0["__sigma_halt"];
            eval ln[];
            eval e["halt\n"];
            op set[G_term] = 1;
        };
    };
    eval jmp[lx];
    eval place_label[lx];
    return payload_value[res, okt];
}

// a block used as a value: statements, then the last expression into res
declare func[gen_value_block(b[ptr], res[int], t[ptr])] return[void] {
    mut expr[s2] = qword[b + NA];
    limit[][s2 != 0][] {
        if[qword[s2 + NNEXT] == 0 && qword[s2] == N_EXPRSTMT && (qword[s2 + NFLAGS] & F_RAW) != 0] {
            expr[vx] = qword[s2 + NA];
            eval store_payload[res, coerce[gen_expr[vx], qword[vx + NTY], t], t];
        } else {
            eval gen_stmt[s2];
        };
        op set[s2] = qword[s2 + NNEXT];
    };
}

// a global whose initializer is a compile-time integer lives in .data
declare func[global_is_static(n[ptr])] return[int] {
    expr[t] = qword[qword[n + NSYM] + STYPE];
    if[ty_is_int[t] == 1 && ty_bits[t] <= 64 && eval_const[qword[n + ND]] == 1] {
        return 1;
    };
    return 0;
}

expr[G_target] = 0;    // target name from the driver (--target), C string or 0

declare func[gen_set_target(t[ptr])] return[void] {
    op set[G_target] = t;
    // 32-bit targets (arm32): 4-byte pointers
    if[cstr_eq[t, "arm32"] == 1] {
        eval ty_set_psz[4];
    };
}

// a = @sigil { ... } body (book 25.3, 30.11): the sigIL text, with
//   %x = arg name        -> %u_x = copy T <the parameter>
//   %x = const T NAME    -> %u_x = copy T <the constant's value>
// and every %temp renamed %u_temp so it cannot meet a generated name.
// The per-architecture form @sigil <arch> { } is used only on its target.
declare func[gen_raw_body(fn[ptr])] return[void] {
    expr[st] = qword[qword[fn + NE] + NA];
    expr[raw] = qword[st + NA];
    expr[arch] = qword[raw + ND];
    if[arch != 0] {
        if[G_target == 0 || range_is[qword[arch + NA], qword[arch + NB], G_target] == 0] {
            if[arch_alias_match[arch] == 0] {
                eval e["    halt\n"];
                return;
            };
        };
    };
    eval raw_reset["%u_"];
    op set[G_term] = 0;
    expr[p] = qword[raw + NB];
    expr[n] = qword[raw + NC];
    mut expr[i] = 0;
    limit[][i < n][] {
        // one line at a time
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        eval gen_raw_line[fn, p + i, j - i];
        op set[i] = j + 1;
    };
    if[G_term == 0 && qword[G_gret] == TY_VOID] {
        // a void body may end without its ret
        eval e["    ret void\n"];
    };
}

// x86_64 / aarch64 / riscv64 against the driver's amd64 / arm64 / rv64
declare func[arch_alias_match(arch[ptr])] return[int] {
    if[G_target == 0] {
        return 0;
    };
    expr[a] = qword[arch + NA];
    expr[an] = qword[arch + NB];
    if[cstr_eq[G_target, "amd64"] == 1 && (range_is[a, an, "x86_64"] == 1 || range_is[a, an, "amd64"] == 1)] {
        return 1;
    };
    if[cstr_eq[G_target, "arm64"] == 1 && (range_is[a, an, "aarch64"] == 1 || range_is[a, an, "arm64"] == 1)] {
        return 1;
    };
    if[cstr_eq[G_target, "rv64"] == 1 && (range_is[a, an, "riscv64"] == 1 || range_is[a, an, "rv64"] == 1)] {
        return 1;
    };
    return 0;
}

declare func[raw_is_space(c[int])] return[int] {
    if[c == 32 || c == 9 || c == 13] {
        return 1;
    };
    return 0;
}

// the word at q (identifier characters), its length
declare func[raw_word_len(q[ptr], lim[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][q + k < lim && is_ident_char[deref[q + k]] == 1][k += 1] { };
    return k;
}

expr[G_rawpfx] = "%u_";  // the prefix of a raw block's temps (%u_ / %u3_)
expr[G_rawtab] = 0;      // per temp: [name, len, type, type len, has value, value]
expr[G_rawcap] = 0;
expr[G_nrawtab] = 0;
expr[G_nrawblk] = 0;
expr[G_rawval] = 0;

declare func[raw_reset(pfx[ptr])] return[void] {
    if[G_rawtab == 0] {
        op set[G_rawtab] = fe_alloc[512 * 48];
        op set[G_rawcap] = 512;
    };
    op set[G_nrawtab] = 0;
    op set[G_rawpfx] = pfx;
}

declare func[raw_find(d[ptr], dl[int])] return[int] {
    mut expr[i] = G_nrawtab - 1;
    limit[][i >= 0][i -= 1] {
        if[mem_eq[qword[G_rawtab + i * 48], qword[G_rawtab + i * 48 + 8], d, dl] == 1] {
            return i;
        };
    };
    return 0 - 1;
}

// remember a temp's type (and constant value, when hv is 1)
declare func[raw_note(d[ptr], dl[int], tp[ptr], tl[int], hv[int], v[int])] return[void] {
    mut expr[i] = raw_find[d, dl];
    if[i < 0] {
        if[G_nrawtab >= G_rawcap] {
            op set[G_rawtab] = fe_grow[G_rawtab, G_rawcap * 48];
            op set[G_rawcap] = G_rawcap * 2;
        };
        op set[i] = G_nrawtab;
        op set[G_nrawtab] += 1;
    };
    expr[r] = G_rawtab + i * 48;
    op set[qword[r]] = d;
    op set[qword[r + 8]] = dl;
    op set[qword[r + 16]] = tp;
    op set[qword[r + 24]] = tl;
    op set[qword[r + 32]] = hv;
    op set[qword[r + 40]] = v;
}

// the length of a sigIL type at q: a word and a balanced (...) group
declare func[raw_type_len(q[ptr], lim[ptr])] return[int] {
    mut expr[k] = raw_word_len[q, lim];
    if[q + k < lim && deref[q + k] == 40] {
        mut expr[depth] = 0;
        limit[][q + k < lim][k += 1] {
            if[deref[q + k] == 40] {
                op set[depth] += 1;
            };
            if[deref[q + k] == 41] {
                op set[depth] -= 1;
                if[depth == 0] {
                    op set[k] += 1;
                    break;
                };
            };
        };
    };
    return k;
}

declare func[raw_skip_space(q[ptr], lim[ptr])] return[ptr] {
    mut expr[r] = q;
    limit[][r < lim && raw_is_space[deref[r]] == 1][r += 1] { };
    return r;
}

// copy [q, lim) with every %temp given the block's prefix
declare func[raw_copy_renamed(q[ptr], lim[ptr])] return[void] {
    mut expr[k] = q;
    limit[][k < lim][] {
        expr[ch] = deref[k];
        if[ch == 37 && k + 1 < lim && is_ident_char[deref[k + 1]] == 1] {
            eval e[G_rawpfx];
        } else {
            eval buf_byte[G_fb, ch];
        };
        op set[k] += 1;
    };
}

// a decimal integer [q, q + n), optionally negative -> G_rawval
declare func[raw_int(q[ptr], n[int])] return[int] {
    if[n == 0] {
        return 0;
    };
    mut expr[i] = 0;
    mut expr[neg] = 0;
    if[deref[q] == 45] {
        op set[neg] = 1;
        op set[i] = 1;
    };
    if[i >= n] {
        return 0;
    };
    mut expr[v] = 0;
    limit[][i < n][i += 1] {
        expr[c] = deref[q + i];
        if[c < 48 || c > 57] {
            return 0;
        };
        op set[v] = v * 10 + c - 48;
    };
    if[neg == 1] {
        op set[v] = 0 - v;
    };
    op set[G_rawval] = v;
    return 1;
}

// a string constant in a raw block: its bytes in .data, the symbol's id
declare func[raw_string(q[ptr], n[int])] return[int] {
    expr[sn] = fe_alloc[NODE_SIZE];
    op set[qword[sn + NA]] = q;
    op set[qword[sn + NB]] = n;
    op set[G_nstr] += 1;
    expr[id] = G_nstr;
    expr[bytes] = buf_new[64];
    eval decode_string[sn, bytes];
    eval buf_cstr[G_data, "data @s."];
    eval buf_cstr[G_data, G_dpfx];
    eval buf_int[G_data, id];
    eval buf_cstr[G_data, " = { "];
    mut expr[i] = 0;
    limit[][i < buf_len[bytes]][i += 1] {
        eval buf_cstr[G_data, "b "];
        eval buf_int[G_data, deref[buf_data[bytes] + i]];
        eval buf_cstr[G_data, ", "];
    };
    eval buf_cstr[G_data, "b 0 }\n"];
    return id;
}

// one line of a raw @sigil block (book 25.3, 30.11, 31.2):
//   %x = arg name          the parameter's value
//   %x = const T NAME / N / "text"   a constant (a string becomes data)
//   %x = %y                a copy, typed as y
//   syscall %n, args...    %n must hold a const: the numbered form
// anything else is sigIL, copied with %temps renamed
declare func[gen_raw_line(fn[ptr], p[ptr], n[int])] return[void] {
    mut expr[end] = 0;
    limit[][end < n][end += 1] {
        if[deref[p + end] == 47 && end + 1 < n && deref[p + end + 1] == 47] {
            break;
        };
    };
    mut expr[le] = p + end;
    limit[][le > p && raw_is_space[deref[le - 1]] == 1][le -= 1] { };
    expr[q] = raw_skip_space[p, le];
    if[q >= le] {
        return;
    };
    mut expr[d0] = 0;
    mut expr[dl] = 0;
    mut expr[r] = q;
    if[deref[q] == 37] {
        op set[d0] = q + 1;
        op set[dl] = raw_word_len[d0, le];
        expr[r1] = raw_skip_space[d0 + dl, le];
        if[r1 < le && deref[r1] == 61] {
            op set[r] = raw_skip_space[r1 + 1, le];
        } else {
            op set[d0] = 0;
        };
    };
    expr[wl] = raw_word_len[r, le];
    op set[G_term] = 0;
    if[d0 != 0 && deref[r] == 37] {
        // %x = %y
        expr[yl] = raw_word_len[r + 1, le];
        expr[yi] = raw_find[r + 1, yl];
        eval e["    "];
        eval e[G_rawpfx];
        eval buf_mem[G_fb, d0, dl];
        eval e[" = copy "];
        if[yi >= 0] {
            expr[yr] = G_rawtab + yi * 48;
            eval buf_mem[G_fb, qword[yr + 16], qword[yr + 24]];
            eval raw_note[d0, dl, qword[yr + 16], qword[yr + 24], qword[yr + 32], qword[yr + 40]];
        } else {
            eval e["i64"];
            eval raw_note[d0, dl, "i64", 3, 0, 0];
        };
        eval e[" "];
        eval e[G_rawpfx];
        eval buf_mem[G_fb, r + 1, yl];
        eval nl[];
        return;
    };
    if[d0 != 0 && range_is[r, wl, "arg"] == 1] {
        expr[a] = raw_skip_space[r + wl, le];
        expr[al] = raw_word_len[a, le];
        expr[ps] = raw_param[fn, a, al];
        if[ps == 0] {
            eval sem_err["C020", fn, msg_name["@sigil arg names no parameter: '", a, al, "'"]];
            return;
        };
        expr[pts] = param_sig[qword[ps + STYPE]];
        eval e["    "];
        eval e[G_rawpfx];
        eval buf_mem[G_fb, d0, dl];
        eval e[" = copy "];
        eval e[pts];
        eval e[" %p"];
        eval ei[qword[ps + SID]];
        eval nl[];
        eval raw_note[d0, dl, pts, cstr_len[pts], 0, 0];
        return;
    };
    if[d0 != 0 && range_is[r, wl, "const"] == 1] {
        expr[a] = raw_skip_space[r + wl, le];
        expr[tl] = raw_type_len[a, le];
        expr[c] = raw_skip_space[a + tl, le];
        eval e["    "];
        eval e[G_rawpfx];
        eval buf_mem[G_fb, d0, dl];
        eval e[" = copy "];
        eval buf_mem[G_fb, a, tl];
        eval e[" "];
        if[c < le && deref[c] == 34] {
            expr[rsid] = raw_string[c, le - c];
            eval e["@s."];
            eval e[G_dpfx];
            eval ei[rsid];
            eval raw_note[d0, dl, a, tl, 0, 0];
        } else {
            expr[cl] = raw_word_len[c, le];
            expr[cs] = raw_const[fn, c, cl];
            if[cs != 0 && qword[cs + SKNOWN] == 1] {
                eval ei[qword[cs + SVAL]];
                eval raw_note[d0, dl, a, tl, 1, qword[cs + SVAL]];
            } elif[raw_int[c, le - c] == 1] {
                eval ei[G_rawval];
                eval raw_note[d0, dl, a, tl, 1, G_rawval];
            } else {
                eval buf_mem[G_fb, c, le - c];
                eval raw_note[d0, dl, a, tl, 0, 0];
            };
        };
        eval nl[];
        return;
    };
    expr[is_sys] = range_is[r, wl, "syscall"];
    if[is_sys == 1] {
        expr[a] = raw_skip_space[r + wl, le];
        if[a < le && deref[a] == 37] {
            // syscall %rax, ...: the number held by a const
            expr[nn] = raw_word_len[a + 1, le];
            expr[ni] = raw_find[a + 1, nn];
            if[ni >= 0 && qword[G_rawtab + ni * 48 + 32] == 1] {
                eval e["    "];
                if[d0 != 0] {
                    eval e[G_rawpfx];
                    eval buf_mem[G_fb, d0, dl];
                    eval e[" = "];
                    eval raw_note[d0, dl, "i64", 3, 0, 0];
                };
                eval e["syscall i64 "];
                eval ei[qword[G_rawtab + ni * 48 + 40]];
                eval raw_copy_renamed[a + 1 + nn, le];
                eval nl[];
                return;
            };
        };
        if[d0 != 0] {
            eval raw_note[d0, dl, "i64", 3, 0, 0];
        };
    } elif[d0 != 0] {
        // %x = op T ...: x has type T
        expr[a] = raw_skip_space[r + wl, le];
        mut expr[tl] = raw_type_len[a, le];
        if[tl > 0 && deref[a + tl - 1] == 44] {
            op set[tl] -= 1;
        };
        eval raw_note[d0, dl, a, tl, 0, 0];
    };
    eval e["    "];
    eval raw_copy_renamed[q, le];
    eval nl[];
    if[d0 == 0 && (range_is[r, wl, "ret"] == 1 || range_is[r, wl, "halt"] == 1 || range_is[r, wl, "jmp"] == 1 || range_is[r, wl, "jnz"] == 1)] {
        op set[G_term] = 1;
    };
}

// a @sigil block among a function's statements (book 31.2): emitted in
// place; another target's per-architecture block is skipped, so one body
// can carry a block per target
declare func[gen_raw_inline(blk[ptr])] return[void] {
    expr[arch] = qword[blk + ND];
    if[arch != 0 && arch_alias_match[arch] == 0 && (G_target == 0 || range_is[qword[arch + NA], qword[arch + NB], G_target] == 0)] {
        return;
    };
    op set[G_nrawblk] += 1;
    expr[pb] = buf_new[16];
    eval buf_cstr[pb, "%u"];
    eval buf_int[pb, G_nrawblk];
    eval buf_byte[pb, 95];
    eval raw_reset[buf_cstr_copy[pb]];
    expr[p] = qword[blk + NB];
    expr[n] = qword[blk + NC];
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        eval gen_raw_line[G_curfn, p + i, j - i];
        op set[i] = j + 1;
    };
}

// ── raw @asm op bodies (book 15.8) ──────────────────────────────────────
// sigil takes only portable sigIL, so an @asm body becomes a function of
// its own in the assembly: the driver appends the `# sigma-asm:` lines to
// what sigil emits. The text is the target's assembly (Intel syntax on
// x86-64); arguments arrive in the C ABI registers, self first.

expr[G_asm] = 0;

declare func[asm_out(s[ptr])] return[void] {
    eval buf_cstr[G_asm, "# sigma-asm: "];
    eval buf_cstr[G_asm, s];
    eval buf_byte[G_asm, 10];
}

// fn's raw @asm block when it is meant for this target, or 0
declare func[asm_body_here(fn[ptr])] return[ptr] {
    if[(qword[fn + NFLAGS] & F_RAWBODY) == 0 || qword[fn + NE] == 0] {
        return 0;
    };
    expr[blk] = qword[qword[qword[fn + NE] + NA] + NA];
    if[blk == 0 || qword[blk] != N_RAWBLOCK || range_is[qword[qword[blk + NA] + NA], qword[qword[blk + NA] + NB], "@asm"] == 0] {
        return 0;
    };
    expr[arch] = qword[blk + ND];
    if[arch != 0 && arch_alias_match[arch] == 0 && (G_target == 0 || range_is[qword[arch + NA], qword[arch + NB], G_target] == 0)] {
        return 0;
    };
    return blk;
}

declare func[gen_asm_body(fn[ptr], owner[ptr], blk[ptr])] return[void] {
    if[G_asm == 0] {
        op set[G_asm] = buf_new[1024];
    };
    expr[fsym] = func_sym[fn, owner];
    mut expr[x86] = 0;
    if[G_target == 0 || cstr_eq[G_target, "amd64"] == 1] {
        op set[x86] = 1;
    };
    eval asm_out[".text"];
    expr[hb] = buf_new[64];
    eval buf_cstr[hb, ".globl "];
    eval buf_cstr[hb, fsym];
    eval asm_out[buf_cstr_copy[hb]];
    expr[tb] = buf_new[64];
    eval buf_cstr[tb, ".type "];
    eval buf_cstr[tb, fsym];
    eval buf_cstr[tb, ", %function"];
    eval asm_out[buf_cstr_copy[tb]];
    if[x86 == 1] {
        eval asm_out[".intel_syntax noprefix"];
    };
    expr[lb] = buf_new[64];
    eval buf_cstr[lb, fsym];
    eval buf_byte[lb, 58];
    eval asm_out[buf_cstr_copy[lb]];
    expr[p] = qword[blk + NB];
    expr[n] = qword[blk + NC];
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        // the line without its // comment
        mut expr[end] = i;
        limit[][end < j && (deref[p + end] != 47 || end + 1 >= j || deref[p + end + 1] != 47)][end += 1] { };
        mut expr[le] = end;
        limit[][le > i && raw_is_space[deref[p + le - 1]] == 1][le -= 1] { };
        mut expr[st] = i;
        limit[][st < le && raw_is_space[deref[p + st]] == 1][st += 1] { };
        if[st < le] {
            expr[ob] = buf_new[le - st + 8];
            eval buf_cstr[ob, "    "];
            eval buf_mem[ob, p + st, le - st];
            eval asm_out[buf_cstr_copy[ob]];
        };
        op set[i] = j + 1;
    };
    // the body falls into the return, as an op body does
    eval asm_out["    ret"];
    if[x86 == 1] {
        eval asm_out[".att_syntax prefix"];
    };
}

// the parameter symbol named (a, n) of fn
declare func[raw_param(fn[ptr], a[ptr], n[int])] return[ptr] {
    mut expr[x] = qword[fn + NC];
    limit[][x != 0][] {
        if[mem_eq[qword[x + NA], qword[x + NB], a, n] == 1] {
            return qword[x + NE];
        };
        op set[x] = qword[x + NNEXT];
    };
    return 0;
}

// a constant visible to the body: the op's store's, or a global one
declare func[raw_const(fn[ptr], a[ptr], n[int])] return[ptr] {
    expr[fs] = qword[fn + NSYM];
    if[fs != 0 && qword[fs + SOWNER] != 0] {
        expr[m] = member_find[qword[fs + SOWNER], a, n];
        if[m != 0 && qword[m] == SK_CONST] {
            return m;
        };
    };
    expr[g] = global_find_mod[qword[fn + NSRC], a, n];
    if[g != 0 && qword[g] == SK_CONST] {
        return g;
    };
    return 0;
}

// ── closures (book 13.16) ───────────────────────────────────────────────

// any closure type: all share the { code, env } layout @clo
declare func[ty_closure_any()] return[ptr] {
    return ty_closure[0, ty_void[]];
}

expr[G_env] = 0 - 1;   // the env handle inside a closure body

// the address of a captured binding: its field in the environment, or,
// for borrow, the address stored there
declare func[capture_addr(s[ptr])] return[int] {
    expr[ct] = qword[s + STYPE];
    expr[fa] = ioffset[G_env, imm[ty_i64[], qword[s + SAUX]]];
    if[qword[s + SID] == 0 - 1] {
        expr[stored_addr] = iload[ty_rawptr[], union_typed_addr[fa, ty_rawptr[]]];
        return union_typed_addr[stored_addr, ct];
    };
    return union_typed_addr[fa, ct];
}

// the closure symbol name
declare func[closure_sym(n[ptr])] return[ptr] {
    expr[b] = buf_new[32];
    eval buf_cstr[b, "clo."];
    eval buf_int[b, qword[n + NSYM]];
    return buf_cstr_copy[b];
}

// creating a closure value: the environment (heap, so the closure may
// outlive this frame when it only copies) filled with the captures, and
// the { code, env } pair
declare func[gen_closure_value(n[ptr])] return[int] {
    expr[esz] = qword[n + NE];
    mut expr[envp] = 0;
    if[esz > 0] {
        op set[envp] = tmp[];
        eval ln[];
        eval ev[envp];
        eval e[" = call ptr(void) @__sigma_alloc(i64 "];
        eval ei[esz];
        eval e[")\n"];
        mut expr[c] = qword[n + NA];
        limit[][c != 0][] {
            mut expr[src] = c;
            if[qword[c] == N_APPLY] {
                op set[src] = qword[c + NB];
            };
            expr[ct] = qword[c + NTY];
            expr[fp] = ioffset[envp, imm[ty_i64[], qword[c + NF]]];
            if[qword[c + ND] == 1] {
                eval istore[ty_rawptr[], gen_addr[src], union_typed_addr[fp, ty_rawptr[]]];
            } elif[ty_is_agg[ct] == 1] {
                eval gen_copy[union_typed_addr[fp, ct], gen_expr[src], ct];
            } else {
                eval istore[ct, gen_expr[src], union_typed_addr[fp, ct]];
            };
            op set[c] = qword[c + NNEXT];
        };
    } else {
        op set[envp] = imm[ty_rawptr[], 0];
    };
    expr[cv] = slot[ty_closure_any[]];
    eval istore[ty_rawptr[], iaddr[closure_sym[n]], ifield[ty_closure_any[], cv, 0]];
    eval istore[ty_rawptr[], envp, ifield[ty_closure_any[], cv, 1]];
    return cv;
}

// a closure's body as a function: env first, then its parameters
declare func[gen_closure_fn(n[ptr])] return[void] {
    op set[G_fb] = buf_new[4096];
    op set[G_ab] = buf_new[512];
    op set[G_tmp] = 0;
    op set[G_lbl] = 0;
    op set[G_term] = 0;
    op set[G_loopd] = 0;
    op set[G_gmain] = 0;
    op set[G_curfn] = n;
    op set[G_ndefer] = 0;
    op set[G_depth] = 0;
    expr[cty] = qword[n + NTY];
    op set[G_gret] = qword[cty + TC];
    expr[h] = G_funcs;
    eval buf_cstr[h, "func "];
    expr[rt] = G_gret;
    if[qword[rt] == TY_STORE || qword[rt] == TY_ARRAY] {
        eval buf_cstr[h, ty_sig[rt]];
    } else {
        eval buf_cstr[h, param_sig[rt]];
    };
    eval buf_cstr[h, " @"];
    eval buf_cstr[h, closure_sym[n]];
    eval buf_cstr[h, "(env ptr(void) %env"];
    mut expr[p] = qword[n + NB];
    limit[][p != 0][] {
        expr[ps] = qword[p + NE];
        eval buf_cstr[h, ", "];
        eval buf_cstr[h, param_sig[qword[ps + STYPE]]];
        eval buf_cstr[h, " %p"];
        eval buf_int[h, qword[ps + SID]];
        op set[p] = qword[p + NNEXT];
    };
    eval buf_cstr[h, ") {\n@entry:\n"];
    // the env handle: the parameter, copied into a temp
    op set[G_env] = tmp[];
    eval ln[];
    eval ev[G_env];
    eval e[" = copy ptr(void) %env\n"];
    op set[p] = qword[n + NB];
    limit[][p != 0][] {
        expr[ps] = qword[p + NE];
        expr[pt] = qword[ps + STYPE];
        if[ty_is_agg[pt] == 0] {
            eval buf_cstr[G_ab, "    %v"];
            eval buf_int[G_ab, qword[ps + SID]];
            eval buf_cstr[G_ab, " = alloca "];
            eval buf_cstr[G_ab, param_sig[pt]];
            eval buf_cstr[G_ab, "\n"];
            eval istore[pt, HP + qword[ps + SID], HV + qword[ps + SID]];
        };
        op set[p] = qword[p + NNEXT];
    };
    expr[body] = qword[n + ND];
    if[body != 0] {
        eval gen_stmts[qword[body + NA], 1];
    };
    if[G_term == 0] {
        eval run_defers[0, 0];
        eval ln[];
        if[qword[G_gret] == TY_VOID] {
            eval e["ret void\n"];
        } else {
            eval e["halt\n"];
        };
    };
    eval buf_mem[h, buf_data[G_ab], buf_len[G_ab]];
    eval buf_mem[h, buf_data[G_fb], buf_len[G_fb]];
    eval buf_cstr[h, "}\n\n"];
}

// a block: its statements, then the defers it registered (reverse order)
declare func[gen_block(b[ptr])] return[void] {
    op set[G_depth] += 1;
    expr[start] = G_ndefer;
    eval gen_stmts[qword[b + NA], 0];
    if[G_term == 0] {
        eval run_defers_from[start, 0];
    };
    op set[G_ndefer] = start;
    op set[G_depth] -= 1;
}

// run the pending defers at depth >= min_depth, newest first; errdefers
// only on an error exit
declare func[run_defers(min_depth[int], err[int])] return[void] {
    mut expr[i] = G_ndefer - 1;
    limit[][i >= 0][i -= 1] {
        if[qword[G_defers + i * 16 + 8] >= min_depth] {
            eval gen_one_defer[qword[G_defers + i * 16], err];
        };
    };
}

declare func[run_defers_from(start[int], err[int])] return[void] {
    mut expr[i] = G_ndefer - 1;
    limit[][i >= start][i -= 1] {
        eval gen_one_defer[qword[G_defers + i * 16], err];
    };
}

declare func[gen_one_defer(d[ptr], err[int])] return[void] {
    if[(qword[d + NFLAGS] & F_ERR) != 0 && err == 0] {
        return;
    };
    // the deferred statement must not run the defers again
    expr[save] = G_ndefer;
    op set[G_ndefer] = 0;
    eval gen_stmt[qword[d + NA]];
    op set[G_ndefer] = save;
}

// return Err[...] is an error exit (errdefer runs)
declare func[is_err_return(v[ptr])] return[int] {
    if[qword[v] == N_APPLY && qword[v + NF] == AK_VARIANT] {
        expr[var0] = qword[v + NE];
        if[var0 != 0 && range_is[qword[var0 + VNAME], qword[var0 + VLEN], "Err"] == 1] {
            return 1;
        };
    };
    return 0;
}

// postconditions (book 17.3): result is the value being returned; for
// a T!E function it is the Ok payload, and an Err return skips them
declare func[gen_posts(h[int])] return[void] {
    if[G_curfn == 0 || qword[G_curfn] == N_CLOSURE || (qword[G_curfn + NFLAGS] & F_CONTRACT_OFF) != 0] {
        return;
    };
    mut expr[c] = qword[G_curfn + NCON];
    mut expr[ldone] = 0;
    limit[][c != 0][] {
        if[range_is[qword[c + NA], qword[c + NB], "post"] == 1] {
            expr[rs] = qword[c + NE];
            if[ty_is_result[G_gret] == 1 && ldone == 0] {
                expr[okv] = qword[G_gret + TA];
                expr[itt] = union_tag_type[G_gret];
                expr[lchk] = label[];
                op set[ldone] = label[];
                eval jnz[i2["ceq", itt, union_tag[h, G_gret], imm[itt, qword[okv + VIDX]]], lchk, ldone];
                eval place_label[lchk];
            };
            if[rs != 0] {
                eval declare_local[rs];
                if[ty_is_result[G_gret] == 1] {
                    expr[okt] = qword[qword[G_gret + TA] + VPAY];
                    eval store_payload[sym_slot[rs], payload_value[union_payload_ptr[h, G_gret], okt], okt];
                } else {
                    eval store_payload[sym_slot[rs], h, G_gret];
                };
            };
            expr[pv] = gen_expr[qword[c + NC]];
            eval check_trap[i2["xor", ty_bool[], pv, imm[ty_bool[], 1]], "__sigma_panic_contract"];
        };
        op set[c] = qword[c + NNEXT];
    };
    if[ldone != 0] {
        eval place_label[ldone];
    };
}

// ── slicing (book 6.10) ─────────────────────────────────────────────────

// an index/bound value as i64
declare func[gen_i64(v[ptr])] return[int] {
    expr[it] = qword[v + NTY];
    expr[h] = gen_expr[v];
    if[qword[it] == TY_INT && qword[it + TA] != 64] {
        if[qword[it + TA] > 64] {
            return iconv["trunc", it, h, ty_i64[]];
        };
        if[qword[it + TB] == 1] {
            return iconv["sext", it, h, ty_i64[]];
        };
        return iconv["zext", it, h, ty_i64[]];
    };
    return h;
}

// x[a..b]: { data + a * size, b - a + 1 }; a defaults to 0 and b to
// len - 1. A bad range traps R001: a > b + 1 or b + 1 > len.
declare func[gen_slicing(n[ptr])] return[int] {
    expr[base_n] = qword[n + NA];
    expr[r] = qword[n + NB];
    expr[bt] = qword[base_n + NTY];
    expr[bk] = qword[bt];
    expr[bh] = gen_expr[base_n];
    mut expr[data] = 0;
    mut expr[len] = 0;
    mut expr[esz] = 1;
    if[bk == TY_ARRAY] {
        op set[data] = bh;
        op set[len] = imm[ty_i64[], qword[bt + TB]];
        op set[esz] = ty_size[qword[bt + TA]];
    } else {
        op set[data] = iload[ty_rawptr[], ifield[ty_str[], bh, 0]];
        op set[len] = iload[ty_i64[], ifield[ty_str[], bh, 1]];
        if[bk == TY_SLICE] {
            op set[esz] = ty_size[qword[bt + TA]];
        };
    };
    mut expr[lo] = imm[ty_i64[], 0];
    if[qword[r + NA] != 0] {
        op set[lo] = gen_i64[qword[r + NA]];
    };
    // end: one past the last element
    mut expr[end] = len;
    if[qword[r + NB] != 0 && (qword[r + NFLAGS] & F_UNTIL) != 0] {
        op set[end] = gen_i64[qword[r + NB]];
    } elif[qword[r + NB] != 0] {
        op set[end] = i2["add", ty_i64[], gen_i64[qword[r + NB]], imm[ty_i64[], 1]];
    };
    eval check_trap[i2["cugt", ty_i64[], end, len], "__panic_bounds"];
    eval check_trap[i2["cugt", ty_i64[], lo, end], "__panic_bounds"];
    expr[sv] = slot[ty_str[]];
    expr[nd] = ioffset[data, i2["mul", ty_i64[], lo, imm[ty_i64[], esz]]];
    eval istore[ty_rawptr[], nd, ifield[ty_str[], sv, 0]];
    eval istore[ty_i64[], i2["sub", ty_i64[], end, lo], ifield[ty_str[], sv, 1]];
    return sv;
}

// ── program entry (book 18.2-18.3) ──────────────────────────────────────

// every module's initialization, imported modules first (book 18.2.2: a
// module initializes after the modules it imports, in the import order of
// book 18.6): globals whose initializers are not constants and top-level
// statements, in text order
declare func[gen_module_inits()] return[void] {
    if[sema_unit[] != 0] {
        // separate compilation (book 18.12): each imported module's own
        // initializer, in import order, before the root's (only the root's
        // main calls this; a module's __init holds its own part)
        if[sema_unit[] == 2] {
            mut expr[ui] = 0;
            limit[][ui < sema_module_count[]][ui += 1] {
                expr[um] = sema_order_at[ui];
                if[um != 0 && sema_module_ext[um] == 1] {
                    eval ln[];
                    eval e["call void @"];
                    eval e[sema_module_sym[um]];
                    eval e[".__init()\n"];
                };
            };
        };
        eval gen_inits_of[0];
        return;
    };
    mut expr[oi] = 0;
    limit[][oi < sema_module_count[]][oi += 1] {
        eval gen_inits_of[sema_order_at[oi]];
    };
}

// one module's initialization: non-constant global initializers and
// mixed-mode top-level statements, in text order
declare func[gen_inits_of(gm[int])] return[void] {
    mut expr[it] = qword[sema_module_prog[gm] + NA];
    limit[][it != 0][] {
        if[qword[it] == N_BIND && qword[it + ND] != 0 && qword[qword[qword[it + NSYM] + STYPE]] != TY_SYM && global_is_static[it] == 0] {
            expr[gs] = qword[it + NSYM];
            eval gen_init[iaddr[global_sym[gs]], qword[gs + STYPE], qword[it + ND]];
        } elif[is_top_stmt[it] == 1 && G_term == 0] {
            eval gen_stmt[it];
        };
        op set[it] = qword[it + NNEXT];
    };
}

// a module compiled alone (book 18.12): its initialization as a function
// the root's main calls in import order
declare func[gen_unit_init()] return[void] {
    op set[G_fb] = buf_new[4096];
    op set[G_ab] = buf_new[512];
    op set[G_tmp] = 0;
    op set[G_lbl] = 0;
    op set[G_term] = 0;
    op set[G_loopd] = 0;
    op set[G_gmain] = 0;
    op set[G_curfn] = 0;
    op set[G_ndefer] = 0;
    op set[G_depth] = 0;
    op set[G_gret] = ty_void[];
    expr[h] = G_funcs;
    eval buf_cstr[h, "pub func void @"];
    eval buf_cstr[h, sema_module_sym[0]];
    eval buf_cstr[h, ".__init() {\n@entry:\n"];
    eval gen_inits_of[0];
    if[G_term == 0] {
        eval ln[];
        eval e["ret void\n"];
    };
    eval buf_mem[h, buf_data[G_ab], buf_len[G_ab]];
    eval buf_mem[h, buf_data[G_fb], buf_len[G_fb]];
    eval buf_cstr[h, "}\n\n"];
}

// "<name>." for string-literal symbols
declare func[cat_dot(nm[ptr])] return[ptr] {
    expr[b] = buf_new[32];
    eval buf_cstr[b, nm];
    eval buf_byte[b, 46];
    return buf_cstr_copy[b];
}

// call the hooks of one kind (1 before, 2 after) around step `tg` that the
// timeline does not list; each hook is a step with hooks of its own
declare func[gen_hooks(tg[ptr], kind[int])] return[void] {
    mut expr[i] = 0;
    limit[][i < sema_hook_count[]][i += 1] {
        expr[hf] = sema_hook_fn[i];
        if[sema_hook_kind[i] == kind && sema_hook_target[i] == tg && (sema_timeline[] == 0 || timeline_pos[hf] < 0)] {
            eval gen_hooks[hf, 1];
            expr[hrt] = qword[hf + NTY];
            eval ln[];
            if[hrt != 0 && qword[hrt] != TY_VOID] {
                eval ev[tmp[]];
                eval e[" = call "];
                eval e[param_sig[hrt]];
                eval e[" @"];
            } else {
                eval e["call void @"];
            };
            eval e[func_sym[hf, 0]];
            eval e["()\n"];
            eval gen_hooks[hf, 2];
        };
    };
}

// pub func i64 @main(): initialization, then the timeline, or the before
// hooks, the user's main, and the after hooks; main's i64 is the exit code
declare func[gen_entry()] return[void] {
    op set[G_fb] = buf_new[4096];
    op set[G_ab] = buf_new[512];
    op set[G_tmp] = 0;
    op set[G_lbl] = 0;
    op set[G_term] = 0;
    op set[G_loopd] = 0;
    op set[G_gmain] = 1;
    op set[G_curfn] = 0;
    op set[G_ndefer] = 0;
    op set[G_depth] = 0;
    op set[G_gret] = ty_i64[];
    expr[h] = G_funcs;
    eval buf_cstr[h, "pub func i64 @main(i64 %argc, ptr(ptr(u8)) %argv) {\n@entry:\n"];
    eval buf_cstr[h, "    call void @__sigma_args_set(i64 %argc, ptr(ptr(u8)) %argv)\n"];
    expr[zk] = sema_zork_entry[];
    if[zk != 0] {
        // a zork handler takes over the runtime's panic path (book 23.9)
        expr[zf] = tmp[];
        eval ln[];
        eval ev[zf];
        eval e[" = copy ptr(func) @"];
        eval e[func_sym[zk, 0]];
        eval e["\n"];
        eval ln[];
        eval e["store ptr(func) "];
        eval ev[zf];
        eval e[", ptr(ptr(func)) @__sigma_zork_fn\n"];
    };
    eval gen_module_inits[];
    mut expr[code] = imm[ty_i64[], 0];
    expr[tl] = sema_timeline[];
    expr[um] = sema_main_decl[];
    if[tl != 0] {
        mut expr[st] = qword[qword[tl + NA] + NA];
        limit[][st != 0 && G_term == 0][] {
            expr[sd] = call_target_decl[st];
            if[sd != 0] {
                eval gen_hooks[sd, 1];
            };
            eval gen_stmt[st];
            if[sd != 0] {
                eval gen_hooks[sd, 2];
            };
            op set[st] = qword[st + NNEXT];
        };
    } elif[um != 0 && G_term == 0] {
        eval gen_hooks[um, 1];
        eval ln[];
        // a user main[argc, argv] gets them from the wrapper
        mut expr[uargs] = buf_new[96];
        if[qword[um + NC] != 0] {
            expr[ua1] = qword[qword[qword[um + NC] + NNEXT] + NE];
            eval buf_cstr[uargs, "i64 %argc, "];
            eval buf_cstr[uargs, param_sig[qword[ua1 + STYPE]]];
            eval buf_cstr[uargs, " %argv"];
        };
        if[qword[qword[um + NTY]] == TY_VOID] {
            eval e["call void @__sigma_user_main("];
            eval buf_mem[G_fb, buf_data[uargs], buf_len[uargs]];
            eval e[")\n"];
        } else {
            op set[code] = tmp[];
            eval ev[code];
            eval e[" = call i64 @__sigma_user_main("];
            eval buf_mem[G_fb, buf_data[uargs], buf_len[uargs]];
            eval e[")\n"];
        };
        eval gen_hooks[um, 2];
    };
    if[G_term == 0] {
        eval ln[];
        eval e["ret i64 "];
        eval ev[code];
        eval e["\n"];
    };
    eval buf_mem[h, buf_data[G_ab], buf_len[G_ab]];
    eval buf_mem[h, buf_data[G_fb], buf_len[G_fb]];
    eval buf_cstr[h, "}\n\n"];
}

// take[place]: the old value, null left behind; swap[place, v]: the old
// value, v stored (book 5.10)
declare func[gen_take_swap(n[ptr], ak[int])] return[int] {
    expr[place] = qword[n + NB];
    expr[t] = qword[n + NTY];
    expr[pa] = gen_addr[place];
    mut expr[old] = 0;
    if[ty_is_agg[t] == 1] {
        op set[old] = slot[t];
        eval gen_copy[old, pa, t];
    } else {
        op set[old] = iload[t, pa];
    };
    if[ak == AK_SWAP] {
        expr[nv] = gen_value_as[qword[place + NNEXT], t];
        eval store_payload[pa, nv, t];
        return old;
    };
    if[qword[t] == TY_UNION] {
        expr[nvar] = union_find_type[t, ty_null[]];
        eval gen_zero[pa, t];
        if[nvar != 0] {
            eval union_set_tag[pa, t, qword[nvar + VIDX]];
        };
    } else {
        eval istore[t, imm[t, 0], pa];
    };
    return old;
}

// store each old[expr] of a postcondition into its capture slot
declare func[gen_old_captures(n[ptr])] return[void] {
    if[n == 0] {
        return;
    };
    expr[k] = qword[n];
    if[k == N_APPLY && qword[n + NF] == AK_OLD] {
        expr[cs] = qword[n + NE];
        expr[ct] = qword[n + NTY];
        eval declare_local[cs];
        eval store_payload[sym_slot[cs], gen_value_as[qword[n + NB], ct], ct];
        return;
    };
    if[k == N_BINARY] {
        eval gen_old_captures[qword[n + NB]];
        eval gen_old_captures[qword[n + NC]];
    } elif[k == N_UNARY] {
        eval gen_old_captures[qword[n + NB]];
    } elif[k == N_AS || k == N_EVALEXPR || k == N_MEMBER] {
        eval gen_old_captures[qword[n + NA]];
    } elif[k == N_APPLY] {
        mut expr[a] = qword[n + NB];
        limit[][a != 0][] {
            eval gen_old_captures[a];
            op set[a] = qword[a + NNEXT];
        };
    };
}

// loop invariants (book 17.8): at the header, so on entry and after each
// iteration; a failure stops with R011
declare func[gen_loop_invariants(s[ptr])] return[void] {
    mut expr[c] = qword[s + NCON];
    limit[][c != 0][] {
        expr[pv] = gen_expr[qword[c + NC]];
        eval check_trap[i2["xor", ty_bool[], pv, imm[ty_bool[], 1]], "__sigma_panic_contract"];
        op set[c] = qword[c + NNEXT];
    };
}

// ── mathematical types (book 2.2.3) ─────────────────────────────────────

// the address of flat element i of an array value at base
declare func[flat_at(at0[int], et[ptr], i[int])] return[int] {
    return union_typed_addr[ioffset[at0, imm[ty_i64[], i * ty_size[et]]], et];
}

declare func[gen_math_binary(n[ptr])] return[int] {
    expr[mode] = qword[n + NF];
    expr[o] = qword[n + NA];
    expr[t] = qword[n + NTY];
    expr[l] = qword[n + NB];
    expr[r] = qword[n + NC];
    expr[et] = ty_scalar[t];
    expr[res] = slot[t];
    expr[cnt] = ty_flat_count[t];
    if[mode == 1 || mode == 2 || mode == 3] {
        mut expr[lv] = 0;
        mut expr[rv] = 0;
        if[mode == 2] {
            op set[lv] = gen_value_as[l, et];
            op set[rv] = gen_expr[r];
        } elif[mode == 3] {
            op set[lv] = gen_expr[l];
            op set[rv] = gen_value_as[r, et];
        } else {
            op set[lv] = gen_expr[l];
            op set[rv] = gen_expr[r];
        };
        mut expr[i] = 0;
        limit[][i < cnt][i += 1] {
            mut expr[x] = lv;
            mut expr[y] = rv;
            if[mode != 2] {
                op set[x] = iload[et, flat_at[lv, et, i]];
            };
            if[mode != 3] {
                op set[y] = iload[et, flat_at[rv, et, i]];
            };
            eval istore[et, gen_arith[o, et, x, y], flat_at[res, et, i]];
        };
        return res;
    };
    expr[a] = gen_expr[l];
    expr[b] = gen_expr[r];
    expr[lt] = qword[l + NTY];
    expr[rows] = qword[lt + TB];
    expr[inner] = qword[qword[lt + TA] + TB];
    mut expr[cols] = 1;
    if[mode == 4] {
        op set[cols] = qword[qword[qword[r + NTY] + TA] + TB];
    };
    mut expr[i] = 0;
    limit[][i < rows][i += 1] {
        mut expr[j] = 0;
        limit[][j < cols][j += 1] {
            mut expr[acc] = 0 - 1;
            mut expr[kk] = 0;
            limit[][kk < inner][kk += 1] {
                expr[x] = iload[et, flat_at[a, et, i * inner + kk]];
                mut expr[bi] = kk;
                if[mode == 4] {
                    op set[bi] = kk * cols + j;
                };
                expr[y] = iload[et, flat_at[b, et, bi]];
                expr[pr] = gen_arith[T_STAR, et, x, y];
                if[acc < 0] {
                    op set[acc] = pr;
                } else {
                    op set[acc] = gen_arith[T_PLUS, et, acc, pr];
                };
            };
            if[acc < 0] {
                op set[acc] = imm[et, 0];
            };
            eval istore[et, acc, flat_at[res, et, i * cols + j]];
        };
    };
    return res;
}

declare func[gen_math_builtin(n[ptr])] return[int] {
    expr[which] = qword[n + NE];
    expr[a] = qword[n + NB];
    expr[at] = qword[a + NTY];
    expr[et] = ty_scalar[at];
    expr[av] = gen_expr[a];
    if[which == 4] {
        // transpose
        expr[t] = qword[n + NTY];
        expr[res] = slot[t];
        expr[rows] = qword[at + TB];
        expr[cols] = qword[qword[at + TA] + TB];
        mut expr[i] = 0;
        limit[][i < rows][i += 1] {
            mut expr[j] = 0;
            limit[][j < cols][j += 1] {
                eval istore[et, iload[et, flat_at[av, et, i * cols + j]], flat_at[res, et, j * rows + i]];
            };
        };
        return res;
    };
    expr[cnt] = qword[at + TB];
    if[which == 3] {
        // norm: the square root of v . v
        mut expr[acc] = imm_text[et, "0.0", 3];
        mut expr[i] = 0;
        limit[][i < cnt][i += 1] {
            expr[x] = iload[et, flat_at[av, et, i]];
            op set[acc] = gen_arith[T_PLUS, et, acc, gen_arith[T_STAR, et, x, x]];
        };
        expr[d] = tmp[];
        eval ln[];
        eval ev[d];
        eval e[" = call f64 @__sigma_sqrt_f64(f64 "];
        eval ev[acc];
        eval e[")\n"];
        return d;
    };
    expr[bv] = gen_expr[qword[a + NNEXT]];
    if[which == 2] {
        // cross: (a1 b2 - a2 b1, a2 b0 - a0 b2, a0 b1 - a1 b0)
        expr[res] = slot[at];
        mut expr[c] = 0;
        limit[][c < 3][c += 1] {
            expr[p] = (c + 1) % 3;
            expr[q] = (c + 2) % 3;
            expr[x1] = gen_arith[T_STAR, et, iload[et, flat_at[av, et, p]], iload[et, flat_at[bv, et, q]]];
            expr[x2] = gen_arith[T_STAR, et, iload[et, flat_at[av, et, q]], iload[et, flat_at[bv, et, p]]];
            eval istore[et, gen_arith[T_MINUS, et, x1, x2], flat_at[res, et, c]];
        };
        return res;
    };
    // dot
    mut expr[acc] = 0 - 1;
    mut expr[i] = 0;
    limit[][i < cnt][i += 1] {
        expr[pr] = gen_arith[T_STAR, et, iload[et, flat_at[av, et, i]], iload[et, flat_at[bv, et, i]]];
        if[acc < 0] {
            op set[acc] = pr;
        } else {
            op set[acc] = gen_arith[T_PLUS, et, acc, pr];
        };
    };
    if[acc < 0] {
        return imm[et, 0];
    };
    return acc;
}

// complex + - * / == != (book 6.x, 7.5); parts are f64 fields 0 and 1
declare func[gen_complex_binary(n[ptr])] return[int] {
    expr[o] = qword[n + NA];
    expr[l] = qword[n + NB];
    expr[ct] = qword[l + NTY];
    expr[f] = ty_f64[];
    expr[av] = gen_expr[l];
    expr[bv] = gen_expr[qword[n + NC]];
    expr[a] = iload[f, ifield[ct, av, 0]];
    expr[b] = iload[f, ifield[ct, av, 1]];
    expr[c] = iload[f, ifield[ct, bv, 0]];
    expr[d] = iload[f, ifield[ct, bv, 1]];
    if[o == T_EQEQ || o == T_NE] {
        expr[e1] = iconv["zext", ty_bool[], i2["ceq", f, a, c], ty_i64[]];
        expr[e2] = iconv["zext", ty_bool[], i2["ceq", f, b, d], ty_i64[]];
        expr[both] = i2["and", ty_i64[], e1, e2];
        if[o == T_EQEQ] {
            return i2["cne", ty_i64[], both, imm[ty_i64[], 0]];
        };
        return i2["ceq", ty_i64[], both, imm[ty_i64[], 0]];
    };
    mut expr[re] = 0;
    mut expr[im] = 0;
    if[o == T_PLUS] {
        op set[re] = i2["add", f, a, c];
        op set[im] = i2["add", f, b, d];
    } elif[o == T_MINUS] {
        op set[re] = i2["sub", f, a, c];
        op set[im] = i2["sub", f, b, d];
    } elif[o == T_STAR] {
        // (a + bi)(c + di) = (ac - bd) + (ad + bc)i
        op set[re] = i2["sub", f, i2["mul", f, a, c], i2["mul", f, b, d]];
        op set[im] = i2["add", f, i2["mul", f, a, d], i2["mul", f, b, c]];
    } else {
        // (a + bi)/(c + di) = ((ac + bd) + (bc - ad)i) / (c^2 + d^2)
        expr[den] = i2["add", f, i2["mul", f, c, c], i2["mul", f, d, d]];
        op set[re] = i2["div", f, i2["add", f, i2["mul", f, a, c], i2["mul", f, b, d]], den];
        op set[im] = i2["div", f, i2["sub", f, i2["mul", f, b, c], i2["mul", f, a, d]], den];
    };
    expr[rs] = slot[ct];
    eval istore[f, re, ifield[ct, rs, 0]];
    eval istore[f, im, ifield[ct, rs, 1]];
    return rs;
}

// { type_id, addr } for a value of type t stored at `at`
declare func[make_any(at[int], t[ptr])] return[int] {
    expr[sl] = slot[ty_any[]];
    eval istore[ty_i64[], imm[ty_i64[], ty_any_id[t]], ifield[ty_any[], sl, 0]];
    eval istore[ty_rawptr[], at, ifield[ty_any[], sl, 1]];
    return sl;
}

// is an @asm / @sigil architecture name this target's?
declare func[raw_arch_here(arch[ptr])] return[int] {
    if[arch_alias_match[arch] == 1] {
        return 1;
    };
    if[G_target != 0 && range_is[qword[arch + NA], qword[arch + NB], G_target] == 1] {
        return 1;
    };
    if[G_target == 0 && (range_is[qword[arch + NA], qword[arch + NB], "x86_64"] == 1 || range_is[qword[arch + NA], qword[arch + NB], "amd64"] == 1)] {
        return 1;
    };
    return 0;
}

// a literal str's bytes on stdout
declare func[out_lit(txt[ptr])] return[void] {
    expr[sn] = fe_alloc[NODE_SIZE];
    expr[q] = buf_new[16];
    eval buf_byte[q, 34];
    eval buf_cstr[q, txt];
    eval buf_byte[q, 34];
    op set[qword[sn]] = N_STR;
    op set[qword[sn + NA]] = buf_cstr_copy[q];
    op set[qword[sn + NB]] = buf_len[q];
    op set[qword[sn + NTY]] = ty_str[];
    expr[sv] = gen_string[sn, ty_str[]];
    expr[dp] = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
    expr[dl] = iload[ty_i64[], ifield[ty_str[], sv, 1]];
    expr[dp8] = tmp[];
    eval ln[];
    eval ev[dp8];
    eval e[" = bitcast ptr(void) "];
    eval ev[dp];
    eval e[" to ptr(u8)\n"];
    eval ln[];
    eval e["call void @__sigma_out_str(ptr(u8) "];
    eval ev[dp8];
    eval e[", i64 "];
    eval ev[dl];
    eval e[")\n"];
}

// an integer wider than 64 bits in decimal: digits by repeated division
// in its own width (sigil's limb band, book 29.14)
declare func[gen_out_wide(h[int], t[ptr])] return[void] {
    expr[bits] = qword[t + TA];
    expr[ut] = ty_int[bits, 0];
    expr[msl] = slot[ut];
    if[qword[t + TB] == 1] {
        expr[neg] = i2["cslt", t, h, imm[t, 0]];
        expr[ln_] = label[];
        expr[lp] = label[];
        expr[lj] = label[];
        eval jnz[neg, ln_, lp];
        eval place_label[ln_];
        eval out_lit["-"];
        expr[mag] = i2["sub", t, imm[t, 0], h];
        eval istore[ut, iconv["bitcast", t, mag, ut], msl];
        eval jmp[lj];
        eval place_label[lp];
        eval istore[ut, iconv["bitcast", t, h, ut], msl];
        eval jmp[lj];
        eval place_label[lj];
    } else {
        eval istore[ut, h, msl];
    };
    expr[cap] = bits / 3 + 2;
    expr[bt] = ty_array[ty_u8[], cap];
    expr[bsl] = slot[bt];
    expr[psl] = slot[ty_i64[]];
    eval istore[ty_i64[], imm[ty_i64[], cap], psl];
    expr[lloop] = label[];
    expr[ldone] = label[];
    eval jmp[lloop];
    eval place_label[lloop];
    expr[mv] = iload[ut, msl];
    expr[q] = i2["udiv", ut, mv, imm[ut, 10]];
    expr[r] = i2["urem", ut, mv, imm[ut, 10]];
    expr[d] = iconv["trunc", ut, r, ty_u8[]];
    expr[ch] = i2["add", ty_u8[], d, imm[ty_u8[], 48]];
    expr[pos] = i2["sub", ty_i64[], iload[ty_i64[], psl], imm[ty_i64[], 1]];
    eval istore[ty_i64[], pos, psl];
    eval istore[ty_u8[], ch, ioffset[bsl, pos]];
    eval istore[ut, q, msl];
    eval jnz[i2["cne", ut, q, imm[ut, 0]], lloop, ldone];
    eval place_label[ldone];
    expr[fp] = iload[ty_i64[], psl];
    expr[dp] = ioffset[bsl, fp];
    expr[dl] = i2["sub", ty_i64[], imm[ty_i64[], cap], fp];
    expr[dp8] = tmp[];
    eval ln[];
    eval ev[dp8];
    eval e[" = bitcast ptr(void) "];
    eval ev[dp];
    eval e[" to ptr(u8)\n"];
    eval ln[];
    eval e["call void @__sigma_out_str(ptr(u8) "];
    eval ev[dp8];
    eval e[", i64 "];
    eval ev[dl];
    eval e[")\n"];
}

// complex as a+bi / a-bi
declare func[gen_out_complex(h[int], t[ptr])] return[void] {
    expr[re] = iload[ty_f64[], ifield[t, h, 0]];
    expr[im] = iload[ty_f64[], ifield[t, h, 1]];
    eval call_void1["__sigma_out_f64", ty_f64[], re];
    expr[lp] = label[];
    expr[lj] = label[];
    eval jnz[i2["csge", ty_f64[], im, imm_text[ty_f64[], "0.0", 3]], lp, lj];
    eval place_label[lp];
    eval out_lit["+"];
    eval jmp[lj];
    eval place_label[lj];
    eval call_void1["__sigma_out_f64", ty_f64[], im];
    eval out_lit["i"];
}
