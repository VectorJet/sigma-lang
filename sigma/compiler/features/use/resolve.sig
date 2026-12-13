/*
 * features/use/resolve — resolving `use` declarations to modules (book 18.5-18.6, 18.12).
 *
 * Finds the file for each N_USE node (next to the importer, the working
 * directory, the project root, -L directories), loads it, records its
 * module id + 1 in the use node, and orders the modules dependencies first
 * (the import DAG; a cycle is D049). Header uses (`use "x.h"`, `use[c::x]`)
 * become modules made from the C header; an interface's imports name
 * canonical modules.
 *
 * Owns the module table: id -> path, key, state, header flag, the topological
 * order, the -L directories and the --header registry.
 */

// load every module a program uses; each use node's e slot records the
// module id + 1 (0 = the builtin std.io)
use[PH_DRIVER, T_MINUSW from defs];
use[N_APPLY, N_BINARY, N_BIND, N_INT, N_NULL, N_STR from syntax];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    dir_exists,
    err_cstr,
    err_int,
    fe_alloc,
    fe_alloc_logging,
    fe_alloc_total,
    fe_cstr_of,
    fe_grow,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    mem_find,
    mem_hash,
    path_exists,
    range_is,
    read_file,
    str_of,
    from rt
];
use[
    node_a,
    node_b,
    node_c,
    node_clone,
    node_d,
    node_f,
    node_kind,
    node_next,
    node_pos,
    node_set_a,
    node_set_f,
    node_set_next,
    node_src,
    from node
];
use[zork_add_interface, zork_add_source, zork_source_len, zork_source_path, zork_source_text from sigma::zork::sources];
use[zork_fix, zork_ref from sigma::zork::context];
use[zork_report from sigma::zork::zork];
use[lex_count, lex_source, lex_unmap from sigma::compiler::infrastructure::lexer::scanner];
use[parse_program from sigma::compiler::infrastructure::parser::program];
use[
    script_blank_shebang,
    script_enter,
    script_leave,
    script_note_use,
    script_path,
    from sigma::compiler::features::script::script
];
use[program_local_uses from sigma::compiler::features::declarations::ast];
use[
    use_alias,
    use_header,
    use_is,
    use_is_export,
    use_is_header,
    use_items,
    use_mark_header,
    use_module,
    use_path,
    use_set_alias,
    use_set_header,
    use_set_items,
    use_set_module,
    use_set_path,
    from sigma::compiler::features::use::ast
];
use[
    module_private_add,
    types_add_member,
    types_member_first,
    types_member_next,
    types_set_aggregate,
    types_set_modpath,
    types_set_package,
    from sigma::compiler::infrastructure::types::scope
];
use[
    sema_add_module,
    sema_module_ext,
    sema_module_name,
    sema_module_prog,
    sema_set_module_ext,
    sema_set_module_script,
    from sigma::compiler::infrastructure::sema::modules
];
use[node_name_is, sem_warn from sigma::compiler::infrastructure::sema::report];
use[is_top_stmt from sigma::compiler::features::timeline::check];
use[
    cdecls_commit_thunks,
    cdecls_pre,
    cdecls_set_nonative,
    cdecls_set_origin,
    cdecls_set_prefixes,
    cdecls_thunks,
    cdecls_translate,
    from sigma::compiler::features::interop::cdecls
];
use[project_apply_mode from sigma::compiler::features::build::project];
use[fe_note_input, fe_note_nocache, module_root_dir, path_abs, project_root_dir from sigma::compiler::driver::toml];
use[drv_getenv, drv_header, drv_libdir, drv_thunk from sigma::compiler::driver::driver];
use[
    cat2,
    cat3,
    dir_entries,
    dirent_is_dir_at,
    dirent_name,
    int_text,
    smap_get,
    smap_new,
    smap_put,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    from util
];
use[const_literal from sigma::compiler::infrastructure::iface];
use[
    umap_by_canon,
    umap_by_libpath,
    umap_by_path,
    under_dir,
    unit_is_root,
    unit_mode,
    unit_set_lib,
    from sigma::compiler::driver::unit
];
use[dir_of, module_name_of, test_member_begin, test_member_end, test_member_index from sigma::compiler::core::hooks];

mut G_libdirs: i64         = 0; // original -L arguments, standard library first
mut G_nlib: i64            = 0;
mut G_libroots: i64        = 0; // RootMap: canonical absolute library roots in precedence order
mut G_modrootmap: i64      = 0; // canonical importer path -> cached module root (+1)
mut G_projectroot: i64     = 0; // canonical project root, cached after manifest discovery
mut G_projectroot_set: i64 = 0;
mut G_modpaths: i64        = 0; // module id -> file path
mut G_modkeys: i64         = 0; // module id -> its absolute, normalized path
mut G_modkeymap: i64       = 0; // ... and back: path -> module id + 1
mut G_stdmap: i64          = 0; // unresolved identifier -> std module path (+1; 1 means absent)
mut G_modstate: i64        = 0; // module id -> 1 while its imports load, 2 once loaded
mut G_topo: i64            = 0; // module ids in import order, dependencies first
mut G_ntopo: i64           = 0;
mut G_stack: i64           = 0; // the modules whose imports are loading, outermost first
mut G_nstack: i64          = 0;
mut G_nmods: i64           = 0;
mut G_modcap: i64          = 0; // capacity shared by all module-indexed resolver arrays
mut G_modhdr: i64          = 0; // module id -> 1 for a C header's module
mut G_lzmem: i64           = 0; // module id -> its on-demand interface record (book 18.12.6), or 0
mut G_hdrnames: i64        = 0; // use header: headers given preprocessed (--header)
mut G_hdrpaths: i64        = 0; // and where it put each result
mut G_nhdr: i64            = 0;
mut G_progdir: i64         = 0; // --unit-progdir: the program root module's directory

// All module-indexed resolver arrays grow together. fe_grow copies the old
// byte capacity into a zeroed allocation with twice the room.
const MOD_CAP_INITIAL: i64 = 64;

func use_ensure_modcap[need: i64] {
    if[G_modcap == 0] {
        set G_modcap   = MOD_CAP_INITIAL;
        set G_modpaths = fe_alloc[G_modcap *% 8];
        set G_modkeys  = fe_alloc[G_modcap *% 8];
        set G_modstate = fe_alloc[G_modcap *% 8];
        set G_topo     = fe_alloc[G_modcap *% 8];
        set G_stack    = fe_alloc[G_modcap *% 8];
        set G_modhdr   = fe_alloc[G_modcap *% 8];
        set G_lzmem    = fe_alloc[G_modcap *% 8];
    };
    limit[G_modcap < need] {
        expr old_bytes = G_modcap *% 8;
        set G_modpaths = fe_grow[G_modpaths, old_bytes];
        set G_modkeys  = fe_grow[G_modkeys, old_bytes];
        set G_modstate = fe_grow[G_modstate, old_bytes];
        set G_topo     = fe_grow[G_topo, old_bytes];
        set G_stack    = fe_grow[G_stack, old_bytes];
        set G_modhdr   = fe_grow[G_modhdr, old_bytes];
        set G_lzmem    = fe_grow[G_lzmem, old_bytes];
        set G_modcap   = G_modcap *% 2;
    };
}

/*
 * RootMap keeps search roots absolute, normalized and ordered. Library roots
 * are shared by std:: imports and -L lookup; module/project roots are selected
 * per importer and memoized below.
 * Visibility compatibility: the standard library remains one shared
 * internal package across its subdirectories. Other source trees use the
 * containing directory as the package key.
 */
func use_package_key[path: i64] return[cstr] {
    expr abs: cstr = path_abs[cstr_at[path]];
    expr stdroot   = cstr_addr[cat2[path_abs[drv_libdir[]], "/std"]];
    if[under_dir[cstr_addr[abs], stdroot] == 1] {
        return "std";
    };
    return path_abs[dir_of[cstr_addr[abs]]];
}

func use_rootmap_dir[dir: i64] return[i64] {
    if[dir == 0] {
        return 0;
    };
    expr abs: cstr = path_abs[cstr_at[dir]];
    expr b         = buf_new[128];
    buf_cstr[b, abs];
    if[buf_len[b] == 0 || byte_at[buf_data[b], buf_len[b] -% 1] != '/' as i64] {
        buf_byte[b, 47];
    };
    return buf_cstr_copy[b];
}

func use_rootmap_add_libdir[dir: i64] {
    expr root = use_rootmap_dir[dir];
    if[root == 0] {
        return;
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_libroots]][i +%= 1] {
        if[cstr_eq[vec_at[G_libroots, i], cstr_at[root]] == 1] {
            return;
        };
    };
    vec_push[G_libroots, cstr_at[root]];
}

// Parsing modes such as fmt can resolve use[...] before the driver's normal
// use_init call. Initialize every RootMap cache on first access as well.
func use_rootmap_init[] {
    if[G_libdirs == 0] {
        @unsafe {
            set G_libdirs                              = fe_alloc[8];
            set deref[bitcast[G_libdirs, rawptr], i64] = cstr_addr[drv_libdir[]];
            set G_nlib                                 = 1;
        };
    };
    if[G_libroots == 0] {
        fe_perm_begin[];
        set G_libroots = vec_new[];
        fe_perm_end[];
        @unsafe {
            use_rootmap_add_libdir[deref[bitcast[G_libdirs, rawptr], i64]];
        };
    };
    if[G_modrootmap == 0] {
        fe_perm_begin[];
        set G_modrootmap = smap_new[];
        fe_perm_end[];
    };
    if[G_modkeymap == 0] {
        fe_perm_begin[];
        set G_modkeymap = smap_new[];
        fe_perm_end[];
    };
    if[G_stdmap == 0] {
        fe_perm_begin[];
        set G_stdmap = smap_new[];
        fe_perm_end[];
    };
}

func use_rootmap_project[] return[i64] {
    if[G_projectroot_set == 0] {
        set G_projectroot     = use_rootmap_dir[project_root_dir[]];
        set G_projectroot_set = 1;
    };
    return G_projectroot;
}

func use_rootmap_module[ppath: i64] return[i64] {
    use_rootmap_init[];
    expr key = cstr_addr[path_abs[cstr_at[ppath]]];
    expr hit = smap_get[G_modrootmap, key];
    if[hit != 0] {
        return hit -% 1;
    };
    mut root: i64 = module_root_dir[ppath];
    if[root == 0 && G_progdir != 0] {
        set root = G_progdir;
    } elif[root == 0 && G_modpaths != 0] {
        @unsafe {
            expr rootpath = deref[bitcast[G_modpaths, rawptr], i64];
            if[rootpath != 0] {
                set root = cstr_addr[dir_of[rootpath]];
            };
        };
    };
    if[root != 0] {
        set root = use_rootmap_dir[root];
    };
    smap_put[G_modrootmap, key, root +% 1];
    return root;
}

func use_candidate_push[v: i64, path_text: cstr] {
    expr abs: cstr = path_abs[path_text];
    mut i: i64     = 0;
    limit[i < vec_len[v]][i +%= 1] {
        if[cstr_eq[vec_at[v, i], abs] == 1] {
            return;
        };
    };
    vec_push[v, abs];
}

func use_candidate_root[v: i64, root: i64, rel: cstr, suffix: cstr] {
    if[root != 0] {
        use_candidate_push[v, cat3[cstr_at[root], rel, suffix]];
    };
}

// a directory package candidate: the normalized directory with a trailing
// '/', which try_module reads as "the .sig files directly inside"
func use_candidate_dir[v: i64, root: i64, rel: cstr] {
    mut bdir: cstr = rel;
    if[root != 0] {
        set bdir = cat2[cstr_at[root], rel];
    };
    expr d: cstr = cat2[path_abs[bdir], "/"];
    mut i: i64   = 0;
    limit[i < vec_len[v]][i +%= 1] {
        if[cstr_eq[vec_at[v, i], d] == 1] {
            return;
        };
    };
    vec_push[v, d];
}

// the module table for a command line of argc arguments; libdir0 (the
// standard library root) is the first library root in RootMap
export func use_init[argc: i64, libdir0: i64] {
    @unsafe {
        set G_libdirs                              = fe_alloc[(argc +% 1) *% 8];
        set deref[bitcast[G_libdirs, rawptr], i64] = libdir0;
        set G_nlib                                 = 1;
        set G_libroots                             = 0;
        set G_modrootmap                           = 0;
        set G_modkeymap                            = 0;
        set G_stdmap                               = 0;
        set G_projectroot                          = 0;
        set G_projectroot_set                      = 0;
        use_rootmap_init[];
        set G_hdrnames = fe_alloc[argc *% 8];
        set G_hdrpaths = fe_alloc[argc *% 8];
        use_ensure_modcap[1];
    };
}

