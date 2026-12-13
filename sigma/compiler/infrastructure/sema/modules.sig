// infrastructure/sema/modules — the module table of semantic analysis: per-module
// symbols, mode, extension, program and the dependency order.

use[buf_cstr, buf_cstr_copy, buf_int, buf_new, byte_of, cstr_addr, cstr_at, cstr_eq, fe_alloc, fe_grow from rt];
use[gget_G_modprog, gset_G_modprog from sigma::compiler::core::hooks];
use[gget_G_cv from sigma::compiler::core::hooks];
use[zork_lang_module from sigma::compiler::features::zork::check];

mut G_modmode: i64 = 0; // 0 mixed, 1 classic, 2 functional
mut G_modsym: i64  = 0; // sigIL symbol prefixes (unique)
mut G_modname: i64 = 0; // C-string namespace names
mut G_norder: i64  = 0;
mut G_modext: i64  = 0; // 1 a module read from its interface, 2 a C header's module
mut G_modscr: i64  = 0; // 1 a SigScript (.sigs) module
mut G_unit: i64    = 0; // separate compilation (book 18.12): 0 whole program, 1 a module, 2 the root
mut G_order: i64   = 0; // module ids in import order, dependencies first
mut G_nmod: i64    = 0;
mut G_modcap: i64  = 0; // capacity shared by all semantic module-indexed arrays
mut G_stores: i64  = 0; // TY_LIST of store declarations (layout order)

// The module ID remains the source ID. All parallel semantic tables grow
// together so every registered source ID has valid metadata storage.
const MOD_CAP_INITIAL: i64 = 64;

func sema_ensure_modcap[need: i64] {
    if[G_modcap == 0] {
        set G_modcap = MOD_CAP_INITIAL;
        set G_modext = fe_alloc[G_modcap *% 8];
        gset_G_modprog[fe_alloc[G_modcap *% 8]];
        set G_modname = fe_alloc[G_modcap *% 8];
        set G_modmode = fe_alloc[G_modcap *% 8];
        set G_modsym  = fe_alloc[G_modcap *% 8];
        set G_modscr  = fe_alloc[G_modcap *% 8];
    };
    limit[G_modcap < need] {
        expr old_bytes = G_modcap *% 8;
        set G_modext   = fe_grow[G_modext, old_bytes];
        gset_G_modprog[fe_grow[gget_G_modprog[], old_bytes]];
        set G_modname = fe_grow[G_modname, old_bytes];
        set G_modmode = fe_grow[G_modmode, old_bytes];
        set G_modsym  = fe_grow[G_modsym, old_bytes];
        set G_modscr  = fe_grow[G_modscr, old_bytes];
        set G_modcap  = G_modcap *% 2;
    };
}

export func sema_const_value[] return[i64] {
    return gget_G_cv[];
}

export func sema_stores[] return[i64] {
    return G_stores;
}

// sema_add_module(program, namespace name) -> module id; modules are added
// in source-id order (the root first), so module id = source id
export func sema_add_module[prog: i64, name_text: cstr] return[i64] {
    expr name = cstr_addr[name_text];
    @unsafe {
        expr id = G_nmod;
        sema_ensure_modcap[id +% 1];
        set deref[bitcast[gget_G_modprog[] +% id *% 8, rawptr], i64] = prog;
        set deref[bitcast[G_modname +% id *% 8, rawptr], i64]        = name;
        // two modules may share a name (lib/util.sig under two roots): the
        // later one's symbols get the module id as well
        set deref[bitcast[G_modsym +% id *% 8, rawptr], i64] = name;
        mut j: i64                                           = 0;
        limit[j < id][j +%= 1] {
            if[cstr_eq[deref[bitcast[G_modname +% j *% 8, rawptr], i64], name_text] == 1] {
                expr b = buf_new[32];
                buf_cstr[b, name_text];
                buf_cstr[b, ".m"];
                buf_int[b, id];
                set deref[bitcast[G_modsym +% id *% 8, rawptr], i64] = buf_cstr_copy[b];
            };
        };
        set G_nmod = id +% 1;
        // its @zork declarations join Zork's tables (features/zork/check)
        zork_lang_module[prog];
        return id;
    };
}

