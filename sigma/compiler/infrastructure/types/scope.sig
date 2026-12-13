// infrastructure/types/scope — symbols, packages, module export tables and the local
// scope stack.

use[
    F_INTERNAL,
    F_PRIVATE,
    OPT_INTERNALS,
    SF_EXPORTED,
    SK_ALIAS,
    SK_LOCAL,
    SK_NS,
    SK_PARAM,
    SYM_SIZE,
    TY_ERROR,
    VAR_SIZE,
    from defs
];
use[
    byte_at,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    fe_grow,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    mem_hash,
    opt_on,
    from rt
];
use[node_flags from node];
use[as_sym, as_ty, as_variant, sym_h, sym_none, sym_some, symbol, ty_h from records];
use[assignable, gget_G_lhash from sigma::compiler::core::hooks];

// module id -> source (or interface) path; visibility uses G_tmodpkg instead
mut G_tmodpath: i64     = 0;
mut G_tmodpkg: i64      = 0; // source-module ID -> explicit package ID (0: no package)
mut G_tmodpkgnext: i64  = 0; // source-module ID -> next member in its package (+1)
mut G_tmodcap: i64      = 0;
mut G_tmodagg: i64      = 0; // module ID -> 1 for a directory package's aggregate module
mut G_tmodowner: i64    = 0; // member module ID -> its aggregate's ID + 1
mut G_aggfirst: i64     = 0; // aggregate ID -> first member ID + 1
mut G_agglast: i64      = 0; // aggregate ID -> last member ID + 1
mut G_aggnext: i64      = 0; // member ID -> next member ID + 1
mut G_pkgkeys: i64      = 0; // interned package names, package ID is index + 1
mut G_pkghead: i64      = 0; // package ID -> first source-module ID (+1)
mut G_pkgtail: i64      = 0; // package ID -> last source-module ID (+1)
mut G_pkgcount: i64     = 0; // package ID -> number of source modules
mut G_npkg: i64         = 0;
mut G_pkgcap: i64       = 0;
mut G_curmod: i64       = 0; // module whose declarations are being resolved
mut G_scope: i64        = 0; // innermost local symbol
mut G_globals: i64      = 0; // GHASH buckets of symbols
mut G_suggest_skip: i64 = 0; // a symbol being initialized: never suggest it to itself

const LHASH: i64 = 1024;
const GHASH: i64 = 4096;

export func sym_new[kind: i64, name: i64, nlen: i64, ty: i64, decl: i64] return[ptr[symbol]] {
    expr s     = as_sym[fe_alloc[SYM_SIZE]];
    set s.kind = kind;
    set s.name = name;
    set s.len  = nlen;
    set s.ty   = as_ty[ty];
    set s.decl = decl;
    return s;
}

func types_ensure_modcap[need: i64] {
    if[G_tmodcap == 0] {
        set G_tmodcap     = 64;
        set G_tmodpath    = fe_alloc[G_tmodcap *% 8];
        set G_tmodpkg     = fe_alloc[G_tmodcap *% 8];
        set G_tmodpkgnext = fe_alloc[G_tmodcap *% 8];
        set G_tmodagg     = fe_alloc[G_tmodcap *% 8];
        set G_tmodowner   = fe_alloc[G_tmodcap *% 8];
        set G_aggfirst    = fe_alloc[G_tmodcap *% 8];
        set G_agglast     = fe_alloc[G_tmodcap *% 8];
        set G_aggnext     = fe_alloc[G_tmodcap *% 8];
    };
    limit[G_tmodcap < need] {
        expr old_bytes    = G_tmodcap *% 8;
        set G_tmodpath    = fe_grow[G_tmodpath, old_bytes];
        set G_tmodpkg     = fe_grow[G_tmodpkg, old_bytes];
        set G_tmodpkgnext = fe_grow[G_tmodpkgnext, old_bytes];
        set G_tmodagg     = fe_grow[G_tmodagg, old_bytes];
        set G_tmodowner   = fe_grow[G_tmodowner, old_bytes];
        set G_aggfirst    = fe_grow[G_aggfirst, old_bytes];
        set G_agglast     = fe_grow[G_agglast, old_bytes];
        set G_aggnext     = fe_grow[G_aggnext, old_bytes];
        set G_tmodcap     = G_tmodcap *% 2;
    };
}