// -L dir: a library directory searched after the earlier ones
export func use_add_libdir[dir: i64] {
    @unsafe {
        set deref[bitcast[G_libdirs +% G_nlib *% 8, rawptr], i64] = dir;
        set G_nlib += 1;
        use_rootmap_add_libdir[dir];
    };
}

// --header name path: header `name` was preprocessed into the file at path
export func use_add_header[name: i64, path: i64] {
    @unsafe {
        set deref[bitcast[G_hdrnames +% G_nhdr *% 8, rawptr], i64] = name;
        set deref[bitcast[G_hdrpaths +% G_nhdr *% 8, rawptr], i64] = path;
        set G_nhdr += 1;
    };
}

// --unit-progdir: the directory of the program's root module, searched for
// imports of a library unit
export func use_set_progdir[dir: i64] {
    set G_progdir = dir;
}

// module 0 is the root module, the file at path
export func use_set_root[path: i64] {
    @unsafe {
        use_ensure_modcap[1];
        set deref[bitcast[G_modpaths, rawptr], i64] = path;
        set deref[bitcast[G_modkeys, rawptr], i64]  = cstr_addr[path_abs[cstr_at[path]]];
        smap_put[G_modkeymap, deref[bitcast[G_modkeys, rawptr], i64], 1];
        set G_nmods = 1;
        types_set_package[0, use_package_key[path]];
    };
}

// the module ids in import order, dependencies first (use_ntopo of them)
export func use_topo[] return[i64] {
    return G_topo;
}

export func load_uses[prog: i64, ppath: i64] {
    // the interface's text, while it is the one being loaded
    expr tp     = G_iface_p;
    expr tn     = G_iface_n;
    mut it: i64 = node_a[prog];
    limit[it != 0] {
        if[use_is[it] == 1 && node_f[prog] == 1 && use_is_header[it] == 0] {
            // an interface's imports name canonical modules (book 18.12)
            if[iface_use_needed[it, tp, tn] == 1] {
                load_iface_use[it];
            };
        } elif[use_is[it] == 1] {
            // graph-only sources keep block uses at file level: a variant
            // source among them is no module
            if[G_graph_only == 1 && use_items[it] != 0 && node_next[use_path[it]] == 0] {
                set G_use_quiet = 1;
            };
            load_one_use[it, ppath];
            set G_use_quiet = 0;
        };
        set it = node_next[it];
    };
    // block uses (book 18.5.7) join the import graph like file-level ones;
    // `use[Red from Color]` names a variant source sema resolves when no
    // module of that name exists
    mut c: i64 = program_local_uses[prog];
    limit[c != 0] {
        @unsafe {
            expr u = deref[bitcast[c, rawptr], i64];
            if[use_items[u] != 0 && node_next[use_path[u]] == 0] {
                set G_use_quiet = 1;
            };
            load_one_use[u, ppath];
            set G_use_quiet = 0;
            set c           = deref[bitcast[c +% 8, rawptr], i64];
        };
    };
}

mut G_use_quiet: i64 = 0; // load_one_use: a missing module is not an error

mut G_usrc: i64    = 0; // --unit of a component: source path (a package's with its '/') -> canonical name
mut G_iface_p: i64 = 0; // load_iface: the interface text being loaded
mut G_iface_n: i64 = 0;

/* Whether an interface's use[...] must be loaded. A unit other than the
 * program's root (whose module inits follow the whole import graph) needs
 * only what the interface's own declarations name: a whole-module import,
 * not re-exported, whose name never appears as `name::` (or `name ::`) in the text, is
 * left unresolved. std's platform interfaces otherwise pull its constant
 * tables into every unit. */