export func sema_module_sym[m: i64] return[cstr] {
    @unsafe {
        return cstr_at[deref[bitcast[G_modsym +% m *% 8, rawptr], i64]];
    };
}

// the program's root module has no symbol prefix; a module compiled on
// its own (book 18.12) has its canonical name
export func sema_set_module_sym[m: i64, ms_text: cstr] {
    expr ms = cstr_addr[ms_text];
    @unsafe {
        set deref[bitcast[G_modsym +% m *% 8, rawptr], i64] = ms;
    };
}

// does module m's symbols carry a module prefix?
export func sema_module_prefixed[m: i64] return[i64] {
    @unsafe {
        expr ms = deref[bitcast[G_modsym +% m *% 8, rawptr], i64];
        if[ms == 0 || byte_of[ms] == 0] {
            return 0;
        };
        return 1;
    };
}

export func sema_set_unit[k: i64] {
    set G_unit = k;
}

export func sema_unit[] return[i64] {
    return G_unit;
}

export func sema_set_module_ext[m: i64, k: i64] {
    @unsafe {
        set deref[bitcast[G_modext +% m *% 8, rawptr], i64] = k;
    };
}

export func sema_module_ext[m: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_modext +% m *% 8, rawptr], i64];
    };
}

// module m is a SigScript (.sigs): its exports are module API, not C
// symbols, so they carry the module prefix like its other functions
export func sema_set_module_script[m: i64, on: i64] {
    @unsafe {
        if[G_modscr != 0 && m >= 0 && m < G_modcap] {
            set deref[bitcast[G_modscr +% m *% 8, rawptr], i64] = on;
        };
    };
}

export func sema_module_script[m: i64] return[i64] {
    @unsafe {
        if[G_modscr == 0 || m < 0 || m >= G_modcap] {
            return 0;
        };
        return deref[bitcast[G_modscr +% m *% 8, rawptr], i64];
    };
}

export func sema_module_mode[m: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_modmode +% m *% 8, rawptr], i64];
    };
}

export func sema_module_count[] return[i64] {
    return G_nmod;
}

export func sema_module_prog[m: i64] return[i64] {
    @unsafe {
        return deref[bitcast[gget_G_modprog[] +% m *% 8, rawptr], i64];
    };
}

export func sema_module_name[m: i64] return[cstr] {
    @unsafe {
        return cstr_at[deref[bitcast[G_modname +% m *% 8, rawptr], i64]];
    };
}

// the import order (book 18.6): a topological order of the import graph,
// each module after the modules it imports; the driver supplies it
export func sema_set_order[ord: i64, n: i64] {
    set G_order  = ord;
    set G_norder = n;
}

// the i-th module in import order (module ids when no order was given)
export func sema_order_at[i: i64] return[i64] {
    @unsafe {
        if[G_norder != G_nmod || G_order == 0] {
            return i;
        };
        return deref[bitcast[G_order +% i *% 8, rawptr], i64];
    };
}

// shared state: reads of G_stores from other modules
export func gget_G_stores[] return[i64] {
    return G_stores;
}

export func gset_G_stores[v: i64] {
    set G_stores = v;
}

// shared state: reads of G_nmod from other modules
export func gget_G_nmod[] return[i64] {
    return G_nmod;
}

// shared state: reads of G_unit from other modules
export func gget_G_unit[] return[i64] {
    return G_unit;
}

// shared state: reads of G_modext from other modules
export func gget_G_modext[] return[i64] {
    return G_modext;
}

// shared state: reads of G_modmode from other modules
export func gget_G_modmode[] return[i64] {
    return G_modmode;
}