func types_ensure_pkgcap[need: i64] {
    if[G_pkgcap == 0] {
        set G_pkgcap   = 8;
        set G_pkgkeys  = fe_alloc[G_pkgcap *% 8];
        set G_pkghead  = fe_alloc[G_pkgcap *% 8];
        set G_pkgtail  = fe_alloc[G_pkgcap *% 8];
        set G_pkgcount = fe_alloc[G_pkgcap *% 8];
    };
    limit[G_pkgcap < need] {
        expr old_bytes = G_pkgcap *% 8;
        set G_pkgkeys  = fe_grow[G_pkgkeys, old_bytes];
        set G_pkghead  = fe_grow[G_pkghead, old_bytes];
        set G_pkgtail  = fe_grow[G_pkgtail, old_bytes];
        set G_pkgcount = fe_grow[G_pkgcount, old_bytes];
        set G_pkgcap   = G_pkgcap *% 2;
    };
}

// Package names are interned independently of source/module IDs. This is
// deliberately separate from source IDs: a future directory package can
// own several file modules without rewriting node_src or diagnostic maps.
func types_package_intern[key_text: cstr] return[i64] {
    if[key_text == null || cstr_len[key_text] == 0] {
        return 0;
    };
    mut i: i64 = 0;
    @unsafe {
        limit[i < G_npkg][i +%= 1] {
            if[cstr_eq[deref[bitcast[G_pkgkeys +% i *% 8, rawptr], i64], key_text] == 1] {
                return i +% 1;
            };
        };
    };
    types_ensure_pkgcap[G_npkg +% 1];
    @unsafe {
        set deref[bitcast[G_pkgkeys +% G_npkg *% 8, rawptr], i64] = cstr_addr[key_text];
    };
    set G_npkg += 1;
    return G_npkg;
}

// Assign an explicit package identity to a source module. A null/empty key
// means the module does not currently participate in a shared package.
export func types_set_package[m: i64, key_text: cstr] {
    if[m < 0] {
        return;
    };
    types_ensure_modcap[m +% 1];
    expr pkg = types_package_intern[key_text];
    if[pkg == 0] {
        return;
    };
    types_ensure_pkgcap[pkg];
    @unsafe {
        expr old = deref[bitcast[G_tmodpkg +% m *% 8, rawptr], i64];
        if[old == pkg] {
            return;
        };
        // A module receives its package membership once, at source/interface
        // registration. Reassigning it would invalidate the old linked list.
        if[old != 0] {
            return;
        };
        set deref[bitcast[G_tmodpkg +% m *% 8, rawptr], i64] = pkg;
        expr tail                                            = deref[bitcast[G_pkgtail +% (pkg -% 1) *% 8, rawptr], i64];
        if[tail == 0] {
            set deref[bitcast[G_pkghead +% (pkg -% 1) *% 8, rawptr], i64] = m +% 1;
        } else {
            set deref[bitcast[G_tmodpkgnext +% (tail -% 1) *% 8, rawptr], i64] = m +% 1;
        };
        set deref[bitcast[G_pkgtail +% (pkg -% 1) *% 8, rawptr], i64] = m +% 1;
        set deref[bitcast[G_pkgcount +% (pkg -% 1) *% 8, rawptr], i64] += 1;
    };
}

// The first member and subsequent members are returned as module ID + 1
// (zero terminates). The list is deterministic source-registration order.
export func types_package_first[pkg: i64] return[i64] {
    if[pkg <= 0 || pkg > G_npkg] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[G_pkghead +% (pkg -% 1) *% 8, rawptr], i64];
    };
}

export func types_package_next[m: i64] return[i64] {
    if[m < 0 || m >= G_tmodcap || G_tmodpkgnext == 0] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[G_tmodpkgnext +% m *% 8, rawptr], i64];
    };
}

export func types_package_count[pkg: i64] return[i64] {
    if[pkg <= 0 || pkg > G_npkg] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[G_pkgcount +% (pkg -% 1) *% 8, rawptr], i64];
    };
}

// ── directory packages (book 18.6) ──────────────────────────────────────