func iface_use_needed[u: i64, tp: i64, tn: i64] return[i64] {
    if[tp == 0 || unit_mode[] != 1 || unit_is_root[] == 1 || use_items[u] != 0 || use_is_export[u] == 1] {
        return 1;
    };
    mut nm: i64 = use_alias[u];
    if[nm == 0] {
        set nm = use_path[u];
        limit[node_next[nm] != 0] {
            set nm = node_next[nm];
        };
    };
    expr np: cstr = cstr_at[node_a[nm]];
    expr nl       = node_b[nm];
    mut i: i64    = 0;
    limit[i +% nl +% 2 <= tn][i +%= 1] {
        if[mem_eq[tp +% i, nl, np, nl] == 1] {
            // `name ::` (interfaces space their tokens) or `name::`
            mut j: i64 = i +% nl;
            limit[j < tn && (byte_at[tp, j] == ' ' as i64 || byte_at[tp, j] == '\t' as i64)][j +%= 1] {};
            if[j +% 2 <= tn && byte_at[tp, j] == ':' as i64 && byte_of[tp +% j +% 1] == ':' as i64] {
                // a whole word: not the tail of a longer name
                if[i == 0] {
                    return 1;
                };
                expr c = byte_at[tp, i -% 1];
                if[(c < 48 || c > 57) && (c < 65 || c > 90) && (c < 97 || c > 122) && c != 95] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

/*
 * `c::stdio` / `c::sys::stat` become header imports here, after parsing.
 * The parser retains the declarative path; this resolver-owned classification
 * converts it to the existing C-header module representation before syntax
 * extension scanning and module loading observe the N_USE node.
 */
export func use_classify_header[u: i64] {
    if[use_is_header[u] == 1] {
        return;
    };
    expr first = use_path[u];
    if[first == 0 || range_is[node_a[first], node_b[first], "c"] == 0 || node_next[first] == 0] {
        return;
    };
    expr hb       = buf_new[64];
    mut seg: i64  = node_next[first];
    mut last: i64 = first;
    limit[seg != 0] {
        if[buf_len[hb] > 0] {
            buf_byte[hb, 47];
        };
        buf_mem[hb, node_a[seg], node_b[seg]];
        set last = seg;
        set seg  = node_next[seg];
    };
    buf_cstr[hb, ".h"];
    use_set_header[u, buf_cstr_copy[hb]];
    use_mark_header[u];
    node_set_next[last, 0];
    expr stem = buf_new[node_b[last] +% 1];
    buf_mem[stem, node_a[last], node_b[last]];
    node_set_a[last, cstr_at[buf_cstr_copy[stem]]];
    use_set_path[u, last];
}

export func load_one_use[u: i64, ppath: i64] {
    if[use_is_header[u] == 1] {
        load_header_use[u];
        return;
    };
    expr relname   = cstr_addr[use_relname[u]];
    expr modname   = module_path_name[relname];
    expr tried     = buf_new[256];
    expr cands     = use_candidates[u, ppath];
    mut found: i64 = 0;
    mut ci: i64    = 0;
    limit[found == 0 && ci < vec_len[cands]][ci +%= 1] {
        lz_ask_for[u];
        set found = try_module[vec_at[cands, ci], tried, modname];
    };
    if[found == 0] {
        // a library dependency's module: its interface stands in for its
        // source, which the dependent never compiles (book 24.5)
        expr lb = umap_by_canon[modname];
        if[lb != 0] {
            lz_ask_for[u];
            set found = load_iface[lb];
        };
    };
    lz_ask[0, 0];
    if[found == 0 && G_use_quiet == 1] {
        use_set_module[u, 0];
        return;
    };
    if[found == 0] {
        if[cstr_eq[relname, "std/io"] == 1 || cstr_eq[relname, "io"] == 1] {
            // the builtin io namespace (until std/io is ordinary code)
            use_set_module[u, 0];
            return;
        };
        expr m = buf_new[256];
        buf_cstr[m, "Module not found: "];
        buf_cstr[m, cstr_at[relname]];
        buf_cstr[m, " (tried: "];
        buf_mem[m, buf_data[tried], buf_len[tried]];
        buf_cstr[m, ")"];
        zork_report[PH_DRIVER, "D039", cstr_at[buf_cstr_copy[m]], node_src[u], node_pos[u]];
        return;
    };
    use_set_module[u, found];
    // what a script's modules import is what it can do (features/script)
    script_note_use[relname, ppath, node_src[u], node_pos[u]];
}

// a use's path as a relative name: a/b/c
export func use_relname[u: i64] return[cstr] {
    expr rel       = buf_new[64];
    mut c: i64     = use_path[u];
    mut ncomp: i64 = 0;
    limit[c != 0] {
        if[ncomp > 0] {
            buf_byte[rel, 47];
        };
        buf_mem[rel, node_a[c], node_b[c]];
        set ncomp += 1;
        set c = node_next[c];
    };
    return cstr_at[buf_cstr_copy[rel]];
}

/*
 * RootMap order for use u (book 18.6): importer directory, nearest module
 * root, enclosing project root, working directory, then library roots. A
 * std:: path is resolved only against library roots. .sig precedes .sigs at
 * source roots; prebuilt dependency modules are looked up by canonical name.
 */
/*
 * the candidate files of use u from the file at ppath, kept per (importer's
 * directory, module): a unit reads the interfaces of every module below it, each with
 * its own imports, and building the paths afresh for each was most of a
 * unit's memory. The vector is shared: callers only read it.
 */
mut G_candmemo: i64 = 0;

export func use_candidates[u: i64, ppath: i64] return[i64] {
    fe_perm_begin[];
    if[G_candmemo == 0] {
        set G_candmemo = smap_new[];
    };
    expr kb = buf_new[96];
    if[range_is[node_a[use_path[u]], node_b[use_path[u]], "std"] == 1] {
        buf_cstr[kb, "S"];
    };
    buf_cstr[kb, use_relname[u]];
    buf_byte[kb, 10];
    // what the candidates depend on: the importer's directory (its root,
    // its nearest SIGMA.toml), not the file itself
    buf_cstr[kb, dir_of[ppath]];
    expr key = buf_cstr_copy[kb];
    mut v    = smap_get[G_candmemo, key];
    if[v == 0] {
        set v = use_candidates_build[u, ppath];
        smap_put[G_candmemo, key, v];
    };
    fe_perm_end[];
    return v;
}

func use_candidates_build[u: i64, ppath: i64] return[i64] {
    use_rootmap_init[];
    expr v       = vec_new[];
    expr relname = use_relname[u];
    expr relpath = cat2[relname, ".sig"];
    expr is_std  = range_is[node_a[use_path[u]], node_b[use_path[u]], "std"];
    if[is_std == 1] {
        // std:: is never shadowed by an importer or project-local file.
        mut li: i64 = 0;
        limit[li < vec_len[G_libroots]][li +%= 1] {
            expr root = vec_at[G_libroots, li];
            use_candidate_root[v, root, relpath, ""];
            use_candidate_dir[v, root, relname];
        };
        return v;
    };

    // 1. Importer directory (.sig before .sigs).
    expr importer_root = use_rootmap_dir[cstr_addr[dir_of[ppath]]];
    use_candidate_root[v, importer_root, relname, ".sig"];
    use_candidate_root[v, importer_root, relname, ".sigs"];
    use_candidate_dir[v, importer_root, relname];

    // 2. The nearest module root, including the --unit-progdir fallback.
    expr module_root = use_rootmap_module[ppath];
    use_candidate_root[v, module_root, relname, ".sig"];
    use_candidate_root[v, module_root, relname, ".sigs"];
    use_candidate_dir[v, module_root, relname];

    // 3. The project's root remains visible from nested SIGMA.toml roots.
    expr project_root = use_rootmap_project[];
    use_candidate_root[v, project_root, relname, ".sig"];
    use_candidate_root[v, project_root, relname, ".sigs"];
    use_candidate_dir[v, project_root, relname];

    // 4. The working directory, as in the legacy unqualified search.
    use_candidate_push[v, cat2[relname, ".sig"]];
    use_candidate_push[v, cat2[relname, ".sigs"]];
    use_candidate_dir[v, 0, relname];

    // 5. Canonical library roots in declared order: std first, then -L.
    mut li: i64 = 0;
    limit[li < vec_len[G_libroots]][li +%= 1] {
        expr root = vec_at[G_libroots, li];
        use_candidate_root[v, root, relname, ".sig"];
        use_candidate_dir[v, root, relname];
    };
    return v;
}

// a module's canonical name from its use path a/b/c: a.b.c, the prefix of
// its sigIL symbols (book 28.2.5)
export func module_path_name[rel: i64] return[i64] {
    expr b     = buf_new[32];
    mut i: i64 = 0;
    limit[byte_at[rel, i] != 0][i +%= 1] {
        if[byte_at[rel, i] == '/' as i64] {
            buf_byte[b, 46];
        } else {
            buf_byte[b, byte_at[rel, i]];
        };
    };
    return buf_cstr_copy[b];
}

/*
 * --unit-with NAME PATH (driver/unit): another file or directory package of
 * this unit's import cycle, compiled here from source under NAME. A file
 * directly in such a package's directory is compiled here too.
 */
export func use_add_unit_source[canon: i64, path: i64] {
    if[G_usrc == 0] {
        fe_perm_begin[];
        set G_usrc = smap_new[];
        fe_perm_end[];
    };
    expr n = cstr_len[cstr_at[path]];
    if[n > 1 && byte_at[path, n -% 1] == '/' as i64] {
        smap_put[G_usrc, cstr_addr[cat2[path_abs[cstr_at[path]], "/"]], canon];
    } else {
        smap_put[G_usrc, cstr_addr[path_abs[cstr_at[path]]], canon];
    };
}

// path's canonical name when this unit compiles it from source, 1 when it is
// a member of a package this unit compiles, else 0
func use_unit_source[path: i64] return[i64] {
    if[G_usrc == 0] {
        return 0;
    };
    expr n = cstr_len[cstr_at[path]];
    if[n > 1 && byte_at[path, n -% 1] == '/' as i64] {
        return smap_get[G_usrc, cstr_addr[cat2[path_abs[cstr_at[path]], "/"]]];
    };
    expr abs: cstr = path_abs[cstr_at[path]];
    expr usrc      = smap_get[G_usrc, cstr_addr[abs]];
    if[usrc != 0] {
        return usrc;
    };
    if[smap_get[G_usrc, cstr_addr[cat2[path_abs[dir_of[cstr_addr[abs]]], "/"]]] != 0] {
        return 1;
    };
    return 0;
}

// try_module(path, tried, name) -> module id + 1, loading the file on first
// use; 0 when there is no such file (the path is added to tried). name is
// the module's canonical name, or 0 for its file name
/*
 * use_graph_only[1]: this process only orders a program's modules (the
 * parent of a module-by-module build, cli/main); each one's own compile
 * reads it whole. Of a module it needs the imports: uses_only keeps the
 * top-level use[...] (and mode[...], caps[...]) statements where they are,
 * every other byte a space (lines kept, so positions hold), and the lexer
 * and the parser see nothing else.
 */
mut G_graph_only: i64 = 0;

export func use_graph_only[on: i64] {
    set G_graph_only = on;
}

func uses_only[p: i64, n: i64] return[i64] {
    @unsafe {
        expr q = fe_alloc[n +% 1];
        // all spaces, a word at a time; the newlines go in as they are found
        expr sp    = 2314885530818453536; // eight ' '
        mut i: i64 = 0;
        limit[i +% 8 <= n][i +%= 8] {
            set deref[bitcast[q +% i, rawptr], i64] = sp;
        };
        limit[i < n][i +%= 1] {
            set deref[bitcast[q +% i, rawptr], u8] = 32;
        };
        set i = 0;
        limit[i < n] {
            // a line that starts a kept statement (its first byte first);
            // an indented use[ is a block use (book 18.5.7), kept as an import
            limit[i < n && (deref[bitcast[p +% i, rawptr], u8] == 32 || deref[bitcast[p +% i, rawptr], u8] == 9)] {
                set i +%= 1;
            };
            if[i >= n] {
                break;
            };
            expr c0    = deref[bitcast[p +% i, rawptr], u8] as i64;
            mut k: i64 = 0;
            if[c0 == 'u' as i64 && i +% 4 <= n && mem_eq[p +% i, 4, "use[", 4] == 1] {
                set k = 1;
            } elif[c0 == 'e' as i64 && i +% 11 <= n && mem_eq[p +% i, 11, "export use[", 11] == 1] {
                set k = 1;
            } elif[(c0 == 'm' as i64 || c0 == 'c' as i64) && i +% 5 <= n && (mem_eq[p +% i, 5, "mode[", 5] == 1 || mem_eq[p +% i, 5, "caps[", 5] == 1)] {
                set k = 1;
            };
            if[k == 1] {
                // to the ';' after its brackets close
                mut d: i64      = 0;
                mut j: i64      = i;
                mut opened: i64 = 0;
                limit[j < n] {
                    expr c                                 = deref[bitcast[p +% j, rawptr], u8] as i64;
                    set deref[bitcast[q +% j, rawptr], u8] = c as u8;
                    if[c == 91] {
                        set d +%= 1;
                        set opened = 1;
                    } elif[c == 93] {
                        set d -%= 1;
                    } elif[c == 59 && d <= 0 && opened == 1] {
                        set j +%= 1;
                        break;
                    };
                    set j +%= 1;
                };
                set i = j;
            };
            // the next line
            expr nl = mem_find[p +% i, n -% i, "\n", 1];
            if[nl < 0] {
                break;
            };
            set i +%= nl;
            set deref[bitcast[q +% i, rawptr], u8] = 10;
            set i +%= 1;
        };
        return q;
    };
}

export func try_module[path: i64, tried: i64, modname: i64] return[i64] {
    @unsafe {
        expr plen = cstr_len[cstr_at[path]];
        if[plen > 1 && byte_at[path, plen -% 1] == '/' as i64] {
            return try_package[path, tried, modname];
        };
        mut mname0: i64 = modname;
        if[unit_mode[] != 0] {
            // compiled here only when it is part of this unit (driver/unit)
            expr usrc = use_unit_source[path];
            if[usrc == 0] {
                return try_unit_module[path, tried];
            };
            if[usrc != 1] {
                set mname0 = usrc;
            };
        };
        // one module per file, however the path reached it
        expr key   = cstr_addr[path_abs[cstr_at[path]]];
        expr known = smap_get[G_modkeymap, key];
        if[known != 0] {
            return known;
        };
        // a library dependency already built this file: its module comes from
        // the library's interface and object, never from its source (book 24.5)
        expr le = umap_by_libpath[key];
        if[le != 0] {
            return load_iface[le];
        };
        expr src = read_file[path];
        if[src == 0] {
            if[buf_len[tried] > 0] {
                buf_cstr[tried, ", "];
            };
            buf_cstr[tried, cstr_at[path]];
            return 0;
        };
        expr is_script = script_path[path];
        if[is_script == 1] {
            script_blank_shebang[buf_data[src], buf_len[src]];
        };
        expr tk  = test_member_index[path];
        expr ma0 = fe_alloc_total[];
        expr sid = zork_add_source[cstr_at[path], buf_data[src], buf_len[src]];
        // the scheduling parent of a module-by-module build reads only the
        // module's imports (use_graph_only): the rest is blanked out
        mut ltext: i64 = buf_data[src];
        if[G_graph_only == 1 && tk < 0 && is_script == 0] {
            set ltext = uses_only[buf_data[src], buf_len[src]];
        };
        expr toks = lex_source[sid, ltext, buf_len[src]];
        expr ma1  = fe_alloc_total[];
        // an imported script's top-level statements never run (sigscript 2.3):
        // they are parsed and dropped
        expr ssv = script_enter[is_script, sid];
        // a sigc test batch member: a test build of its own (cli/main)
        if[tk >= 0] {
            test_member_begin[];
        };
        expr prog = parse_program[toks, lex_count[], sid, 0];
        if[tk >= 0] {
            test_member_end[prog, tk];
        };
        // the scheduling parent's tokens are not read again (lexer)
        lex_unmap[toks];
        script_leave[ssv];
        if[fe_alloc_logging[] >= 1] {
            err_cstr["memstat mod "];
            err_int[buf_len[src]];
            err_cstr[" src, lex "];
            err_int[(ma1 -% ma0) / 1024];
            err_cstr[" KB, parse "];
            err_int[(fe_alloc_total[] -% ma1) / 1024];
            err_cstr[" KB "];
            err_cstr[cstr_at[path]];
            err_cstr["\n"];
        };
        project_apply_mode[prog, path];
        fe_note_input[path];
        mut mname: i64 = mname0;
        if[mname == 0] {
            set mname = module_name_of[path];
        };
        expr mid = sema_add_module[prog, cstr_at[mname]];
        use_ensure_modcap[mid +% 1];
        sema_set_module_script[mid, is_script];
        set deref[bitcast[G_modpaths +% mid *% 8, rawptr], i64] = path;
        types_set_modpath[mid, path];
        types_set_package[mid, use_package_key[path]];
        set deref[bitcast[G_modkeys +% mid *% 8, rawptr], i64] = key;
        smap_put[G_modkeymap, key, mid +% 1];
        set G_nmods = mid +% 1;
        load_module_uses[mid, prog, path];
        return mid +% 1;
    };
}

// a < b as C strings
func use_name_lt[a: i64, b: i64] return[i64] {
    mut i: i64 = 0;
    limit[byte_at[a, i] != 0 && byte_at[a, i] == byte_at[b, i]][i +%= 1] {};
    return (byte_at[a, i] < byte_at[b, i]) as i64;
}

// the .sig files directly inside directory dir (with its trailing '/'),
// sorted by name: a directory package's members (child directories are
// packages of their own)
export func package_sources[dir: i64] return[i64] {
    expr out     = vec_new[];
    expr entries = dir_entries[dir];
    if[entries == 0] {
        return out;
    };
    expr names = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[entries]][i +%= 1] {
        expr e  = vec_at[entries, i];
        expr nm = dirent_name[e];
        expr nl = cstr_len[nm];
        if[byte_of[cstr_addr[nm]] != '.' as i64 && nl > 4 && range_is[cstr_addr[nm] +% nl -% 4, 4, ".sig"] == 1] {
            expr full = cstr_addr[cat2[cstr_at[dir], nm]];
            if[dirent_is_dir_at[e, full] == 0] {
                vec_push[names, nm];
            };
        };
    };
    // insertion sort: directories hold few files
    expr n     = vec_len[names];
    expr arr   = fe_alloc[(n +% 1) *% 8];
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        expr x     = vec_at[names, k];
        mut j: i64 = k;
        @unsafe {
            limit[j > 0 && use_name_lt[x, deref[bitcast[arr +% (j -% 1) *% 8, rawptr], i64]] == 1][j -%= 1] {
                set deref[bitcast[arr +% j *% 8, rawptr], i64] = deref[bitcast[arr +% (j -% 1) *% 8, rawptr], i64];
            };
            set deref[bitcast[arr +% j *% 8, rawptr], i64] = x;
        };
    };
    set k = 0;
    limit[k < n][k +%= 1] {
        @unsafe {
            vec_push[out, cat2[cstr_at[dir], cstr_at[deref[bitcast[arr +% k *% 8, rawptr], i64]]]];
        };
    };
    return out;
}

// a member's canonical name: the package's, a dot, the file's stem
func package_member_name[modname: i64, file: i64] return[i64] {
    if[modname == 0] {
        return 0;
    };
    expr n     = cstr_len[cstr_at[file]];
    mut s: i64 = n;
    limit[s > 0 && byte_at[file, s -% 1] != '/' as i64][s -%= 1] {};
    expr b = buf_new[64];
    buf_cstr[b, cstr_at[modname]];
    buf_byte[b, 46];
    buf_mem[b, file +% s, n -% s -% 4];
    return buf_cstr_copy[b];
}

// the stem of member file f ("dir/a.sig" -> "a") as a C string
func package_member_stem[f: i64] return[i64] {
    expr n     = cstr_len[cstr_at[f]];
    mut s: i64 = n;
    limit[s > 0 && byte_at[f, s -% 1] != '/' as i64][s -%= 1] {};
    return fe_cstr_of[f +% s, n -% s -% 4];
}

func pkg_ichar[c: i64] return[i64] {
    return ((c >= 'a' as i64 && c <= 'z' as i64) || (c >= 'A' as i64 && c <= 'Z' as i64) || c == '_' as i64 || (c >= '0' as i64 && c <= '9' as i64)) as i64;
}

/*
 * is dir (its .sig files are files) a directory of modules rather than a
 * package (book 18.6.1)? Yes when a file names a sibling by its module
 * path, dir::sibling: package members share one namespace and never do,
 * so `use[std::crypto]` over std/crypto/{sha2,hmac,...}.sig is "module not
 * found", not every file of the directory loaded as one module.
 */
func package_is_folder[dir: i64, files: i64] return[i64] {
    expr dl     = cstr_len[cstr_at[dir]];
    mut ds: i64 = dl -% 1; // without the trailing '/'
    limit[ds > 0 && byte_at[dir, ds -% 1] != '/' as i64][ds -%= 1] {};
    expr dn = dl -% 1 -% ds;
    if[dn <= 0] {
        return 0;
    };
    expr pat = buf_new[dn +% 3];
    buf_mem[pat, dir +% ds, dn];
    buf_cstr[pat, "::"];
    expr pl    = buf_len[pat];
    expr stems = smap_new[];
    mut i: i64 = 0;
    limit[i < vec_len[files]][i +%= 1] {
        smap_put[stems, package_member_stem[vec_at[files, i]], 1];
    };
    set i = 0;
    limit[i < vec_len[files]][i +%= 1] {
        expr src = read_file[vec_at[files, i]];
        if[src == 0] {
            continue;
        };
        expr p      = buf_data[src];
        expr n      = buf_len[src];
        mut at: i64 = 0;
        limit[at < n] {
            expr f = mem_find[p +% at, n -% at, cstr_at[buf_data[pat]], pl];
            if[f < 0] {
                break;
            };
            expr a = at +% f;
            set at = a +% pl;
            if[a > 0 && pkg_ichar[byte_at[p, a -% 1]] == 1] {
                continue;
            };
            mut e: i64 = at;
            limit[e < n && pkg_ichar[byte_at[p, e]] == 1][e +%= 1] {};
            if[e > at && smap_get[stems, fe_cstr_of[p +% at, e -% at]] != 0] {
                return 1;
            };
        };
    };
    return 0;
}

/*
 * try_package(dir/, tried, name) -> the directory package's module id + 1
 * (book 18.6): every .sig file directly in dir is a member module (its own
 * source, diagnostics and symbols), and one aggregate module with no
 * declarations of its own stands for the directory. Its export table is
 * the union of its members' (types/scope module_export), and the members
 * see each other's non-private top-level declarations without imports
 * (global_find). 0 when dir has no .sig files.
 */
export func try_package[dir: i64, tried: i64, modname: i64] return[i64] {
    @unsafe {
        expr key   = dir;
        expr known = smap_get[G_modkeymap, key];
        if[known != 0] {
            return known;
        };
        // a library dependency built this package (book 24.5)
        expr le = umap_by_libpath[key];
        if[le != 0] {
            return load_iface[le];
        };
        expr files = package_sources[dir];
        // (a package another unit compiled is one already: its files go unread)
        if[vec_len[files] != 0 && use_unit_source[dir] == 0 && (unit_mode[] == 0 || umap_by_path[dir] == 0) && package_is_folder[dir, files] == 1] {
            if[buf_len[tried] > 0] {
                buf_cstr[tried, ", "];
            };
            buf_cstr[tried, cstr_at[dir]];
            buf_cstr[tried, " (a directory of modules: its files import each other by path, so name one)"];
            return 0;
        };
        if[vec_len[files] == 0] {
            if[buf_len[tried] > 0] {
                buf_cstr[tried, ", "];
            };
            buf_cstr[tried, cstr_at[dir]];
            return 0;
        };
        mut mname: i64 = modname;
        expr usrc      = use_unit_source[dir];
        if[usrc > 1] {
            set mname = usrc;
        };
        if[unit_mode[] != 0 && usrc == 0] {
            // compiled elsewhere as one unit: its unified interface
            expr pe = umap_by_path[dir];
            if[pe == 0] {
                zork_report[PH_DRIVER, "D041", cat2["No module interface for ", cstr_at[dir]], 0 -% 1, 0];
                return 0;
            };
            return load_iface[pe];
        };
        // the aggregate: an empty program of its own source, so that module
        // id = source id still holds
        expr sid  = zork_add_source[cstr_at[dir], cstr_addr[""], 0];
        expr toks = lex_source[sid, cstr_addr[""], 0];
        expr prog = parse_program[toks, lex_count[], sid, 0];
        if[mname == 0] {
            set mname = module_name_of[dir];
        };
        expr agg = sema_add_module[prog, cstr_at[mname]];
        use_ensure_modcap[agg +% 1];
        set deref[bitcast[G_modpaths +% agg *% 8, rawptr], i64] = dir;
        types_set_modpath[agg, dir];
        types_set_aggregate[agg];
        set deref[bitcast[G_modkeys +% agg *% 8, rawptr], i64] = key;
        smap_put[G_modkeymap, key, agg +% 1];
        set G_nmods = agg +% 1;
        package_load_members[agg, files, mname];
        return agg +% 1;
    };
}

/*
 * a --unit compile of a directory package (driver/unit): module 0 is the
 * aggregate, and the package's own files are compiled here from source,
 * while everything else they import comes from interfaces
 */
export func package_unit_members[dir: i64] {
    @unsafe {
        types_set_aggregate[0];
        use_ensure_modcap[1];
        expr key                                    = cstr_addr[cat2[path_abs[cstr_at[dir]], "/"]];
        set deref[bitcast[G_modpaths, rawptr], i64] = key;
        set deref[bitcast[G_modkeys, rawptr], i64]  = key;
        smap_put[G_modkeymap, key, 1];
        if[G_nmods < 1] {
            set G_nmods = 1;
        };
        use_add_unit_source[cstr_addr[sema_module_name[0]], key];
        package_load_members[0, package_sources[key], cstr_addr[sema_module_name[0]]];
    };
}

// load a package's members as its imports: while they load, the aggregate
// is on the stack, so a member that imports its own package is D049
export func package_load_members[agg: i64, files: i64, mname: i64] {
    @unsafe {
        set deref[bitcast[G_modstate +% agg *% 8, rawptr], i64]   = 1;
        set deref[bitcast[G_stack +% G_nstack *% 8, rawptr], i64] = agg;
        set G_nstack += 1;
        mut i: i64 = 0;
        limit[i < vec_len[files]][i +%= 1] {
            expr f      = vec_at[files, i];
            expr tried2 = buf_new[64];
            expr m1     = try_module[f, tried2, package_member_name[mname, f]];
            if[m1 != 0] {
                types_add_member[agg, m1 -% 1];
            };
        };
        set G_nstack -= 1;
        set deref[bitcast[G_modstate +% agg *% 8, rawptr], i64] = 2;
        topo_add[agg];
    };
}

// load a module's imports, then place it in the import order after them
// (book 18.6); while they load, the module is on the stack, so an import
// that reaches it again is a cycle (D049)
export func load_module_uses[mid: i64, prog: i64, path: i64] {
    @unsafe {
        use_ensure_modcap[mid +% 1];
        set deref[bitcast[G_modstate +% mid *% 8, rawptr], i64]   = 1;
        set deref[bitcast[G_stack +% G_nstack *% 8, rawptr], i64] = mid;
        set G_nstack += 1;
        load_uses[prog, path];
        set G_nstack -= 1;
        set deref[bitcast[G_modstate +% mid *% 8, rawptr], i64] = 2;
        topo_add[mid];
    };
}

export func topo_add[mid: i64] {
    @unsafe {
        use_ensure_modcap[G_ntopo +% 1];
        set deref[bitcast[G_topo +% G_ntopo *% 8, rawptr], i64] = mid;
        set G_ntopo += 1;
    };
}

/*
 * ── import cycles (book 18.6) ───────────────────────────────────────────
 *
 * Modules may import each other in a cycle. Names do not care about the
 * order (every module's declarations are collected before any is
 * resolved), but initialization does: within one strongly connected
 * component of the import graph at most one module may initialize at run
 * time (a global with a computed initializer, or a mixed module's top-level
 * statements), else which runs first is not decided by imports (D049).
 */

// the strongly connected components of a graph of n nodes whose edges are
// adj (a vec per node of node ids, 0: none) -> an array of n component
// numbers, a component numbered after every component it reaches (Tarjan)
export func scc_of[n: i64, adj: i64] return[i64] {
    expr st = fe_alloc[72];
    lz_put[st, 0, fe_alloc[(n +% 1) *% 8]]; // index + 1 (0: not visited)
    lz_put[st, 1, fe_alloc[(n +% 1) *% 8]]; // low link
    lz_put[st, 2, fe_alloc[(n +% 1) *% 8]]; // 1 while on the stack
    lz_put[st, 3, fe_alloc[(n +% 1) *% 8]]; // component
    lz_put[st, 4, fe_alloc[(n +% 1) *% 8]]; // the stack, lz_at[st, 8] deep
    lz_put[st, 5, 0];                       // next index
    lz_put[st, 6, 0];                       // next component
    lz_put[st, 7, adj];
    mut v: i64 = 0;
    limit[v < n][v +%= 1] {
        if[lz_at[lz_at[st, 0], v] == 0] {
            scc_visit[st, v];
        };
    };
    return lz_at[st, 3];
}

func scc_visit[st: i64, v: i64] {
    expr ix  = lz_at[st, 0];
    expr low = lz_at[st, 1];
    expr on  = lz_at[st, 2];
    lz_put[st, 5, lz_at[st, 5] +% 1];
    lz_put[ix, v, lz_at[st, 5]];
    lz_put[low, v, lz_at[st, 5]];
    lz_put[lz_at[st, 4], lz_at[st, 8], v];
    lz_put[st, 8, lz_at[st, 8] +% 1];
    lz_put[on, v, 1];
    expr es = lz_at[lz_at[st, 7], v];
    if[es != 0] {
        mut i: i64 = 0;
        limit[i < vec_len[es]][i +%= 1] {
            expr w = vec_at[es, i];
            if[lz_at[ix, w] == 0] {
                scc_visit[st, w];
                if[lz_at[low, w] < lz_at[low, v]] {
                    lz_put[low, v, lz_at[low, w]];
                };
            } elif[lz_at[on, w] == 1 && lz_at[ix, w] < lz_at[low, v]] {
                lz_put[low, v, lz_at[ix, w]];
            };
        };
    };
    if[lz_at[low, v] == lz_at[ix, v]] {
        expr stk = lz_at[st, 4];
        expr c   = lz_at[st, 6];
        lz_put[st, 6, c +% 1];
        limit {
            lz_put[st, 8, lz_at[st, 8] -% 1];
            expr w = lz_at[stk, lz_at[st, 8]];
            lz_put[on, w, 0];
            lz_put[lz_at[st, 3], w, c];
            if[w == v] {
                break;
            };
        };
    };
}

// the import graph over every loaded module: a module's imports, and an
// aggregate's members
export func use_import_graph[] return[i64] {
    expr n     = G_nmods;
    expr adj   = fe_alloc[(n +% 1) *% 8];
    mut m: i64 = 0;
    limit[m < n][m +%= 1] {
        expr es     = vec_new[];
        mut it: i64 = node_a[sema_module_prog[m]];
        limit[it != 0] {
            if[use_is[it] == 1 && use_module[it] != 0 && use_module[it] -% 1 < n] {
                vec_push[es, cstr_at[use_module[it] -% 1]];
            };
            set it = node_next[it];
        };
        mut mem: i64 = types_member_first[m];
        limit[mem != 0] {
            vec_push[es, cstr_at[mem -% 1]];
            set mem = types_member_next[mem -% 1];
        };
        lz_put[adj, m, es];
    };
    return adj;
}

// a module's own run-time initialization: its first global with a computed
// initializer or top-level statement, or 0 (book 18.12.4)
func module_init_static[v: i64] return[i64] {
    if[const_literal[v] != 0 || node_kind[v] == N_NULL] {
        return 1;
    };
    // Wrapping integer sentinels (for example 0 -% 1) are data constants,
    // not module initialization code.
    if[node_kind[v] == N_BINARY && node_a[v] == T_MINUSW
        && node_kind[node_b[v]] == N_INT && node_kind[node_c[v]] == N_INT] {
        return 1;
    };
    // cstr_addr of a literal string is a link-time address constant.
    if[node_kind[v] == N_APPLY && node_name_is[node_a[v], "cstr_addr"] == 1] {
        expr args = node_b[v];
        if[args != 0 && node_kind[args] == N_STR && node_next[args] == 0] {
            return 1;
        };
    };
    return 0;
}

func module_init_item[m: i64] return[i64] {
    if[sema_module_ext[m] != 0] {
        return 0;
    };
    mut it: i64 = node_a[sema_module_prog[m]];
    if[G_graph_only == 1] {
        // the scheduling parent read only its imports (uses_only): its
        // declarations, once, for this check of a module in a cycle
        expr sid  = node_src[sema_module_prog[m]];
        expr toks = lex_source[sid, zork_source_text[sid], zork_source_len[sid]];
        set it    = node_a[parse_program[toks, lex_count[], sid, 0]];
    };
    limit[it != 0] {
        if[is_top_stmt[it] == 1] {
            return it;
        };
        if[node_kind[it] == N_BIND && node_d[it] != 0 && module_init_static[node_d[it]] == 0] {
            return it;
        };
        set it = node_next[it];
    };
    return 0;
}

mut G_scc: i64  = 0; // module -> its import-graph component (use_same_cycle)
mut G_nscc: i64 = 0; // how many modules G_scc covers

// do modules a and b import each other, directly or not?
export func use_same_cycle[a: i64, b: i64] return[i64] {
    if[G_scc == 0 || G_nscc != G_nmods] {
        set G_nscc = G_nmods;
        set G_scc  = scc_of[G_nmods, use_import_graph[]];
    };
    if[a < 0 || b < 0 || a >= G_nscc || b >= G_nscc || a == b] {
        return 0;
    };
    return (lz_at[G_scc, a] == lz_at[G_scc, b]) as i64;
}

// D049 for every import cycle with two modules that initialize at run time
export func use_check_cycles[] {
    expr n     = G_nmods;
    expr adj   = use_import_graph[];
    expr comp  = scc_of[n, adj];
    expr first = smap_new[]; // component -> its first initializing module + 1
    expr csize = fe_alloc[(n +% 1) *% 8];
    mut m: i64 = 0;
    limit[m < n][m +%= 1] {
        lz_put[csize, lz_at[comp, m], lz_at[csize, lz_at[comp, m]] +% 1];
    };
    set m = 0;
    limit[m < n][m +%= 1] {
        if[lz_at[csize, lz_at[comp, m]] < 2] {
            continue;
        };
        expr init = module_init_item[m];
        if[init == 0] {
            continue;
        };
        expr ck   = int_text[lz_at[comp, m]];
        expr prev = smap_get[first, ck];
        if[prev == 0] {
            smap_put[first, ck, m +% 1];
            continue;
        };
        expr b = buf_new[160];
        buf_cstr[b, "Initialization cycle: "];
        buf_cstr[b, module_label[prev -% 1]];
        buf_cstr[b, " and "];
        buf_cstr[b, module_label[m]];
        buf_cstr[b, " import each other (through a cycle) and both initialize at run time"];
        zork_ref["18.6"];
        zork_fix["Give one of them constant initializers only, or break the cycle"];
        zork_report[PH_DRIVER, "D049", cstr_at[buf_cstr_copy[b]], node_src[init], node_pos[init]];
    };
}

// a module's file, for messages
export func module_label[mid: i64] return[cstr] {
    @unsafe {
        expr p: cstr = cstr_at[deref[bitcast[G_modpaths +% mid *% 8, rawptr], i64]];
        if[p == null] {
            return "?";
        };
        return p;
    };
}

// separate compilation (book 18.12): the module behind a source path is
// read from its interface, which the module map names
export func try_unit_module[path: i64, tried: i64] return[i64] {
    if[path_exists[path] == 0] {
        if[buf_len[tried] > 0] {
            buf_cstr[tried, ", "];
        };
        buf_cstr[tried, cstr_at[path]];
        return 0;
    };
    expr e = umap_by_path[cstr_addr[path_abs[cstr_at[path]]]];
    if[e == 0] {
        zork_report[PH_DRIVER, "D041", cat2["No module interface for ", cstr_at[path]], 0 -% 1, 0];
        return 0;
    };
    return load_iface[e];
}

// an interface's use[a::b as x]: the module a.b
export func load_iface_use[u: i64] {
    expr b     = buf_new[64];
    mut c: i64 = use_path[u];
    limit[c != 0] {
        if[buf_len[b] > 0] {
            buf_byte[b, 46];
        };
        buf_mem[b, node_a[c], node_b[c]];
        set c = node_next[c];
    };
    expr e = umap_by_canon[buf_cstr_copy[b]];
    if[e == 0] {
        zork_report[
            PH_DRIVER,
            "D039",
            cat2["Module interface not found: ", cstr_at[buf_cstr_copy[b]]],
            node_src[u],
            node_pos[u],
        ];
        return;
    };
    lz_ask_for[u];
    expr found = load_iface[e];
    lz_ask[0, 0];
    use_set_module[u, found];
}

/*
 * ── on-demand interface declarations (book 18.12.6) ─────────────────────
 *
 * An interface's symbol index (infrastructure/iface) lists the
 * declarations an importer may skip, with the on-demand names each refers
 * to. A load asked for by an importer whose text is known parses the
 * always-loaded text, the declarations whose names that text spells, the
 * index's //@keep names, and what those refer to, transitively. A later
 * importer that spells more names parses only the declarations still
 * missing, onto the same module (all loading precedes analysis).
 * SIGMA_LAZY_IFACE=0 loads every declaration.
 */

mut G_need: i64    = 0;      // the next load's need: a vec of [text, length] importer texts (0: every declaration)
mut G_curneed: i64 = 0;      // the need of the interface whose imports are loading
mut G_idcache: i64 = 0;      // text address -> its identifier set (lz_idents)
mut G_lazy_on: i64 = 0 -% 1; // -1 until SIGMA_LAZY_IFACE is read

func lz_enabled[] return[i64] {
    if[G_lazy_on < 0] {
        set G_lazy_on = 1;
        expr v        = drv_getenv["SIGMA_LAZY_IFACE"];
        if[v != 0 && byte_of[v] == '0' as i64] {
            set G_lazy_on = 0;
        };
    };
    return G_lazy_on;
}

// the next load is asked for by importer text p[0, n) (0: by none known,
// so it loads every declaration)
export func lz_ask[p: i64, n: i64] {
    if[p == 0 || lz_enabled[] == 0] {
        set G_need = 0;
        return;
    };
    set G_need = vec_new[];
    lz_need_add[G_need, p, n];
}

mut G_lz_test: i64 = 0; // lz_test_build: generated test code calls std::test

// a test build: its generated code (the test main, @decl scenarios) calls
// std::test members its own text never spells, so std::test loads whole
export func lz_test_build[on: i64] {
    set G_lz_test = on;
}

// one importer text: [text, length, its identifier set (0: it builds names;
// -1: not read yet, so that a load that never happens costs nothing)]
func lz_need_add[need: i64, p: i64, n: i64] {
    expr pr = fe_alloc[24];
    lz_put[pr, 0, p];
    lz_put[pr, 1, n];
    lz_put[pr, 2, 0 -% 1];
    vec_push[need, cstr_at[pr]];
}

// need with one more importer text (0 stays 0: every declaration)
func lz_need_with[need: i64, p: i64, n: i64] return[i64] {
    if[need == 0 || p == 0] {
        return 0;
    };
    expr v     = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[need]][i +%= 1] {
        vec_push[v, cstr_at[vec_at[need, i]]];
    };
    lz_need_add[v, p, n];
    return v;
}

// does need name nm? (need 0, or a text that builds names: yes)
func lz_has[need: i64, nm: i64] return[i64] {
    if[need == 0] {
        return 1;
    };
    mut i: i64 = 0;
    limit[i < vec_len[need]][i +%= 1] {
        expr pr      = vec_at[need, i];
        mut ids: i64 = lz_at[pr, 2];
        if[ids == 0 -% 1] {
            set ids = lz_idents[lz_at[pr, 0], lz_at[pr, 1]];
            lz_put[pr, 2, ids];
        };
        if[ids == 0 || lz_set_has[ids, nm] == 1] {
            return 1;
        };
    };
    return 0;
}

func lz_ichar[c: i64] return[i64] {
    return ((c >= 'a' as i64 && c <= 'z' as i64) || (c >= 'A' as i64 && c <= 'Z' as i64) || c == '_' as i64 || (c >= '0' as i64 && c <= '9' as i64)) as i64;
}

// the identifiers text p[0, n) spells, or 0 when it builds names at compile
// time (a name hole, ident_(...)): then it may need any declaration
func lz_idents[p: i64, n: i64] return[i64] {
    if[G_idcache == 0] {
        fe_perm_begin[];
        set G_idcache = smap_new[];
        fe_perm_end[];
    };
    expr key = int_text[p];
    expr hit = smap_get[G_idcache, key];
    if[hit == 1] {
        // a text that builds names
        return 0;
    };
    if[hit != 0] {
        return hit;
    };
    expr ids = lz_set_new[];
    expr cls = lz_class_table[];
    @unsafe {
        mut i: i64 = 0;
        limit[i < n] {
            if[deref[bitcast[cls +% deref[bitcast[p +% i, rawptr], u8] as i64, rawptr], u8] == 0] {
                set i += 1;
                continue;
            };
            mut j: i64 = i;
            limit[j < n && deref[bitcast[cls +% deref[bitcast[p +% j, rawptr], u8] as i64, rawptr], u8] != 0][j +%= 1] {};
            if[j < n && byte_at[p, j] == '(' as i64 && byte_at[p, j -% 1] == '_' as i64] {
                smap_put[G_idcache, key, 1];
                return 0;
            };
            lz_set_add[ids, p +% i, j -% i];
            set i = j;
        };
    };
    smap_put[G_idcache, key, ids];
    return ids;
}

mut G_lzclass: i64 = 0; // byte -> 1 for an identifier character

func lz_class_table[] return[i64] {
    if[G_lzclass == 0] {
        expr t     = fe_alloc[256];
        mut c: i64 = 0;
        limit[c < 256][c +%= 1] {
            if[lz_ichar[c] == 1] {
                @unsafe {
                    set deref[bitcast[t +% c, rawptr], u8] = (1) as u8;
                };
            };
        };
        set G_lzclass = t;
    };
    return G_lzclass;
}

/*
 * a set of names in place, without copies: [capacity, count, text
 * addresses, lengths], open addressing on mem_hash
 */
func lz_set_new[] return[i64] {
    expr st = fe_alloc[32];
    lz_put[st, 0, 256];
    lz_put[st, 2, fe_alloc[256 *% 8]];
    lz_put[st, 3, fe_alloc[256 *% 8]];
    return st;
}

// the slot of name q[0, m) in st: its own, or the empty one it would take
func lz_set_slot[st: i64, q: i64, m: i64] return[i64] {
    expr cap   = lz_at[st, 0];
    expr ks    = lz_at[st, 2];
    expr ls    = lz_at[st, 3];
    mut h: i64 = mem_hash[q, m] & (cap -% 1);
    limit {
        expr k = lz_at[ks, h];
        if[k == 0 || (lz_at[ls, h] == m && mem_eq[k, m, cstr_at[q], m] == 1)] {
            return h;
        };
        set h = (h +% 1) & (cap -% 1);
    };
    return 0;
}

func lz_set_add[st: i64, q: i64, m: i64] {
    expr h = lz_set_slot[st, q, m];
    if[lz_at[lz_at[st, 2], h] != 0] {
        return;
    };
    lz_put[lz_at[st, 2], h, q];
    lz_put[lz_at[st, 3], h, m];
    lz_put[st, 1, lz_at[st, 1] +% 1];
    if[lz_at[st, 1] *% 2 > lz_at[st, 0]] {
        // twice the room, every name placed again
        expr oc = lz_at[st, 0];
        expr ok = lz_at[st, 2];
        expr ol = lz_at[st, 3];
        lz_put[st, 0, oc *% 2];
        lz_put[st, 1, 0];
        lz_put[st, 2, fe_alloc[oc *% 16]];
        lz_put[st, 3, fe_alloc[oc *% 16]];
        mut i: i64 = 0;
        limit[i < oc][i +%= 1] {
            if[lz_at[ok, i] != 0] {
                lz_set_add[st, lz_at[ok, i], lz_at[ol, i]];
            };
        };
    };
}

// does st hold the C string nm?
func lz_set_has[st: i64, nm: i64] return[i64] {
    expr m = cstr_len[cstr_at[nm]];
    return (lz_at[lz_at[st, 2], lz_set_slot[st, nm, m]] != 0) as i64;
}

// the asked-for need (lz_has), or 0 for every declaration
func lz_take_need[] return[i64] {
    expr need  = G_need;
    set G_need = 0;
    if[lz_enabled[] == 0] {
        return 0;
    };
    return need;
}

// the decimal number at p[i, ...)
func lz_num[p: i64, n: i64, i: i64] return[i64] {
    mut v: i64 = 0;
    mut j: i64 = i;
    limit[j < n && byte_at[p, j] >= '0' as i64 && byte_at[p, j] <= '9' as i64][j +%= 1] {
        set v = v *% 10 +% (byte_at[p, j] -% '0' as i64);
    };
    return v;
}

func lz_at[r: i64, k: i64] return[i64] {
    @unsafe {
        return deref[bitcast[r +% k *% 8, rawptr], i64];
    };
}

func lz_put[r: i64, k: i64, v: i64] {
    @unsafe {
        set deref[bitcast[r +% k *% 8, rawptr], i64] = v;
    };
}

/*
 * an entry: [start, end, name, deps vec, state, owner module] (state 0 not
 * loaded, 1 loaded, 2 marked for loading now); a group, one module or
 * every member of a directory package: [entries vec, name -> entries vec,
 * keep names vec, how many entries are not loaded]
 */
func lz_group_new[] return[i64] {
    expr g = fe_alloc[32];
    lz_put[g, 0, vec_new[]];
    lz_put[g, 1, smap_new[]];
    lz_put[g, 2, vec_new[]];
    return g;
}

// the space-separated words of p[w, le), pushed onto out as C strings
func lz_words[p: i64, w0: i64, le: i64, out: i64] {
    mut w: i64 = w0;
    limit[w < le] {
        mut we: i64 = w;
        limit[we < le && byte_at[p, we] != 32][we +%= 1] {};
        if[we > w] {
            vec_push[out, cstr_at[fe_cstr_of[p +% w, we -% w]]];
        };
        set w = we +% 1;
    };
}

// one "//@lazy <start> <end> <name> <dep>..." line into group g -> its entry
func lz_entry_line[p: i64, n: i64, i: i64, le: i64, g: i64] return[i64] {
    expr en    = fe_alloc[48];
    expr words = vec_new[];
    lz_words[p, i +% 8, le, words];
    if[vec_len[words] < 3] {
        return 0;
    };
    lz_put[en, 0, lz_num[vec_at[words, 0], cstr_len[cstr_at[vec_at[words, 0]]], 0]];
    lz_put[en, 1, lz_num[vec_at[words, 1], cstr_len[cstr_at[vec_at[words, 1]]], 0]];
    lz_put[en, 2, vec_at[words, 2]];
    expr deps  = vec_new[];
    mut k: i64 = 3;
    limit[k < vec_len[words]][k +%= 1] {
        vec_push[deps, cstr_at[vec_at[words, k]]];
    };
    lz_put[en, 3, deps];
    vec_push[lz_at[g, 0], cstr_at[en]];
    lz_put[g, 3, lz_at[g, 3] +% 1];
    expr byname  = lz_at[g, 1];
    mut lst: i64 = smap_get[byname, lz_at[en, 2]];
    if[lst == 0] {
        set lst = vec_new[];
        smap_put[byname, lz_at[en, 2], lst];
    };
    vec_push[lst, cstr_at[en]];
    return en;
}

// text p[0, n)'s index into group g -> its entries (a vec), or 0 when it has
// none; at[0] gets where the index starts (the end of the declarations)
func lz_read_index[p: i64, n: i64, g: i64, at: i64] return[i64] {
    if[n < 10 || byte_at[p, n -% 1] != 10] {
        return 0;
    };
    mut ls: i64 = n -% 1;
    limit[ls > 0 && byte_at[p, ls -% 1] != 10][ls -%= 1] {};
    if[n -% ls < 10 || mem_eq[p +% ls, 9, "//@index ", 9] == 0] {
        return 0;
    };
    expr ix = lz_num[p, n, ls +% 9];
    if[ix > ls] {
        return 0;
    };
    lz_put[at, 0, ix];
    expr ents  = vec_new[];
    mut i: i64 = ix;
    limit[i < ls] {
        mut le: i64 = i;
        limit[le < n && byte_at[p, le] != 10][le +%= 1] {};
        if[le -% i > 8 && mem_eq[p +% i, 8, "//@lazy ", 8] == 1] {
            expr en = lz_entry_line[p, n, i, le, g];
            if[en != 0] {
                vec_push[ents, cstr_at[en]];
            };
        } elif[le -% i >= 7 && mem_eq[p +% i, 7, "//@keep", 7] == 1] {
            lz_words[p, i +% 7, le, lz_at[g, 2]];
        };
        set i = le +% 1;
    };
    return ents;
}

// module mid's interface text p[0, n): the private names its index lists
// (//@private), which it left out, so that naming one is C040
func lz_private_names[mid: i64, p: i64, n: i64] {
    if[n < 10 || byte_at[p, n -% 1] != 10] {
        return;
    };
    mut ls: i64 = n -% 1;
    limit[ls > 0 && byte_at[p, ls -% 1] != 10][ls -%= 1] {};
    if[n -% ls < 10 || mem_eq[p +% ls, 9, "//@index ", 9] == 0] {
        return;
    };
    mut i: i64 = lz_num[p, n, ls +% 9];
    limit[i < ls] {
        mut le: i64 = i;
        limit[le < n && byte_at[p, le] != 10][le +%= 1] {};
        if[le -% i > 11 && mem_eq[p +% i, 11, "//@private ", 11] == 1] {
            mut w: i64 = i +% 11;
            limit[w < le] {
                mut we: i64 = w;
                limit[we < le && byte_at[p, we] != 32][we +%= 1] {};
                if[we > w] {
                    module_private_add[mid, p +% w, we -% w];
                };
                set w = we +% 1;
            };
        };
        set i = le +% 1;
    };
}

func lz_mark[g: i64, en: i64, work: i64] {
    if[lz_at[en, 4] == 0] {
        lz_put[en, 4, 2];
        lz_put[g, 3, lz_at[g, 3] -% 1];
        vec_push[work, cstr_at[en]];
    };
}

func lz_mark_name[g: i64, nm: i64, work: i64] {
    expr lst = smap_get[lz_at[g, 1], nm];
    if[lst == 0] {
        return;
    };
    mut i: i64 = 0;
    limit[i < vec_len[lst]][i +%= 1] {
        lz_mark[g, vec_at[lst, i], work];
    };
}

/*
 * mark what the importer's identifiers name (need 0: everything) and, on
 * a first load (seed = 1), what the always-loaded text names, then what
 * the marked ones refer to -> the newly marked entries (state 2)
 */
func lz_close[g: i64, need: i64, seed: i64] return[i64] {
    expr work = vec_new[];
    if[lz_at[g, 3] == 0] {
        return work;
    };
    expr all   = lz_at[g, 0];
    mut i: i64 = 0;
    limit[i < vec_len[all]][i +%= 1] {
        expr en = vec_at[all, i];
        if[lz_at[en, 4] == 0 && lz_has[need, lz_at[en, 2]] == 1] {
            lz_mark[g, en, work];
        };
    };
    if[seed == 1] {
        expr keeps = lz_at[g, 2];
        set i      = 0;
        limit[i < vec_len[keeps]][i +%= 1] {
            lz_mark_name[g, vec_at[keeps, i], work];
        };
        // std::io is recognized by what it exports (features/io)
        lz_mark_name[g, cstr_addr["println"], work];
        lz_mark_name[g, cstr_addr["readln"], work];
    };
    set i = 0;
    limit[i < vec_len[work]][i +%= 1] {
        expr deps  = lz_at[vec_at[work, i], 3];
        mut d: i64 = 0;
        limit[d < vec_len[deps]][d +%= 1] {
            lz_mark_name[g, vec_at[deps, d], work];
        };
    };
    return work;
}

// text p[0, at) without the entries of ents that are not marked; the marked
// ones are loaded now
func lz_filter[p: i64, at: i64, ents: i64] return[i64] {
    expr b       = buf_new[at +% 1];
    mut pos: i64 = 0;
    mut i: i64   = 0;
    limit[i < vec_len[ents]][i +%= 1] {
        expr en = vec_at[ents, i];
        if[lz_at[en, 4] == 0 && lz_at[en, 0] >= pos && lz_at[en, 1] <= at] {
            buf_mem[b, p +% pos, lz_at[en, 0] -% pos];
            set pos = lz_at[en, 1];
        } elif[lz_at[en, 4] == 2] {
            lz_put[en, 4, 1];
        };
    };
    if[pos < at] {
        buf_mem[b, p +% pos, at -% pos];
    };
    return b;
}

// a module's on-demand record: [text, length, entries, source id, group,
// the importer texts already asked of it, 1 once everything was]
func lz_record[mid: i64, p: i64, n: i64, ents: i64, sid: i64, g: i64] {
    expr r = fe_alloc[56];
    lz_put[r, 5, smap_new[]];
    lz_put[r, 0, p];
    lz_put[r, 1, n];
    lz_put[r, 2, ents];
    lz_put[r, 3, sid];
    lz_put[r, 4, g];
    use_ensure_modcap[mid +% 1];
    lz_put[G_lzmem, mid, r];
    if[ents != 0] {
        mut i: i64 = 0;
        limit[i < vec_len[ents]][i +%= 1] {
            lz_put[vec_at[ents, i], 5, mid];
        };
    };
}

func lz_rec_of[mid: i64] return[i64] {
    if[mid < 0 || mid >= G_modcap || G_lzmem == 0] {
        return 0;
    };
    return lz_at[G_lzmem, mid];
}

// the marked (state 2) entries of module ow, in text order, parsed onto
// its program
func lz_load_more[ow: i64, all: i64] {
    expr orc   = lz_rec_of[ow];
    expr b     = buf_new[256];
    mut k: i64 = 0;
    limit[k < vec_len[all]][k +%= 1] {
        expr en = vec_at[all, k];
        if[lz_at[en, 4] == 2 && lz_at[en, 5] == ow] {
            lz_put[en, 4, 1];
            buf_mem[b, lz_at[orc, 0] +% lz_at[en, 0], lz_at[en, 1] -% lz_at[en, 0]];
        };
    };
    if[buf_len[b] == 0] {
        return;
    };
    expr toks     = lex_source[lz_at[orc, 3], buf_data[b], buf_len[b]];
    expr frag     = parse_program[toks, lex_count[], lz_at[orc, 3], 0];
    expr prog     = sema_module_prog[ow];
    mut tail: i64 = node_a[prog];
    if[tail == 0] {
        node_set_a[prog, cstr_at[node_a[frag]]];
        lz_ask_imports[ow, buf_data[b], buf_len[b]];
        return;
    };
    limit[node_next[tail] != 0] {
        set tail = node_next[tail];
    };
    node_set_next[tail, node_a[frag]];
    lz_ask_imports[ow, buf_data[b], buf_len[b]];
}

// what newly loaded text p[0, n) of module m names, from m's imports
func lz_ask_imports[m: i64, p: i64, n: i64] {
    expr need = vec_new[];
    lz_need_add[need, p, n];
    mut it: i64 = node_a[sema_module_prog[m]];
    limit[it != 0] {
        if[use_is[it] == 1 && use_module[it] != 0] {
            lz_require[use_module[it] -% 1, need];
        };
        set it = node_next[it];
    };
}

/*
 * a loaded module asked for again: the declarations the new importer
 * needs that are not loaded yet are parsed (each module's in text order)
 * and appended to their module's program
 */
func lz_require[mid: i64, need: i64] {
    expr r = lz_rec_of[mid];
    if[r == 0 || lz_at[r, 6] == 1] {
        return;
    };
    // only the importer texts not asked of it before
    expr nn = lz_unasked[r, need];
    if[need != 0 && nn == 0] {
        return;
    };
    // what it re-exports is asked for by its importers too
    mut it: i64 = node_a[sema_module_prog[mid]];
    limit[it != 0] {
        if[use_is[it] == 1 && use_is_export[it] == 1 && use_module[it] != 0] {
            lz_require[
                use_module[it] -% 1,
                lz_need_with[nn, zork_source_text[lz_at[r, 3]], zork_source_len[lz_at[r, 3]]],
            ];
        };
        set it = node_next[it];
    };
    expr g     = lz_at[r, 4];
    expr fresh = lz_close[g, nn, 0];
    // each owner once
    expr done  = smap_new[];
    mut i: i64 = 0;
    limit[i < vec_len[fresh]][i +%= 1] {
        expr ow = lz_at[vec_at[fresh, i], 5];
        expr ok = int_text[ow];
        if[smap_get[done, ok] == 0] {
            smap_put[done, ok, 1];
            lz_load_more[ow, lz_at[g, 0]];
        };
    };
}

// need's texts that record r was not asked with yet, now noted as asked
// (0: none new; need 0 marks r as fully asked)
func lz_unasked[r: i64, need: i64] return[i64] {
    if[need == 0] {
        lz_put[r, 6, 1];
        return 0;
    };
    mut out: i64 = 0;
    mut i: i64   = 0;
    limit[i < vec_len[need]][i +%= 1] {
        expr pr = vec_at[need, i];
        expr k  = int_text[lz_at[pr, 0]];
        if[smap_get[lz_at[r, 5], k] == 0] {
            smap_put[lz_at[r, 5], k, 1];
            if[out == 0] {
                set out = vec_new[];
            };
            vec_push[out, cstr_at[pr]];
        };
    };
    return out;
}

// the next load is for use u: its importer's text decides what it needs;
// a re-export needs every declaration (its importers' needs are unknown)
func lz_ask_for[u: i64] {
    if[G_lz_test == 1] {
        expr rn = cstr_addr[use_relname[u]];
        if[cstr_len[cstr_at[rn]] >= 8 && mem_eq[rn, 8, "std/test", 8] == 1] {
            lz_ask[0, 0];
            return;
        };
    };
    // the text of the importer as loaded (an interface's declarations that
    // load later ask again, lz_load_more)
    expr sp = zork_source_text[node_src[u]];
    expr sn = zork_source_len[node_src[u]];
    if[use_is_export[u] == 1] {
        // a re-export: what this module's importers need, and what it names
        if[lz_enabled[] == 1] {
            set G_need = lz_need_with[G_curneed, sp, sn];
        };
    } elif[sp != 0] {
        lz_ask[sp, sn];
        if[G_curneed != 0 && G_need != 0] {
            // and what the importers above spell: a diagnostic's hint names
            // the module that declares a name (book 11.3), however deep
            set G_need = lz_need_with[G_curneed, sp, sn];
        };
    } elif[G_iface_p != 0] {
        lz_ask[G_iface_p, G_iface_n];
    } else {
        lz_ask[0, 0];
    };
}

// load_iface(map entry) -> module id + 1: the interface, parsed once
export func load_iface[e: i64] return[i64] {
    expr ma0 = fe_alloc_total[];
    expr r   = load_iface_in[e];
    if[fe_alloc_logging[] >= 1] {
        err_cstr["memstat iface "];
        err_int[(fe_alloc_total[] -% ma0) / 1024];
        err_cstr[" KB "];
        @unsafe {
            err_cstr[cstr_at[deref[bitcast[e +% 16, rawptr], i64]]];
        };
        err_cstr["\n"];
    };
    return r;
}

func load_iface_in[e: i64] return[i64] {
    @unsafe {
        expr need  = lz_take_need[];
        expr key   = deref[bitcast[e +% 8, rawptr], i64];
        expr known = smap_get[G_modkeymap, key];
        if[known != 0] {
            lz_require[known -% 1, need];
            return known;
        };
        expr ip  = deref[bitcast[e +% 16, rawptr], i64];
        expr src = read_file[ip];
        if[src != 0 && buf_len[src] > 14 && mem_eq[buf_data[src], 14, "//@sigma-unit\n", 14] == 1] {
            load_unit_iface[e, src, need];
            return smap_get[G_modkeymap, key];
        };
        if[src == 0] {
            zork_report[
                PH_DRIVER,
                "D041",
                cat2["Failed to load the module interface ", cstr_at[ip]],
                0 -% 1,
                0,
            ];
            return 0;
        };
        /*
         * names the source file, not the cache path; positions inside the
         * interface are canonical lines, so the renderer shows no line or
         * snippet for this source (zork/sources)
         * its declarations that no importer names stay unparsed
         */
        expr grp      = lz_group_new[];
        expr ixat     = fe_alloc[8];
        mut ents: i64 = 0;
        if[lz_enabled[] == 1] {
            set ents = lz_read_index[buf_data[src], buf_len[src], grp, ixat];
        };
        mut text: i64 = src;
        if[ents != 0] {
            lz_close[grp, need, 1];
            set text = lz_filter[buf_data[src], lz_at[ixat, 0], ents];
        };
        expr sid = zork_add_interface[
            deref[bitcast[e +% 8, rawptr], i64],
            buf_data[text],
            buf_len[text],
            deref[bitcast[e, rawptr], i64],
        ];
        expr toks = lex_source[sid, buf_data[text], buf_len[text]];
        expr prog = parse_program[toks, lex_count[], sid, 0];
        node_set_f[prog, 1];
        expr mid = sema_add_module[prog, cstr_at[deref[bitcast[e, rawptr], i64]]];
        lz_private_names[mid, buf_data[src], buf_len[src]];
        if[lz_enabled[] == 1] {
            lz_record[mid, buf_data[src], buf_len[src], ents, sid, grp];
            lz_unasked[lz_rec_of[mid], need];
        };
        use_ensure_modcap[mid +% 1];
        sema_set_module_ext[mid, 1];
        sema_set_module_script[mid, script_path[deref[bitcast[e +% 8, rawptr], i64]]];
        if[deref[bitcast[e +% 24, rawptr], i64] != 0] {
            // from a library dependency's manifest: its object is linked, not
            // compiled again (book 24.5)
            unit_set_lib[mid, deref[bitcast[e, rawptr], i64], deref[bitcast[e +% 24, rawptr], i64], ip];
        };
        set deref[bitcast[G_modpaths +% mid *% 8, rawptr], i64] = ip;
        types_set_modpath[mid, ip];
        types_set_package[mid, use_package_key[deref[bitcast[e +% 8, rawptr], i64]]];
        set deref[bitcast[G_modkeys +% mid *% 8, rawptr], i64] = key;
        smap_put[G_modkeymap, key, mid +% 1];
        set G_nmods = mid +% 1;
        // restored after: the interface that imports this one goes on
        expr sv_p     = G_iface_p;
        expr sv_n     = G_iface_n;
        expr sv_need  = G_curneed;
        set G_iface_p = buf_data[src];
        set G_iface_n = buf_len[src];
        set G_curneed = need;
        load_module_uses[mid, prog, ip];
        set G_iface_p = sv_p;
        set G_iface_n = sv_n;
        set G_curneed = sv_need;
        return mid +% 1;
    };
}

// the end of the line that starts at i
func pk_eol[p: i64, n: i64, i: i64] return[i64] {
    mut j: i64 = i;
    limit[j < n && byte_at[p, j] != 10][j +%= 1] {};
    return j;
}

// the next "\n//@member " at or after i, as the offset of its '/', or n
func pk_next_member[p: i64, n: i64, i: i64] return[i64] {
    mut j: i64 = i;
    limit[j +% 10 <= n][j +%= 1] {
        if[(j == 0 || byte_at[p, j -% 1] == 10) && mem_eq[p +% j, 10, "//@member ", 10] == 1] {
            return j;
        };
    };
    return n;
}

// word k (0-based, space separated) of the line p[i, j) as a C string
func pk_word[p: i64, i: i64, j: i64, k: i64] return[i64] {
    mut a: i64 = i;
    mut w: i64 = 0;
    limit[w < k && a < j] {
        limit[a < j && byte_at[p, a] != 32][a +%= 1] {};
        limit[a < j && byte_at[p, a] == 32][a +%= 1] {};
        set w += 1;
    };
    mut b: i64 = a;
    limit[b < j && byte_at[p, b] != 32][b +%= 1] {};
    return fe_cstr_of[p +% a, b -% a];
}

/*
 * a unit's interface when the unit compiles several modules (driver/unit:
 * a directory package, an import cycle, or both):
 *   //@sigma-unit
 *   //@package <symbol prefix> <directory/>      (each aggregate)
 *   //@member <symbol prefix> <source path> <its package's prefix, or ->
 *   <that member's interface> ...
 * Every member becomes an interface module of its own (its declarations,
 * imports and symbol prefix), and an aggregate stands for each directory,
 * as try_package makes them from source. All of them are registered
 * before any member's imports load, so members importing each other (a
 * cycle) find one another.
 */
export func load_unit_iface[e: i64, src: i64, need: i64] {
    @unsafe {
        expr p      = buf_data[src];
        expr n      = buf_len[src];
        expr ip     = deref[bitcast[e +% 16, rawptr], i64];
        expr libobj = deref[bitcast[e +% 24, rawptr], i64];
        // a library's unit: every module is the library's (its one object is
        // linked once, driver/unit)
        mut at: i64  = pk_eol[p, n, 0] +% 1;
        expr aggs    = smap_new[]; // prefix -> aggregate id + 1
        expr agglist = vec_new[];
        expr grp     = lz_group_new[];
        limit[at < n && at +% 11 <= n && mem_eq[p +% at, 11, "//@package ", 11] == 1] {
            expr le   = pk_eol[p, n, at];
            expr asym = pk_word[p, at, le, 1];
            expr dkey = pk_word[p, at, le, 2];
            set at    = le +% 1;
            if[smap_get[G_modkeymap, dkey] != 0] {
                return;
            };
            expr sid  = zork_add_interface[dkey, cstr_addr[""], 0, asym];
            expr toks = lex_source[sid, cstr_addr[""], 0];
            expr prog = parse_program[toks, lex_count[], sid, 0];
            node_set_f[prog, 1];
            expr agg = sema_add_module[prog, cstr_at[asym]];
            use_ensure_modcap[agg +% 1];
            sema_set_module_ext[agg, 1];
            if[libobj != 0] {
                unit_set_lib[agg, asym, libobj, ip];
            };
            set deref[bitcast[G_modpaths +% agg *% 8, rawptr], i64] = ip;
            types_set_modpath[agg, ip];
            types_set_aggregate[agg];
            set deref[bitcast[G_modkeys +% agg *% 8, rawptr], i64] = dkey;
            smap_put[G_modkeymap, dkey, agg +% 1];
            set G_nmods = agg +% 1;
            smap_put[aggs, asym, agg +% 1];
            vec_push[agglist, cstr_at[agg]];
            lz_record[agg, 0, 0, 0, sid, grp];
            lz_unasked[lz_rec_of[agg], need];
        };
        // the members' indexes first: one group, since siblings and cycle
        // peers refer to each other by name; then every member; then their
        // imports
        expr mstart = vec_new[];
        expr ments  = vec_new[];
        expr mixat  = vec_new[];
        expr mids   = vec_new[];
        set at      = pk_next_member[p, n, at];
        limit[at < n] {
            expr le       = pk_eol[p, n, at];
            mut body: i64 = le +% 1;
            if[body > n] {
                set body = n;
            };
            expr stop     = pk_next_member[p, n, body];
            expr ixat     = fe_alloc[8];
            mut ents: i64 = 0;
            if[lz_enabled[] == 1] {
                set ents = lz_read_index[p +% body, stop -% body, grp, ixat];
            };
            vec_push[mstart, cstr_at[at]];
            vec_push[ments, cstr_at[ents]];
            vec_push[mixat, cstr_at[deref[bitcast[ixat, rawptr], i64]]];
            set at = stop;
        };
        lz_close[grp, need, 1];
        mut mk: i64 = 0;
        limit[mk < vec_len[mstart]][mk +%= 1] {
            expr mat      = vec_at[mstart, mk];
            expr le       = pk_eol[p, n, mat];
            expr msym     = pk_word[p, mat, le, 1];
            expr mpath    = pk_word[p, mat, le, 2];
            expr mpkg     = pk_word[p, mat, le, 3];
            mut body: i64 = le +% 1;
            if[body > n] {
                set body = n;
            };
            expr stop   = pk_next_member[p, n, body];
            expr ents   = vec_at[ments, mk];
            mut bp: i64 = p +% body;
            mut bn: i64 = stop -% body;
            if[ents != 0] {
                expr ft = lz_filter[p +% body, vec_at[mixat, mk], ents];
                set bp  = buf_data[ft];
                set bn  = buf_len[ft];
            };
            if[smap_get[G_modkeymap, mpath] != 0] {
                continue;
            };
            expr msid  = zork_add_interface[mpath, bp, bn, msym];
            expr mtoks = lex_source[msid, bp, bn];
            expr mprog = parse_program[mtoks, lex_count[], msid, 0];
            node_set_f[mprog, 1];
            expr mid = sema_add_module[mprog, cstr_at[msym]];
            lz_private_names[mid, p +% body, stop -% body];
            use_ensure_modcap[mid +% 1];
            sema_set_module_ext[mid, 1];
            sema_set_module_script[mid, script_path[mpath]];
            if[libobj != 0] {
                unit_set_lib[mid, msym, libobj, ip];
            };
            set deref[bitcast[G_modpaths +% mid *% 8, rawptr], i64] = ip;
            types_set_modpath[mid, ip];
            types_set_package[mid, use_package_key[mpath]];
            set deref[bitcast[G_modkeys +% mid *% 8, rawptr], i64] = mpath;
            smap_put[G_modkeymap, mpath, mid +% 1];
            set G_nmods = mid +% 1;
            expr owner  = smap_get[aggs, mpkg];
            if[owner != 0] {
                types_add_member[owner -% 1, mid];
            };
            lz_record[mid, p +% body, stop -% body, ents, msid, grp];
            vec_push[mids, cstr_at[mid]];
        };
        set mk = 0;
        limit[mk < vec_len[mids]][mk +%= 1] {
            expr mid      = vec_at[mids, mk];
            expr r        = lz_rec_of[mid];
            expr sv_p     = G_iface_p;
            expr sv_n     = G_iface_n;
            expr sv_need  = G_curneed;
            set G_iface_p = lz_at[r, 0];
            set G_iface_n = lz_at[r, 1];
            set G_curneed = need;
            load_module_uses[mid, sema_module_prog[mid], ip];
            set G_iface_p = sv_p;
            set G_iface_n = sv_n;
            set G_curneed = sv_need;
        };
        set mk = 0;
        limit[mk < vec_len[agglist]][mk +%= 1] {
            expr agg                                                = vec_at[agglist, mk];
            set deref[bitcast[G_modstate +% agg *% 8, rawptr], i64] = 2;
            topo_add[agg];
        };
    };
}

export func use_mod_count[] return[i64] {
    return G_nmods;
}

export func use_mod_path[m: i64] return[cstr] {
    @unsafe {
        return cstr_at[deref[bitcast[G_modpaths +% m *% 8, rawptr], i64]];
    };
}

export func use_mod_is_header[m: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_modhdr +% m *% 8, rawptr], i64];
    };
}

export func use_topo_at[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_topo +% i *% 8, rawptr], i64];
    };
}

export func use_ntopo[] return[i64] {
    return G_ntopo;
}

export func use_libdirs[] return[i64] {
    return G_libdirs;
}

export func use_nlib[] return[i64] {
    return G_nlib;
}

/*
 * ── unimported standard library names ───────────────────────────────────
 *
 * A name that no loaded module exports may still live in the standard
 * library. Its sources are the only always-present index (a module cache
 * may not exist yet), so this scans them on the error path. Only lines at
 * column 1 that declare or re-export a public name count; the first match
 * is enough for a hint.
 */

func std_ident_start[c: i64] return[i64] {
    if[(c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95] {
        return 1;
    };
    return 0;
}

func std_ident_char[c: i64] return[i64] {
    if[std_ident_start[c] == 1 || (c >= 48 && c <= 57)] {
        return 1;
    };
    return 0;
}

func std_word_end[p: i64, n: i64, i: i64] return[i64] {
    mut j: i64 = i;
    limit[j < n && std_ident_char[byte_at[p, j]] == 1][j +%= 1] {
    };
    return j;
}

func std_word_is[p: i64, start: i64, end: i64, w_text: cstr] return[i64] {
    return mem_eq[p +% start, end -% start, w_text, cstr_len[w_text]];
}

func std_skip[p: i64, n: i64, i: i64] return[i64] {
    mut j: i64 = i;
    limit[j < n && (byte_at[p, j] == ' ' as i64 || byte_at[p, j] == '\t' as i64)][j +%= 1] {
    };
    return j;
}

// is s a word that starts a top-level declaration?
func is_decl_word[s: str] return[i64] {
    return match s {
        "func" => 1,
        "const" => 1,
        "type" => 1,
        "store" => 1,
        "errset" => 1,
        "enum" => 1,
        "union" => 1,
        "pred" => 1,
        "op" => 1,
        _ => 0,
    };
}

// is s a modifier before a top-level declaration?
func is_modifier_word[s: str] return[i64] {
    return match s {
        "public" => 1,
        "pure" => 1,
        "readonly" => 1,
        "isolated" => 1,
        "unsafe" => 1,
        "defaults" => 1,
        "effect" => 1,
        "derive" => 1,
        "noescape" => 1,
        _ => 0,
    };
}

// does this top-level line declare or export `name`?
func std_line_hit[p: i64, n: i64, name: i64, nlen: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr c0 = byte_at[p, 0];
    if[c0 == 32 || c0 == 9 || c0 == 47 || c0 == 10 || c0 == 13] {
        return 0;
    };
    mut i: i64        = 0;
    mut exported: i64 = 0;
    limit[i < n] {
        set i = std_skip[p, n, i];
        if[i >= n] {
            break;
        };
        expr start = i;
        set i      = std_word_end[p, n, i];
        if[i == start] {
            break;
        };
        if[std_word_is[p, start, i, "private"] == 1 || std_word_is[p, start, i, "internal"] == 1] {
            return 0;
        };
        if[std_word_is[p, start, i, "export"] == 1] {
            set exported = 1;
            continue;
        };
        if[is_decl_word[str_of[p +% start, i -% start]] == 1] {
            set i = std_skip[p, n, i];
            if[i >= n || std_ident_start[byte_at[p, i]] == 0] {
                return 0;
            };
            expr ns = i;
            set i   = std_word_end[p, n, i];
            if[mem_eq[p +% ns, i -% ns, cstr_at[name], nlen] == 1] {
                return 1;
            };
            return 0;
        };
        if[std_word_is[p, start, i, "use"] == 1] {
            if[exported == 0] {
                return 0;
            };
            limit[i < n && byte_at[p, i] != '[' as i64][i +%= 1] {
            };
            if[i >= n] {
                return 0;
            };
            set i += 1;
            limit[i < n] {
                limit[i < n && (byte_at[p, i] == ' ' as i64 || byte_at[p, i] == ',' as i64)][i +%= 1] {
                };
                if[i >= n || byte_at[p, i] == ']' as i64] {
                    break;
                };
                if[std_ident_start[byte_at[p, i]] == 1] {
                    expr ws = i;
                    set i   = std_word_end[p, n, i];
                    if[std_word_is[p, ws, i, "from"] == 1] {
                        break;
                    };
                    if[mem_eq[p +% ws, i -% ws, cstr_at[name], nlen] == 1] {
                        return 1;
                    };
                } else {
                    set i += 1;
                };
            };
            return 0;
        };
        if[is_modifier_word[str_of[p +% start, i -% start]] == 1] {
            continue;
        };
        return 0;
    };
    return 0;
}

// a source file's top-level declaration lines
func std_decl_hit[data: i64, n: i64, name: i64, nlen: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < n] {
        expr ls = i;
        limit[i < n && byte_at[data, i] != '\n' as i64][i +%= 1] {
        };
        if[std_line_hit[data +% ls, i -% ls, name, nlen] == 1] {
            return 1;
        };
        if[i < n] {
            set i += 1;
        };
    };
    return 0;
}