func mi_get[a: i64, m: i64] return[i64] {
    if[m < 0 || m >= G_tmodcap || a == 0] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[a +% m *% 8, rawptr], i64];
    };
}

func mi_set[a: i64, m: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a +% m *% 8, rawptr], i64] = v;
    };
}

// module m stands for a directory package: it declares nothing itself
export func types_set_aggregate[m: i64] {
    if[m < 0] {
        return;
    };
    types_ensure_modcap[m +% 1];
    mi_set[G_tmodagg, m, 1];
}

export func types_is_aggregate[m: i64] return[i64] {
    return mi_get[G_tmodagg, m];
}

// member m joins aggregate agg (once; registration order is kept)
export func types_add_member[agg: i64, m: i64] {
    if[agg < 0 || m < 0 || m == agg] {
        return;
    };
    types_ensure_modcap[(agg +% 1) +% (m +% 1)];
    if[mi_get[G_tmodowner, m] != 0] {
        return;
    };
    mi_set[G_tmodowner, m, agg +% 1];
    expr last = mi_get[G_agglast, agg];
    if[last == 0] {
        mi_set[G_aggfirst, agg, m +% 1];
    } else {
        mi_set[G_aggnext, last -% 1, m +% 1];
    };
    mi_set[G_agglast, agg, m +% 1];
}

// an aggregate's first member, then each next one, as module ID + 1 (0 ends)
export func types_member_first[agg: i64] return[i64] {
    return mi_get[G_aggfirst, agg];
}

export func types_member_next[m: i64] return[i64] {
    return mi_get[G_aggnext, m];
}

// the aggregate a member belongs to, as ID + 1, or 0
export func types_member_owner[m: i64] return[i64] {
    return mi_get[G_tmodowner, m];
}

// a top-level declaration of module m that its package siblings see:
// declared there (not a use binding) and not private
func sibling_decl[m: i64, name: i64, nlen: i64] return[ptr[symbol]] {
    @unsafe {
        mut s: ptr[symbol] = as_sym[deref[
            bitcast[G_globals +% (mem_hash[name, nlen] & (GHASH -% 1)) *% 8, rawptr],
            i64,
        ]];
        limit[sym_some[s]] {
            if[s.module == m && s.kind != SK_ALIAS && s.kind != SK_NS && mem_eq[s.name, s.len, cstr_at[name], nlen] == 1] {
                if[s.decl != 0 && (node_flags[s.decl] & F_PRIVATE) != 0] {
                    return sym_none[];
                };
                return s;
            };
            set s = s.next;
        };
        return sym_none[];
    };
}

// the declaration a member's package siblings make under name, or 0: the
// one merged top-level namespace of a directory package
export func package_sibling_find[m: i64, name: i64, nlen: i64] return[ptr[symbol]] {
    expr owner = mi_get[G_tmodowner, m];
    if[owner == 0] {
        return sym_none[];
    };
    mut it: i64 = mi_get[G_aggfirst, owner -% 1];
    limit[it != 0] {
        if[it -% 1 != m] {
            expr s = sibling_decl[it -% 1, name, nlen];
            if[sym_some[s]] {
                return s;
            };
        };
        set it = mi_get[G_aggnext, it -% 1];
    };
    return sym_none[];
}

export func types_module_package[m: i64] return[i64] {
    if[m < 0 || m >= G_tmodcap || G_tmodpkg == 0] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[G_tmodpkg +% m *% 8, rawptr], i64];
    };
}

export func types_set_modpath[m: i64, path: i64] {
    if[m < 0] {
        return;
    };
    types_ensure_modcap[m +% 1];
    @unsafe {
        set deref[bitcast[G_tmodpath +% m *% 8, rawptr], i64] = path;
    };
}

export func same_package[a: i64, b: i64] return[i64] {
    if[a < 0 || b < 0 || a >= G_tmodcap || b >= G_tmodcap || G_tmodpkg == 0] {
        return 0;
    };
    @unsafe {
        expr pa = deref[bitcast[G_tmodpkg +% a *% 8, rawptr], i64];
        expr pb = deref[bitcast[G_tmodpkg +% b *% 8, rawptr], i64];
        if[pa != 0 && pa == pb] {
            return 1;
        };
        return 0;
    };
}