// std/core/strings -> std::core::strings
func std_mod_path[rel: i64] return[i64] {
    mut n: i64 = cstr_len[cstr_at[rel]];
    if[n >= 4 && range_is[rel +% n -% 4, 4, ".sig"] == 1] {
        set n -= 4;
    };
    expr b     = buf_new[64];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[byte_at[rel, i] == '/' as i64] {
            buf_cstr[b, "::"];
        } else {
            buf_byte[b, byte_at[rel, i]];
        };
    };
    return buf_cstr_copy[b];
}

func std_scan_entry[dir: i64, rel: i64, e: i64, name: i64, nlen: i64] return[i64] {
    expr nm = dirent_name[e];
    if[byte_of[cstr_addr[nm]] == '.' as i64] {
        return 0;
    };
    expr full = cstr_addr[cat2[cstr_at[dir], nm]];
    if[dirent_is_dir_at[e, full] == 1] {
        return std_scan[cstr_addr[cat2[cstr_at[full], "/"]], cat3[cstr_at[rel], nm, "/"], name, nlen];
    };
    expr nl = cstr_len[nm];
    if[nl < 4 || range_is[cstr_addr[nm] +% nl -% 4, 4, ".sig"] == 0] {
        return 0;
    };
    expr src = read_file[full];
    if[src == 0 || std_decl_hit[buf_data[src], buf_len[src], name, nlen] == 0] {
        return 0;
    };
    return std_mod_path[cstr_addr[cat2[cstr_at[rel], nm]]];
}

// recursive scan of one directory; rel has a trailing '/', dir too
func std_scan[dir: i64, rel_text: cstr, name: i64, nlen: i64] return[i64] {
    expr rel     = cstr_addr[rel_text];
    expr entries = dir_entries[dir];
    if[entries == 0] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < vec_len[entries]][i +%= 1] {
        expr found = std_scan_entry[dir, rel, vec_at[entries, i], name, nlen];
        if[found != 0] {
            return found;
        };
    };
    return 0;
}

// the std module that exports this name, as a use path, or 0
export func stdlib_lives_in[name: i64, nlen: i64] return[i64] {
    use_rootmap_init[];
    @unsafe {
        // Name bytes are copied into a terminated key: identifier storage
        // need not have a NUL immediately after nlen.
        expr kb = buf_new[nlen +% 1];
        buf_mem[kb, name, nlen];
        expr key = buf_cstr_copy[kb];
        expr hit = smap_get[G_stdmap, key];
        if[hit != 0] {
            return hit -% 1;
        };
        expr dirs = use_libdirs[];
        if[dirs == 0] {
            smap_put[G_stdmap, key, 1];
            return 0;
        };
        expr b = buf_new[256];
        buf_cstr[b, cstr_at[deref[bitcast[dirs, rawptr], i64]]];
        expr d  = buf_data[b];
        expr dl = buf_len[b];
        if[dl == 0 || byte_at[d, dl -% 1] != '/' as i64] {
            buf_byte[b, 47];
        };
        buf_cstr[b, "std/"];
        mut found: i64 = 0;
        if[dir_exists[buf_cstr_copy[b]] == 1] {
            set found = std_scan[buf_cstr_copy[b], "std/", name, nlen];
        };
        smap_put[G_stdmap, key, found +% 1];
        return found;
    };
}