// is a member with these flags, declared in module smod, hidden from the
// current module? private: other modules; internal: other packages
export func member_hidden[flags: i64, smod: i64] return[i64] {
    if[smod == G_curmod] {
        return 0;
    };
    if[(flags & F_PRIVATE) != 0] {
        return 1;
    };
    if[(flags & F_INTERNAL) != 0 && opt_on[OPT_INTERNALS] == 0 && same_package[smod, G_curmod] == 0] {
        return 1;
    };
    return 0;
}

/*
 * the private declarations an interface names but leaves out (//@private,
 * infrastructure/iface): an importer that spells one gets C040, "not
 * public", rather than "no member". Buckets of [next, module, text, length].
 */
mut G_privs: i64 = 0;

func priv_bucket[name: i64, nlen: i64] return[i64] {
    if[G_privs == 0] {
        fe_perm_begin[];
        set G_privs = fe_alloc[256 *% 8];
        fe_perm_end[];
    };
    return G_privs +% (mem_hash[name, nlen] & 255) *% 8;
}

export func module_private_add[m: i64, name: i64, nlen: i64] {
    @unsafe {
        expr b = priv_bucket[name, nlen];
        fe_perm_begin[];
        expr e = fe_alloc[32];
        expr t = fe_alloc[nlen +% 1];
        fe_perm_end[];
        mut i: i64 = 0;
        limit[i < nlen][i +%= 1] {
            set deref[bitcast[t +% i, rawptr], u8] = byte_at[name, i] as u8;
        };
        set deref[bitcast[e, rawptr], i64]       = deref[bitcast[b, rawptr], i64];
        set deref[bitcast[e +% 8, rawptr], i64]  = m;
        set deref[bitcast[e +% 16, rawptr], i64] = t;
        set deref[bitcast[e +% 24, rawptr], i64] = nlen;
        set deref[bitcast[b, rawptr], i64]       = e;
    };
}

// does module m (an aggregate: any member) leave out a private name?
export func module_private_has[m: i64, name: i64, nlen: i64] return[i64] {
    if[G_privs == 0] {
        return 0;
    };
    @unsafe {
        mut e: i64 = deref[bitcast[priv_bucket[name, nlen], rawptr], i64];
        limit[e != 0] {
            expr em = deref[bitcast[e +% 8, rawptr], i64];
            expr same = deref[
                bitcast[
                    e +% 24,
                    rawptr,
                ],
                i64,
            ] == nlen && mem_eq[deref[bitcast[e +% 16, rawptr], i64], nlen, cstr_at[name], nlen] == 1;
            if[same && (em == m || (types_is_aggregate[m] == 1 && mi_get[G_tmodowner, em] == m +% 1))] {
                return 1;
            };
            set e = deref[bitcast[e, rawptr], i64];
        };
    };
    return 0;
}

export func set_cur_module[m: i64] {
    set G_curmod = m;
}

export func cur_module[] return[i64] {
    return G_curmod;
}

// global_find_mod(module, name, len) -> that module's symbol or 0
export func global_find_mod[m: i64, name: i64, nlen: i64] return[ptr[symbol]] {
    @unsafe {
        mut s: ptr[symbol] = as_sym[deref[
            bitcast[G_globals +% (mem_hash[name, nlen] & (GHASH -% 1)) *% 8, rawptr],
            i64,
        ]];
        limit[sym_some[s]] {
            if[s.module == m && mem_eq[s.name, s.len, cstr_at[name], nlen] == 1] {
                if[s.kind == SK_ALIAS] {
                    return as_sym[s.aux];
                };
                return s;
            };
            set s = s.next;
        };
        return sym_none[];
    };
}

/*
 * module_export(module, name, len) -> the entry of the module's export
 * table (book 20.5), or 0: one of its declarations (privacy is the
 * caller's C040), or what an `export use` binds. An `export use` entry
 * already points at the final declaration or namespace, so no chain is
 * followed; a plain `use` binding is not exported at all (book 20.8).
 */
export func module_export[m: i64, name_text: cstr, nlen: i64] return[ptr[symbol]] {
    expr name = cstr_addr[name_text];
    if[mi_get[G_tmodagg, m] != 0] {
        // a directory package: its members' export tables, merged (a
        // private member is skipped while another member may export it)
        mut hidden: ptr[symbol] = sym_none[];
        mut it: i64             = mi_get[G_aggfirst, m];
        limit[it != 0] {
            expr s = module_export[it -% 1, name_text, nlen];
            if[sym_some[s]] {
                if[s.kind == SK_NS || s.decl == 0 || (node_flags[s.decl] & F_PRIVATE) == 0] {
                    return s;
                };
                if[!sym_some[hidden]] {
                    set hidden = s;
                };
            };
            set it = mi_get[G_aggnext, it -% 1];
        };
        return hidden;
    };
    @unsafe {
        mut s: ptr[symbol] = as_sym[deref[
            bitcast[G_globals +% (mem_hash[name, nlen] & (GHASH -% 1)) *% 8, rawptr],
            i64,
        ]];
        limit[sym_some[s]] {
            if[s.module == m && mem_eq[s.name, s.len, name_text, nlen] == 1] {
                if[s.kind == SK_ALIAS || s.kind == SK_NS] {
                    if[(s.flags & SF_EXPORTED) == 0] {
                        return sym_none[];
                    };
                    if[s.kind == SK_ALIAS] {
                        return as_sym[s.aux];
                    };
                };
                return s;
            };
            set s = s.next;
        };
        return sym_none[];
    };
}

// the namespace through which the current module reaches an imported
// module that exports `name`, or 0: the hint of C020 for a bare name
// that needs its module (book 11.3, 19.3)
export func ns_exporting[name: i64, nlen: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < GHASH][i +%= 1] {
            mut s: ptr[symbol] = as_sym[deref[bitcast[G_globals +% i *% 8, rawptr], i64]];
            limit[sym_some[s]] {
                if[s.kind == SK_NS && s.module == G_curmod && sym_some[module_export[s.aux, cstr_at[name], nlen]]] {
                    return sym_h[s];
                };
                set s = s.next;
            };
        };
        return 0;
    };
}

// ── spelling suggestions ────────────────────────────────────────────────

// are the two name ranges one substitution, adjacent swap, insertion or
// deletion apart? (the common typo, without allocating)
export func name_one_edit[p: i64, n: i64, q: i64, m: i64] return[i64] {
    if[n == m] {
        mut d0: i64    = 0 -% 1;
        mut diffs: i64 = 0;
        mut i: i64     = 0;
        limit[i < n][i +%= 1] {
            if[byte_at[p, i] != byte_at[q, i]] {
                if[diffs == 0] {
                    set d0 = i;
                };
                set diffs += 1;
            };
        };
        if[diffs == 1] {
            return 1;
        };
        if[diffs == 2 && d0 +% 1 < n && byte_at[p, d0] == byte_at[q, d0 +% 1] && byte_at[p, d0 +% 1] == byte_at[q, d0]] {
            return 1;
        };
        return 0;
    };
    mut lp: i64 = p;
    mut ln: i64 = n;
    mut sp: i64 = q;
    mut sn: i64 = m;
    if[m == n +% 1] {
        set lp = q;
        set ln = m;
        set sp = p;
        set sn = n;
    } elif[n != m +% 1] {
        return 0;
    };
    mut i: i64       = 0;
    mut j: i64       = 0;
    mut skipped: i64 = 0;
    limit[i < ln && j < sn] {
        if[byte_at[lp, i] == byte_at[sp, j]] {
            set i += 1;
            set j += 1;
        } else {
            if[skipped == 1] {
                return 0;
            };
            set skipped = 1;
            set i += 1;
        };
    };
    return 1;
}

// the symbol whose initializer is being checked, or 0: its own name is not
// a did-you-mean candidate (x * y must not become x * f)
export func suggest_skip[s: ptr[symbol]] {
    set G_suggest_skip = sym_h[s];
}

/*
 * does symbol s hold a value of a type that fits want? Zork ranks repairs by
 * it (TADS 3's verify ranks: a reading that makes sense beats one that only
 * looks close). 0 when want is unknown or the type is not known yet.
 */