// use header "x.h" (book 26.4.3): the preprocessed header becomes a module
// of foreign declarations named after its stem (or the alias); a brace
// list also imports those names flat
export func load_header_use[u: i64] {
    @unsafe {
        fe_note_nocache[];
        expr name      = use_header[u];
        mut hpath: i64 = 0;
        mut i: i64     = 0;
        // the name is written into #include "name" for sigcc: a quote, a
        // backslash or a control byte (a newline) would add C of its own
        // (as Go's cgo newline-in-path CVE-2023-29402)
        limit[byte_at[name, i] != 0][i +%= 1] {
            expr hc = deref[bitcast[name +% i, rawptr], u8] as i64;
            if[hc < 32 || hc == 34 || hc == 92 || hc == 127] {
                zork_report[
                    PH_DRIVER,
                    "D040",
                    "A C header name cannot hold a quote, a backslash or a control character",
                    node_src[u],
                    node_pos[u],
                ];
                return;
            };
        };
        set i = 0;
        limit[i < G_nhdr][i +%= 1] {
            if[cstr_eq[deref[bitcast[G_hdrnames +% i *% 8, rawptr], i64], cstr_at[name]] == 1] {
                set hpath = deref[bitcast[G_hdrpaths +% i *% 8, rawptr], i64];
            };
        };
        expr key = buf_new[64];
        buf_cstr[key, "<header "];
        buf_cstr[key, cstr_at[name]];
        buf_cstr[key, ">"];
        expr keyc: cstr = cstr_at[buf_cstr_copy[key]];
        mut mid: i64    = 0 -% 1;
        set i           = 0;
        limit[i < G_nmods][i +%= 1] {
            if[cstr_eq[deref[bitcast[G_modpaths +% i *% 8, rawptr], i64], keyc] == 1] {
                set mid = i;
            };
        };
        if[mid < 0] {
            mut src: i64 = 0;
            if[hpath == 0] {
                set hpath = drv_header[name, zork_source_path[node_src[u]]];
            };
            if[hpath != 0] {
                set src = read_file[hpath];
            };
            if[src == 0 || buf_len[src] == 0] {
                expr m = buf_new[96];
                buf_cstr[m, "C header not found or failed to preprocess: "];
                buf_cstr[m, cstr_at[name]];
                zork_report[PH_DRIVER, "D040", cstr_at[buf_cstr_copy[m]], node_src[u], node_pos[u]];
                return;
            };
            cdecls_set_origin[name, zork_source_path[node_src[u]]];
            if[use_alias[u] != 0] {
                cdecls_set_prefixes[node_a[use_path[u]], node_a[use_alias[u]], node_b[use_alias[u]]];
            } else {
                cdecls_set_prefixes[node_a[use_path[u]], 0, 0];
            };
            mut text: i64 = cdecls_translate[buf_data[src], buf_len[src], node_src[u], node_pos[u], 0];
            expr thk      = cdecls_thunks[];
            if[thk != 0 && drv_thunk[name, zork_source_path[node_src[u]], cdecls_pre[], thk, 0] == 0] {
                // the C the header defines does not compile: import only its
                // declarations
                expr wb = buf_new[96];
                buf_cstr[wb, "C the header defines or expands could not be compiled: "];
                buf_cstr[wb, cstr_at[name]];
                sem_warn["W034", u, cstr_at[buf_cstr_copy[wb]]];
                cdecls_set_nonative[1];
                set text = cdecls_translate[buf_data[src], buf_len[src], node_src[u], node_pos[u], 0];
                cdecls_set_nonative[0];
            } else {
                cdecls_commit_thunks[];
            };
            expr sid  = zork_add_source[keyc, buf_data[text], buf_len[text]];
            expr toks = lex_source[sid, buf_data[text], buf_len[text]];
            expr prog = parse_program[toks, lex_count[], sid, 0];
            set mid   = sema_add_module[prog, cstr_at[node_a[use_path[u]]]];
            use_ensure_modcap[mid +% 1];
            set deref[bitcast[G_modpaths +% mid *% 8, rawptr], i64] = cstr_addr[keyc];
            set G_nmods                                             = mid +% 1;
            set deref[bitcast[G_modstate +% mid *% 8, rawptr], i64] = 2;
            set deref[bitcast[G_modhdr +% mid *% 8, rawptr], i64]   = 1;
            sema_set_module_ext[mid, 2];
            topo_add[mid];
        };
        use_set_module[u, mid +% 1];
        if[use_items[u] != 0 && use_alias[u] != 0] {
            // use header "m.h" as m { f }: m::f and f both (book 26.4.3)
            expr u2 = node_clone[u];
            use_set_items[u2, 0];
            use_set_alias[u, 0];
            node_set_next[u2, node_next[u]];
            node_set_next[u, u2];
        };
    };
}