export func sym_fits[s: ptr[symbol], want: i64] return[i64] {
    if[want == 0 || !sym_some[s]] {
        return 0;
    };
    expr t = ty_h[s.ty];
    if[t == 0 || as_ty[t].kind == TY_ERROR || as_ty[want].kind == TY_ERROR] {
        return 0;
    };
    return assignable[t, want];
}

/*
 * did-you-mean ranked by fit: every name one edit from (name, nlen) is a
 * candidate. One whose type fits want beats one that does not; between equal
 * fits a local beats a module-level name, and the innermost local wins.
 */
export func suggest_want[name: i64, nlen: i64, want: i64] return[i64] {
    @unsafe {
        mut best: i64      = 0;
        mut rank: i64      = 0;
        mut s: ptr[symbol] = as_sym[G_scope];
        limit[sym_some[s]] {
            if[sym_h[s] != G_suggest_skip && name_one_edit[name, nlen, s.name, s.len] == 1] {
                expr r = 2 +% sym_fits[s, want] *% 2;
                if[r > rank] {
                    set best = sym_h[s];
                    set rank = r;
                };
            };
            set s = s.next;
        };
        if[rank >= 4] {
            return best;
        };
        mut b: i64 = 0;
        limit[b < GHASH][b +%= 1] {
            mut g: ptr[symbol] = as_sym[deref[bitcast[G_globals +% b *% 8, rawptr], i64]];
            limit[sym_some[g]] {
                if[sym_h[g] != G_suggest_skip && g.module == G_curmod && name_one_edit[name, nlen, g.name, g.len] == 1] {
                    expr r = 1 +% sym_fits[g, want] *% 2;
                    if[r > rank] {
                        set best = sym_h[g];
                        set rank = r;
                    };
                };
                set g = g.next;
            };
        };
        return best;
    };
}

// the locals in scope that fit a type (Zork's "the only i64 here is 'n'",
// after ZIL's GWIM): scope_fit_count[want] counts them, innermost first and
// one per name, and scope_fit_get[i] gives the i-th (i < SCOPE_FIT_MAX)
const SCOPE_FIT_MAX: i64 = 4;
mut G_fit: i64           = 0;

export func scope_fit_count[want: i64] return[i64] {
    @unsafe {
        if[G_fit == 0] {
            fe_perm_begin[];
            set G_fit = fe_alloc[SCOPE_FIT_MAX *% 8];
            fe_perm_end[];
        };
        mut n: i64         = 0;
        mut s: ptr[symbol] = as_sym[G_scope];
        limit[sym_some[s]] {
            expr k = s.kind;
            if[(k == SK_LOCAL || k == SK_PARAM) && sym_fits[s, want] == 1 && scope_shadowed[s] == 0] {
                if[n < SCOPE_FIT_MAX] {
                    set deref[bitcast[G_fit +% n *% 8, rawptr], i64] = sym_h[s];
                };
                set n +%= 1;
            };
            set s = s.next;
        };
        return n;
    };
}

export func scope_fit_get[i: i64] return[i64] {
    @unsafe {
        if[G_fit == 0 || i < 0 || i >= SCOPE_FIT_MAX] {
            return 0;
        };
        return deref[bitcast[G_fit +% i *% 8, rawptr], i64];
    };
}

// is local s hidden by an inner local of the same name?
func scope_shadowed[s: ptr[symbol]] return[i64] {
    mut t: ptr[symbol] = as_sym[G_scope];
    limit[sym_some[t] && sym_h[t] != sym_h[s]] {
        if[mem_eq[t.name, t.len, cstr_at[s.name], s.len] == 1] {
            return 1;
        };
        set t = t.next;
    };
    return 0;
}

// did-you-mean for a member of module m; only an exported, visible name
export func module_suggest[m: i64, name: i64, nlen: i64] return[i64] {
    @unsafe {
        mut b: i64 = 0;
        limit[b < GHASH][b +%= 1] {
            mut s: ptr[symbol] = as_sym[deref[bitcast[G_globals +% b *% 8, rawptr], i64]];
            limit[sym_some[s]] {
                if[s.module == m && name_one_edit[name, nlen, s.name, s.len] == 1 && sym_some[module_export[m, cstr_at[s.name], s.len]] && member_hidden[s.flags, m] == 0] {
                    return sym_h[s];
                };
                set s = s.next;
            };
        };
        return 0;
    };
}

// global_find(name, len): in the current module
export func global_find[name_text: cstr, nlen: i64] return[ptr[symbol]] {
    expr name = cstr_addr[name_text];
    expr s    = global_find_mod[G_curmod, name, nlen];
    if[sym_some[s] || mi_get[G_tmodowner, G_curmod] == 0] {
        return s;
    };
    return package_sibling_find[G_curmod, name, nlen];
}

// global_add(sym) -> 0, or the existing symbol of the same name
export func global_add[s: ptr[symbol]] return[ptr[symbol]] {
    @unsafe {
        set s.module = G_curmod;
        expr old     = global_find[cstr_at[s.name], s.len];
        if[sym_some[old]] {
            return old;
        };
        expr slot = G_globals +% (mem_hash[
            s.name,
            s.len,
        ] & (GHASH -% 1)) *% 8;
        set s.next                            = as_sym[deref[bitcast[slot, rawptr], i64]];
        set deref[bitcast[slot, rawptr], i64] = sym_h[s];
        return sym_none[];
    };
}

/*
 * local scopes: a stack of symbols; scope_mark/scope_reset bracket a block.
 * Each local is also at the head of its name's bucket in G_lhash while it
 * is in scope, so lookups skip the unrelated locals (the stack is LIFO:
 * a scope only ever resets to a mark taken below it).
 */
export func scope_mark[] return[i64] {
    return G_scope;
}

export func local_slot[name: i64, nlen: i64] return[i64] {
    return gget_G_lhash[] +% (mem_hash[name, nlen] & (LHASH -% 1)) *% 8;
}

export func scope_reset[mark: i64] {
    @unsafe {
        mut s: ptr[symbol] = as_sym[G_scope];
        limit[sym_some[s] && sym_h[s] != mark] {
            set deref[bitcast[local_slot[s.name, s.len], rawptr], i64] = sym_h[s.hash_next];
            set s                                                      = s.next;
        };
        set G_scope = mark;
    };
}

export func local_add[s: ptr[symbol]] {
    @unsafe {
        set s.next = as_sym[G_scope];
        if[G_scope == 0] {
            set s.depth = 1;
        } else {
            set s.depth = as_sym[G_scope].depth +% 1;
        };
        expr slot                             = local_slot[s.name, s.len];
        set s.hash_next                       = as_sym[deref[bitcast[slot, rawptr], i64]];
        set deref[bitcast[slot, rawptr], i64] = sym_h[s];
        set G_scope                           = sym_h[s];
    };
}

// local_find(name, len, stop) -> the innermost local of that name above
// stop (the scope mark of the enclosing function), or 0
export func local_find[name: i64, nlen: i64, stop: i64] return[ptr[symbol]] {
    @unsafe {
        mut floor: i64 = 0;
        if[stop != 0] {
            set floor = as_sym[stop].depth;
        };
        mut s: ptr[symbol] = as_sym[deref[bitcast[local_slot[name, nlen], rawptr], i64]];
        limit[sym_some[s] && s.depth > floor] {
            if[mem_eq[s.name, s.len, cstr_at[name], nlen] == 1] {
                return s;
            };
            set s = s.hash_next;
        };
        return sym_none[];
    };
}

// lookup(name, len, fn_mark) -> local, else global, else 0
export func lookup[name: i64, nlen: i64, stop: i64] return[ptr[symbol]] {
    expr s = local_find[name, nlen, stop];
    if[sym_some[s] && s.kind == SK_ALIAS] {
        // a block use[item from m] (book 18.5.7)
        return as_sym[s.aux];
    };
    if[sym_some[s]] {
        return s;
    };
    return global_find[cstr_at[name], nlen];
}

export func var_new[name: i64, nlen: i64, pay: i64, idx: i64] return[i64] {
    expr v                         = fe_alloc[VAR_SIZE];
    set as_variant[v].name         = name;
    set as_variant[v].len          = nlen;
    set as_variant[v].payload      = pay;
    set as_variant[v].discriminant = idx;
    set as_variant[v].ordinal      = idx;
    return v;
}

export func gset_G_globals[v: i64] {
    set G_globals = v;
}
