/*
 * compiler/driver/unit.sig — separate compilation (book 18.12).
 *
 * `sigc prog.sig` loads the program's modules (parsing only), then
 * compiles each one on its own, after the modules it imports, by running
 * itself with --unit: a module is compiled against the interfaces (.sigi) of the
 * modules it imports, never their source, and leaves its interface, its
 * sigIL and its object in the module cache. Each module has a key, a
 * SHA-256 over its source, the interface hashes of its direct imports,
 * the compiler's identity, the target and the options; a module whose key
 * is unchanged is not compiled again. The root module is compiled the
 * same way (with the runtime and the entry), and the objects are linked.
 * Modules whose imports are all compiled run at the same time, up to -j
 * (the host's CPU count by default); the link order does not depend on it.
 *
 * A build target with no main is a library: its modules are compiled the
 * same way, there is no root and no link, and its artifact is a manifest,
 * <output>.lib, one "canonical name <TAB> source <TAB> interface <TAB>
 * object" line per module. A target that depends on it is given --lib
 * <that manifest>: those modules come from it (its interfaces are read and
 * its objects linked), never from their source.
 *
 * Cache files, in .sigma-cache/mod/<arch>/ beside the project root
 * (SIGMA_CACHE overrides):
 *   <module>.<K0>.in     the files the last compile read (its sigc --deps)
 *   <module>.<K>.sigi / .sigil / .o (.s with SIGMA_KEEP_ASM), with K = K0 + those files' contents
 * A module map file tells a --unit compile where each module's interface
 * is: one "canonical name <TAB> source path <TAB> interface <TAB> object"
 * line per module (the object is "-" for a module compiled here).
 */

use[
    pr_draw,
    pr_live,
    pr_mod_name,
    pr_phase,
    pr_poll,
    pr_start,
    pr_step,
    pr_stop,
    pr_total,
    from sigma::compiler::driver::progress
];
use[
    DT_DIR,
    DT_REG,
    PH_CODEGEN,
    PH_DRIVER,
    SYS_ACCESS,
    SYS_CLOCK_GETTIME,
    SYS_CLOSE,
    SYS_FLOCK,
    SYS_GETPID,
    SYS_KILL,
    SYS_OPEN,
    SYS_RENAME,
    SYS_SCHED_YIELD,
    SYS_STAT,
    SYS_UTIMENSAT,
    SYS_WRITE,
    from defs
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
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
    fd_write_all,
    fe_alloc,
    fe_cstr_of,
    fe_perm_begin,
    fe_perm_end,
    fe_syscall,
    mem_eq,
    path_exists,
    read_file,
    write_file,
    from rt
];
use[node_a, node_next from node];
use[zork_expected, zork_fix, zork_reason, zork_ref, zork_what from sigma::zork::context];
use[zork_drop_warnings, zork_report from sigma::zork::zork];
use[use_is, use_is_header, use_module from sigma::compiler::features::use::ast];
use[
    scc_of,
    use_libdirs,
    use_mod_count,
    use_mod_is_header,
    use_mod_path,
    use_nlib,
    use_ntopo,
    use_topo_at,
    from sigma::compiler::core::hooks
];
use[
    types_is_aggregate,
    types_member_first,
    types_member_next,
    types_member_owner,
    from sigma::compiler::infrastructure::types::scope
];
use[
    sema_module_count,
    sema_module_ext,
    sema_module_prog,
    sema_module_sym,
    from sigma::compiler::infrastructure::sema::modules
];
use[
    fe_note_input,
    fe_note_nocache,
    module_toml,
    path_abs,
    path_dir,
    toml_entry_key,
    toml_entry_kind,
    toml_entry_next,
    toml_entry_text,
    toml_first,
    toml_get,
    toml_in_dir,
    toml_input,
    write_deps,
    from sigma::compiler::driver::toml
];
use[settings_nested from sigma::compiler::driver::settings];
use[
    drv_append,
    drv_backoff,
    drv_dynamic_mode,
    drv_filecfg,
    drv_force,
    drv_getenv,
    drv_glob_match,
    drv_jobs,
    drv_kind,
    drv_mem_admit,
    drv_opt_flag,
    drv_poll,
    drv_self,
    drv_set_link_ctx_off,
    drv_small_image,
    drv_small_opt,
    drv_spawn,
    drv_target_name,
    drv_tool,
    drv_tools_id,
    drv_unlink,
    drv_verbose,
    drv_wait,
    drv_wstatus,
    gget_G_dbg,
    gget_G_prov,
    from sigma::compiler::driver::driver
];
use[unit_assemble, unit_default_jobs, unit_link from sigma::compiler::features::build::schedule];
use[
    cat2,
    cat3,
    dir_entries,
    dirent_kind,
    dirent_name,
    ends_with,
    fhash_open,
    fhash_save,
    fhash_seed,
    fhash_seed_line,
    file_sha,
    int_text,
    line_end,
    lstat_of,
    mkdir_parents,
    sha_buf,
    smap_get,
    smap_new,
    smap_put,
    starts_with,
    stat_bytes,
    stat_id,
    stat_mtime,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    wall_clock_secs,
    from util
];
use[
    iface_ents_names,
    iface_index,
    iface_last_ents,
    iface_last_privs,
    iface_write,
    iface_write_body,
    from sigma::compiler::infrastructure::iface
];

mut G_umap: i64   = 0; // vec of [canonical name, source, interface, object]
mut G_ucanon: i64 = 0; // --unit: this module's canonical name
mut G_uroot: i64  = 0; // --unit-root: this module is the program's root
mut G_ucache: i64 = 0; // --unit-cache: the module cache directory
mut G_ukey: i64   = 0; // --unit-key: K0
mut G_ufwd: i64   = 0; // the options every --unit compile is given
mut G_ulibc: i64  = 0; // some module calls C: the root links libc

// ── units of several modules: directory packages and import cycles ──────

/*
 * A directory package (features/use try_package) compiles as one unit: its
 * aggregate module is scheduled, keyed and cached, and its members are
 * compiled inside that unit. So does an import cycle (book 18.12.7): the
 * units that import each other, directly or not, are one unit, led by the
 * one first loaded, whose compile is given the others with --unit-with.
 * Everything else refers to a module through the unit it compiles in.
 */

mut G_ucomp: i64 = 0; // module -> the leader of its import cycle + 1 (0: none)
mut G_umods: i64 = 0; // unit -> vec of every module its compile builds (0: not computed)

func ua_get[a: i64, m: i64] return[i64] {
    if[a == 0 || m < 0] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[a +% m *% 8, rawptr], i64];
    };
}

func ua_put[a: i64, m: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a +% m *% 8, rawptr], i64] = v;
    };
}

// the unit a module compiles in
export func unit_of[m: i64] return[i64] {
    mut u: i64 = m;
    expr o     = types_member_owner[m];
    if[o != 0] {
        set u = o -% 1;
    };
    expr c = ua_get[G_ucomp, u];
    if[c != 0] {
        return c -% 1;
    };
    return u;
}

// every module a unit's compile builds: the module, a package's members,
// and an import cycle's other units with theirs
export func unit_mods[mid: i64] return[i64] {
    expr v0 = ua_get[G_umods, mid];
    if[v0 != 0] {
        return v0;
    };
    expr v = vec_new[];
    vec_push[v, cstr_at[mid]];
    mut mem: i64 = types_member_first[mid];
    limit[mem != 0] {
        vec_push[v, cstr_at[mem -% 1]];
        set mem = types_member_next[mem -% 1];
    };
    return v;
}

// the programs a unit compiles
export func unit_progs[mid: i64] return[i64] {
    expr v     = vec_new[];
    expr ms    = unit_mods[mid];
    mut i: i64 = 0;
    limit[i < vec_len[ms]][i +%= 1] {
        vec_push[v, cstr_at[sema_module_prog[vec_at[ms, i]]]];
    };
    return v;
}

// does the unit compile more than its one file?
func unit_is_multi[mid: i64] return[i64] {
    return (vec_len[unit_mods[mid]] > 1 || types_is_aggregate[mid] == 1) as i64;
}

// the units a unit imports, each once, in source order (not itself)
// the units mid imports (kept: the scheduler asks again each time it looks
// for a module that can start)
mut G_udepsm: i64 = 0;

export func unit_deps[mid: i64] return[i64] {
    @unsafe {
        if[G_udepsm == 0] {
            fe_perm_begin[];
            set G_udepsm = fe_alloc[(use_mod_count[] +% 1) *% 8];
            fe_perm_end[];
        };
        if[mid < use_mod_count[]] {
            expr hit = deref[bitcast[G_udepsm +% mid *% 8, rawptr], i64];
            if[hit != 0] {
                return hit;
            };
            fe_perm_begin[];
            expr d = unit_deps_of[mid];
            fe_perm_end[];
            set deref[bitcast[G_udepsm +% mid *% 8, rawptr], i64] = d;
            return d;
        };
    };
    return unit_deps_of[mid];
}

func unit_deps_of[mid: i64] return[i64] {
    expr out    = vec_new[];
    expr progs  = unit_progs[mid];
    mut pi: i64 = 0;
    limit[pi < vec_len[progs]][pi +%= 1] {
        mut it: i64 = node_a[vec_at[progs, pi]];
        limit[it != 0] {
            if[use_is[it] == 1 && use_is_header[it] == 0 && use_module[it] != 0] {
                expr d       = unit_of[use_module[it] -% 1];
                mut dup: i64 = 0;
                if[d == mid] {
                    set dup = 1;
                };
                mut j: i64 = 0;
                limit[j < vec_len[out] && dup == 0][j +%= 1] {
                    if[vec_at[out, j] == d] {
                        set dup = 1;
                    };
                };
                if[dup == 0] {
                    vec_push[out, cstr_at[d]];
                };
            };
            set it = node_next[it];
        };
    };
    return out;
}

/*
 * the import cycles between units: every strongly connected component of
 * more than one unit becomes one unit, led by its first-loaded module; then
 * each unit's module list, its leader first
 */
func unit_components[] {
    expr n     = use_mod_count[];
    expr adj   = fe_alloc[(n +% 1) *% 8];
    mut m: i64 = 0;
    limit[m < n][m +%= 1] {
        if[unit_of[m] == m && use_mod_is_header[m] == 0 && ua_get[G_ulibobj, m] == 0] {
            ua_put[adj, m, unit_deps[m]];
        };
    };
    expr comp   = scc_of[n, adj];
    expr leader = fe_alloc[(n +% 1) *% 8]; // component -> its leader + 1
    expr csize  = fe_alloc[(n +% 1) *% 8];
    set m       = 0;
    limit[m < n][m +%= 1] {
        if[ua_get[adj, m] != 0] {
            expr c = ua_get[comp, m];
            ua_put[csize, c, ua_get[csize, c] +% 1];
            if[ua_get[leader, c] == 0] {
                ua_put[leader, c, m +% 1];
            };
        };
    };
    expr cyc = fe_alloc[(n +% 1) *% 8];
    set m    = 0;
    limit[m < n][m +%= 1] {
        if[ua_get[adj, m] != 0 && ua_get[csize, ua_get[comp, m]] > 1] {
            ua_put[cyc, m, ua_get[leader, ua_get[comp, m]]];
        };
    };
    set G_ucomp = cyc;
    expr lists  = fe_alloc[(n +% 1) *% 8];
    set m       = 0;
    limit[m < n][m +%= 1] {
        if[use_mod_is_header[m] == 0 && ua_get[G_ulibobj, m] == 0] {
            expr u = unit_of[m];
            if[ua_get[lists, u] == 0] {
                expr nv = vec_new[];
                vec_push[nv, cstr_at[u]];
                ua_put[lists, u, nv];
            };
            if[m != u] {
                vec_push[ua_get[lists, u], cstr_at[m]];
            };
        };
    };
    set G_umods = lists;
}

// does the unit import a C header (never cached)?
func unit_has_header[mid: i64] return[i64] {
    expr progs  = unit_progs[mid];
    mut pi: i64 = 0;
    limit[pi < vec_len[progs]][pi +%= 1] {
        mut it: i64 = node_a[vec_at[progs, pi]];
        limit[it != 0] {
            if[use_is[it] == 1 && use_is_header[it] == 1] {
                return 1;
            };
            set it = node_next[it];
        };
    };
    return 0;
}

// the source files a unit compiles (an aggregate has none of its own)
func unit_files[mid: i64] return[i64] {
    expr v     = vec_new[];
    expr ms    = unit_mods[mid];
    mut i: i64 = 0;
    limit[i < vec_len[ms]][i +%= 1] {
        if[types_is_aggregate[vec_at[ms, i]] == 0] {
            vec_push[v, use_mod_path[vec_at[ms, i]]];
        };
    };
    return v;
}

// a unit of several files' source hash: every file's path and SHA-256
func unit_files_sha[mid: i64] return[cstr] {
    expr b     = buf_new[256];
    expr fs    = unit_files[mid];
    mut i: i64 = 0;
    limit[i < vec_len[fs]][i +%= 1] {
        expr mp: cstr = cstr_at[vec_at[fs, i]];
        expr h: cstr  = cstr_at[unit_file_sha[cstr_addr[mp]]];
        if[h == null] {
            return cstr_at[0];
        };
        buf_cstr[b, mp];
        buf_byte[b, 32];
        buf_cstr[b, h];
        buf_byte[b, 10];
    };
    return cstr_at[sha_buf[b]];
}

/*
 * the interface of a --unit compile that built several modules: each
 * aggregate, then each member's interface under a header naming its
 * symbol prefix, source and package (features/use load_unit_iface); the
 * indexes range over every member's on-demand names
 */
export func unit_iface_write[] return[i64] {
    expr b = buf_new[4096];
    buf_cstr[b, "//@sigma-unit\n"];
    expr n     = sema_module_count[];
    mut m: i64 = 0;
    limit[m < n][m +%= 1] {
        if[sema_module_ext[m] == 0 && types_is_aggregate[m] == 1] {
            buf_cstr[b, "//@package "];
            buf_cstr[b, sema_module_sym[m]];
            buf_byte[b, 32];
            buf_cstr[b, use_mod_path[m]];
            buf_byte[b, 10];
        };
    };
    expr mods  = vec_new[];
    expr texts = vec_new[];
    expr ents  = vec_new[];
    expr privs = vec_new[];
    expr univ  = smap_new[];
    set m      = 0;
    limit[m < n][m +%= 1] {
        if[sema_module_ext[m] == 0 && types_is_aggregate[m] == 0] {
            vec_push[mods, cstr_at[m]];
            vec_push[texts, cstr_at[iface_write_body[sema_module_prog[m]]]];
            vec_push[ents, cstr_at[iface_last_ents[]]];
            vec_push[privs, cstr_at[iface_last_privs[]]];
            iface_ents_names[iface_last_ents[], univ];
        };
    };
    mut k: i64 = 0;
    limit[k < vec_len[mods]][k +%= 1] {
        expr mm = vec_at[mods, k];
        buf_cstr[b, "//@member "];
        buf_cstr[b, sema_module_sym[mm]];
        buf_byte[b, 32];
        buf_cstr[b, path_abs[use_mod_path[mm]]];
        buf_byte[b, 32];
        expr o = types_member_owner[mm];
        if[o != 0] {
            buf_cstr[b, sema_module_sym[o -% 1]];
        } else {
            buf_byte[b, 45];
        };
        buf_byte[b, 10];
        expr t = vec_at[texts, k];
        if[buf_len[t] > 0 && byte_at[buf_data[t], buf_len[t] -% 1] != 10] {
            buf_byte[t, 10];
        };
        iface_index[t, vec_at[ents, k], univ, vec_at[privs, k]];
        buf_mem[b, buf_data[t], buf_len[t]];
    };
    return b;
}

// how many modules this --unit compile builds from source
func unit_source_count[] return[i64] {
    mut c: i64 = 0;
    mut m: i64 = 0;
    limit[m < sema_module_count[]][m +%= 1] {
        if[sema_module_ext[m] == 0] {
            set c += 1;
        };
    };
    return c;
}

// ── the module map ──────────────────────────────────────────────────────

export func umap_add[canon: i64, src: i64, iface: i64, obj: i64] {
    @unsafe {
        if[G_umap == 0] {
            fe_perm_begin[];
            set G_umap = vec_new[];
            fe_perm_end[];
        };
        expr e                                   = fe_alloc[32];
        set deref[bitcast[e, rawptr], i64]       = canon;
        set deref[bitcast[e +% 8, rawptr], i64]  = src;
        set deref[bitcast[e +% 16, rawptr], i64] = iface;
        set deref[bitcast[e +% 24, rawptr], i64] = obj;
        vec_push[G_umap, cstr_at[e]];
    };
}

// the interfaces this unit loaded (umap_by_*), keyed by path
mut G_umap_used: i64 = 0;

func umap_use[e: i64] return[i64] {
    @unsafe {
        if[e != 0] {
            if[G_umap_used == 0] {
                fe_perm_begin[];
                set G_umap_used = smap_new[];
                fe_perm_end[];
            };
            smap_put[G_umap_used, deref[bitcast[e +% 16, rawptr], i64], 1];
        };
        return e;
    };
}

/* the .inl files of the modules whose interfaces this unit loaded, in map
 * order: sigil's --avail inputs (cross-module inlining) */
export func umap_avails[] return[i64] {
    @unsafe {
        expr v = vec_new[];
        if[G_umap == 0 || G_umap_used == 0 || gget_G_dbg[] == 1] {
            return v;
        };
        mut i: i64 = 0;
        limit[i < vec_len[G_umap]][i +%= 1] {
            expr e  = vec_at[G_umap, i];
            expr fp = deref[bitcast[e +% 16, rawptr], i64];
            if[smap_get[G_umap_used, fp] != 0] {
                expr inl = unit_inl_of[fp];
                if[inl != 0 && path_exists[inl] == 1] {
                    vec_push[v, cstr_at[inl]];
                };
            };
        };
        return v;
    };
}

export func umap_text[] return[i64] {
    @unsafe {
        expr b = buf_new[1024];
        if[G_umap == 0] {
            return b;
        };
        mut i: i64 = 0;
        limit[i < vec_len[G_umap]][i +%= 1] {
            expr e = vec_at[G_umap, i];
            buf_cstr[b, cstr_at[deref[bitcast[e, rawptr], i64]]];
            buf_byte[b, 9];
            buf_cstr[b, cstr_at[deref[bitcast[e +% 8, rawptr], i64]]];
            buf_byte[b, 9];
            buf_cstr[b, cstr_at[deref[bitcast[e +% 16, rawptr], i64]]];
            buf_byte[b, 9];
            if[deref[bitcast[e +% 24, rawptr], i64] != 0] {
                buf_cstr[b, cstr_at[deref[bitcast[e +% 24, rawptr], i64]]];
            } else {
                buf_byte[b, 45];
            };
            buf_byte[b, 10];
        };
        return b;
    };
}

/* the map a unit other than the root reads: the modules it can reach
 * through its imports (all it loads interfaces of), and every library
 * entry; each unit parsed the whole program's map otherwise */
export func umap_text_for[mid: i64] return[i64] {
    @unsafe {
        expr n                                      = use_mod_count[];
        expr seen                                   = fe_alloc[n +% 1];
        expr stk                                    = fe_alloc[(n +% 1) *% 8];
        expr want                                   = smap_new[];
        mut sp: i64                                 = 1;
        set deref[bitcast[stk, rawptr], i64]        = mid;
        set deref[bitcast[seen +% mid, rawptr], u8] = (1) as u8;
        limit[sp > 0] {
            set sp -= 1;
            expr m = deref[bitcast[stk +% sp *% 8, rawptr], i64];
            expr c = deref[bitcast[G_ucanons +% m *% 8, rawptr], i64];
            if[c != 0] {
                smap_put[want, c, 1];
            };
            // the other modules of its unit have map entries of their own
            expr ums    = unit_mods[m];
            mut ui: i64 = 0;
            limit[ui < vec_len[ums]][ui +%= 1] {
                expr mc = deref[bitcast[G_ucanons +% vec_at[ums, ui] *% 8, rawptr], i64];
                if[mc != 0] {
                    smap_put[want, mc, 1];
                };
            };
            expr deps   = unit_deps[m];
            mut di: i64 = 0;
            limit[di < vec_len[deps]][di +%= 1] {
                expr d = vec_at[deps, di];
                if[byte_at[seen, d] == 0] {
                    set deref[bitcast[seen +% d, rawptr], u8]       = (1) as u8;
                    set deref[bitcast[stk +% sp *% 8, rawptr], i64] = d;
                    set sp += 1;
                };
            };
        };
        expr b = buf_new[1024];
        if[G_umap == 0] {
            return b;
        };
        mut i: i64 = 0;
        limit[i < vec_len[G_umap]][i +%= 1] {
            expr e = vec_at[G_umap, i];
            if[smap_get[want, deref[bitcast[e, rawptr], i64]] != 0 || deref[bitcast[e +% 24, rawptr], i64] != 0] {
                buf_cstr[b, cstr_at[deref[bitcast[e, rawptr], i64]]];
                buf_byte[b, 9];
                buf_cstr[b, cstr_at[deref[bitcast[e +% 8, rawptr], i64]]];
                buf_byte[b, 9];
                buf_cstr[b, cstr_at[deref[bitcast[e +% 16, rawptr], i64]]];
                buf_byte[b, 9];
                if[deref[bitcast[e +% 24, rawptr], i64] != 0] {
                    buf_cstr[b, cstr_at[deref[bitcast[e +% 24, rawptr], i64]]];
                } else {
                    buf_byte[b, 45];
                };
                buf_byte[b, 10];
            };
        };
        return b;
    };
}

// read a module map file (--unit-map)
export func umap_load[path: i64] return[i64] {
    expr src = read_file[path];
    if[src == 0] {
        return 0 -% 1;
    };
    expr p     = buf_data[src];
    expr n     = buf_len[src];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        if[j -% i > 6 && mem_eq[p +% i, 6, "#seed\t", 6] == 1] {
            // a file hash the build already took (fhash_seed_line)
            mut a: i64 = i +% 6;
            limit[a < j && byte_at[p, a] != '\t' as i64][a +%= 1] {};
            mut c: i64 = a +% 1;
            limit[c < j && byte_at[p, c] != '\t' as i64][c +%= 1] {};
            if[c < j] {
                fhash_seed[
                    fe_cstr_of[
                        p +% i +% 6,
                        a -% i -% 6,
                    ],
                    fe_cstr_of[p +% a +% 1, c -% a -% 1],
                    fe_cstr_of[p +% c +% 1, j -% c -% 1],
                ];
            };
        } else {
            // up to four tab-separated fields; the last is the object, or "-"
            mut t1: i64 = i;
            limit[t1 < j && byte_at[p, t1] != '\t' as i64][t1 +%= 1] {};
            mut t2: i64 = t1 +% 1;
            limit[t2 < j && byte_at[p, t2] != '\t' as i64][t2 +%= 1] {};
            mut t3: i64 = t2 +% 1;
            limit[t3 < j && byte_at[p, t3] != '\t' as i64][t3 +%= 1] {};
            if[t2 < j] {
                mut ob: i64 = 0;
                if[t3 < j && byte_of[p +% t3 +% 1] != '-' as i64] {
                    set ob = fe_cstr_of[p +% t3 +% 1, j -% t3 -% 1];
                };
                umap_add[
                    fe_cstr_of[
                        p +% i,
                        t1 -% i,
                    ],
                    fe_cstr_of[p +% t1 +% 1, t2 -% t1 -% 1],
                    fe_cstr_of[p +% t2 +% 1, t3 -% t2 -% 1],
                    ob,
                ];
            };
        };
        set i = j +% 1;
    };
    return 0;
}

// the entry for a module's source path (absolute), or 0
export func umap_by_path[abs: i64] return[i64] {
    @unsafe {
        if[G_umap == 0] {
            return 0;
        };
        mut i: i64 = 0;
        limit[i < vec_len[G_umap]][i +%= 1] {
            expr e = vec_at[G_umap, i];
            if[cstr_eq[deref[bitcast[e +% 8, rawptr], i64], cstr_at[abs]] == 1] {
                return umap_use[e];
            };
        };
        return 0;
    };
}

// the entry for a source path that a dependency's library built (one with
// an object), or 0 (book 24.5)
export func umap_by_libpath[abs: i64] return[i64] {
    @unsafe {
        if[G_umap == 0] {
            return 0;
        };
        mut i: i64 = 0;
        limit[i < vec_len[G_umap]][i +%= 1] {
            expr e = vec_at[G_umap, i];
            if[deref[bitcast[e +% 24, rawptr], i64] != 0 && cstr_eq[deref[bitcast[e +% 8, rawptr], i64], cstr_at[abs]] == 1] {
                return umap_use[e];
            };
        };
        return 0;
    };
}

// the entry for a canonical name, or 0
export func umap_by_canon[canon: i64] return[i64] {
    @unsafe {
        if[G_umap == 0] {
            return 0;
        };
        mut i: i64 = 0;
        limit[i < vec_len[G_umap]][i +%= 1] {
            expr e = vec_at[G_umap, i];
            if[cstr_eq[deref[bitcast[e, rawptr], i64], cstr_at[canon]] == 1] {
                return umap_use[e];
            };
        };
        return 0;
    };
}

// ── options ─────────────────────────────────────────────────────────────

// whether this unit is the program's root (--unit-root)
export func unit_is_root[] return[i64] {
    return G_uroot;
}

export func unit_set[which: i64, v: i64] {
    if[which == 1] { set G_ucanon = v; };
    if[which == 2] { set G_uroot = 1; };
    if[which == 3] { set G_ucache = v; };
    if[which == 4] { set G_ukey = v; };
    if[which == 5 && umap_load[v] != 0] {
        zork_reason["cache-read"];
        zork_what[cstr_at[v]];
        zork_report[PH_DRIVER, "D041", cat2["Failed to load the module map ", cstr_at[v]], 0 -% 1, 0];
    };
}

// 0: not a --unit compile; 1 a module; 2 the root
export func unit_mode[] return[i64] {
    if[G_ucanon == 0] {
        return 0;
    };
    if[G_uroot == 1] {
        return 2;
    };
    return 1;
}

// where a --unit compile names its intermediate files (internc's C, a
// header's preprocessed text): beside its outputs in the cache
export func unit_tmp_base[] return[i64] {
    // per-process: two concurrent compiles of one module must not share it
    return cstr_addr[cat3[
        cstr_at[unit_file[G_ucache, G_ucanon, G_ukey, ".tmp"]],
        ".",
        cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]],
    ]];
}

export func unit_canon[] return[cstr] {
    return cstr_at[G_ucanon];
}

// a test build (sigc test): 1 --test, 2 --test-members; and --harness NAME
mut G_utest: i64    = 0;
mut G_uharness: i64 = 0;

export func unit_set_test[tmode: i64, harness: i64] {
    set G_utest    = tmode;
    set G_uharness = harness;
}

// the module at path b<K>.sig is batch member K (else -1)
export func unit_batch_member[path: i64] return[i64] {
    expr n     = cstr_len[cstr_at[path]];
    mut s: i64 = n;
    limit[s > 0 && byte_at[path, s -% 1] != '/' as i64][s -%= 1] {};
    if[n -% s < 6 || byte_at[path, s] != 'b' as i64 || mem_eq[path +% n -% 4, 4, ".sig", 4] == 0] {
        return 0 -% 1;
    };
    mut v: i64 = 0;
    mut i: i64 = s +% 1;
    limit[i < n -% 4][i +%= 1] {
        expr c = byte_at[path, i];
        if[c < '0' as i64 || c > '9' as i64] {
            return 0 -% 1;
        };
        set v = v *% 10 +% c -% 48;
    };
    return v;
}

// the test flags module mid's own compile is given: the root of a --test
// build gets --test (and --harness), a batch member --test-members
func unit_test_flags[path: i64, isroot: i64] return[i64] {
    expr v = vec_new[];
    if[G_utest == 1 && isroot == 1] {
        vec_push[v, "--test"];
        if[G_uharness != 0] {
            vec_push[v, "--harness"];
            vec_push[v, cstr_at[G_uharness]];
        };
    };
    if[G_utest == 2 && (isroot == 1 || unit_batch_member[path] >= 0)] {
        vec_push[v, "--test-members"];
    };
    return v;
}

// an option the --unit compiles are given too
export func unit_forward[a_text: cstr] {
    if[G_ufwd == 0] {
        fe_perm_begin[];
        set G_ufwd = vec_new[];
        fe_perm_end[];
    };
    vec_push[G_ufwd, a_text];
}

// ── canonical names (book 18.6) ─────────────────────────────────────────

// a module's canonical name: its path below its root, '/' as '.', without
// .sig; characters that are not identifier characters become '_'
export func unit_canon_of[abs: i64, rootdir: i64, libdirs: i64, nlib: i64] return[i64] {
    @unsafe {
        mut fbase: i64 = 0;
        mut li: i64    = 0;
        limit[li < nlib && fbase == 0][li +%= 1] {
            expr ld = cstr_addr[path_abs[cstr_at[deref[bitcast[libdirs +% li *% 8, rawptr], i64]]]];
            if[under_dir[abs, ld] == 1] {
                set fbase = ld;
            };
        };
        if[fbase == 0 && under_dir[abs, rootdir] == 1] {
            set fbase = rootdir;
        };
        mut rel: i64 = abs;
        if[fbase != 0] {
            mut bl: i64 = cstr_len[cstr_at[fbase]];
            if[bl > 0 && byte_at[fbase, bl -% 1] != '/' as i64] {
                set bl += 1;
            };
            set rel = abs +% bl;
        } else {
            // outside every root: the file name alone
            mut st: i64 = cstr_len[cstr_at[abs]];
            limit[st > 0 && byte_at[abs, st -% 1] != '/' as i64][st -%= 1] {};
            set rel = abs +% st;
        };
        expr b     = buf_new[64];
        mut n: i64 = cstr_len[cstr_at[rel]];
        if[n > 4 && byte_at[rel, n -% 4] == '.' as i64] {
            set n = n -% 4;
        };
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            expr c = byte_at[rel, i];
            if[c == 47] {
                buf_byte[b, 46];
            } elif[(c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95] {
                if[c >= 48 && c <= 57 && (i == 0 || byte_at[rel, i -% 1] == '/' as i64)] {
                    buf_byte[b, 95];
                };
                buf_byte[b, c];
            } else {
                buf_byte[b, 95];
            };
        };
        return buf_cstr_copy[b];
    };
}

// is path inside directory dir?
export func under_dir[path: i64, dir: i64] return[i64] {
    if[dir == 0] {
        return 0;
    };
    mut dl: i64 = cstr_len[cstr_at[dir]];
    limit[dl > 1 && byte_at[dir, dl -% 1] == '/' as i64][dl -%= 1] {};
    if[cstr_len[cstr_at[path]] <= dl || mem_eq[path, dl, cstr_at[dir], dl] == 0] {
        return 0;
    };
    if[byte_at[path, dl] != '/' as i64] {
        return 0;
    };
    return 1;
}

// ── keys ────────────────────────────────────────────────────────────────

// this build's arm64 addressing: 1 for one `adr` per address, chosen once per
// build from the previous link (drv_small_image); part of every key
mut G_usmall: i64   = 0;
mut G_uoutbase: i64 = 0; // the program's output, for module compiles

export func unit_small[] return[i64] {
    if[G_usmall == 1 || drv_small_opt[] == 1] {
        return 1;
    };
    return 0;
}

// the compiler's identity and the options, for every key
export func unit_config[shared: i64] return[cstr] {
    expr b = buf_new[256];
    buf_cstr[b, "sigma-unit-1\n"];
    buf_cstr[b, drv_tools_id[]];
    buf_byte[b, 10];
    buf_cstr[b, drv_target_name[]];
    buf_byte[b, 32];
    buf_cstr[b, drv_opt_flag[]];
    buf_byte[b, 10];
    if[G_ufwd != 0] {
        mut i: i64 = 0;
        limit[i < vec_len[G_ufwd]][i +%= 1] {
            expr a = vec_at[G_ufwd, i];
            /*
             * not part of a module's code: -t (the target, by its canonical
             * name above; "aarch64" and "arm64" are one) and --provenance
             * (only the root's object records it: unit_start keys it there)
             *
             * nor the link's and the search's options: -L/-l/--section/
             * --script/--entry and their values, --link. A module's own
             * source and each import's path and interface are in its key
             * already, so where they were found adds nothing; keyed, every
             * -L (often a /tmp/sigma-harness.PID dir) was a private std cache
             */
            if[(cstr_eq[a, "-t"] == 1 || cstr_eq[a, "--provenance"] == 1 || cstr_eq[a, "-L"] == 1 || cstr_eq[a, "-l"] == 1 || cstr_eq[a, "--section"] == 1 || cstr_eq[a, "--script"] == 1 || cstr_eq[a, "--entry"] == 1) && i +% 1 < vec_len[G_ufwd]] {
                set i +%= 1;
            } elif[cstr_eq[a, "--link"] == 1] {
            } elif[cstr_eq[a, "-Z"] == 1 && i +% 1 < vec_len[G_ufwd] && starts_with[vec_at[G_ufwd, i +% 1], "zork-max-errors="] == 1] {
                // when to give up on a module with errors, which is never cached
                set i +%= 1;
            } elif[shared == 1 && cstr_eq[a, "-C"] == 1 && i +% 1 < vec_len[G_ufwd] && cstr_eq[vec_at[G_ufwd, i +% 1], "internals"] == 1] {
                /*
                 * -C internals only lets a program see other packages'
                 * internal names; a std module compiles without it (every
                 * build without the flag uses the same group), so its code
                 * is the same: not keyed for the shared std cache
                 */
                set i +%= 1;
            } else {
                buf_cstr[b, cstr_at[a]];
                buf_byte[b, 31];
            };
        };
    };
    buf_byte[b, 10];
    // SIGMA_UNIT_KEYLOG=FILE: each config a module key starts from, appended
    // to FILE (which configs split the module cache)
    expr lg = drv_getenv["SIGMA_UNIT_KEYLOG"];
    if[lg != 0 && byte_of[lg] != 0] {
        expr fd = fe_syscall[SYS_OPEN, cstr_at[lg], 1089 | 524288, 420, 0, 0];
        if[fd >= 0] {
            fe_syscall[SYS_WRITE, cstr_at[fd], buf_data[b], buf_len[b], 0, 0];
            fe_syscall[SYS_CLOSE, cstr_at[fd], 0, 0, 0, 0];
        };
    };
    return cstr_at[buf_cstr_copy[b]];
}

/*
 * K from K0 and the inputs file of the last compile: 0 when there is none
 * yet, or when a C input makes the module uncacheable
 * the SHA-256 of a file's contents (0: unreadable): core/util's file_sha,
 * remembered by stat identity in <cache>fhash across runs (a module's source
 * counts in k0 and again in K)
 */
// (kept per path for this compile: its sources do not change while it
// schedules, and each module's key asks for several)
mut G_ushamemo: i64 = 0;

export func unit_file_sha[path: i64] return[i64] {
    fe_perm_begin[];
    if[G_ushamemo == 0] {
        set G_ushamemo = smap_new[];
    };
    mut r = smap_get[G_ushamemo, path];
    if[r == 0] {
        set r = file_sha[cstr_addr[path_abs[cstr_at[path]]]];
        if[r != 0] {
            smap_put[G_ushamemo, fe_cstr_of[path, cstr_len[cstr_at[path]]], r];
        };
    };
    fe_perm_end[];
    return r;
}

// a setting a module compile reads itself. The rest of a SIGMA.toml reaches
// it as options, which its key has already, or not at all
func toml_key_counts[key: i64] return[i64] {
    return starts_with[key, "sigma."]
        | starts_with[key, "zork."]
        | cstr_eq[key, "build.mode"]
        | cstr_eq[key, "build.target"]
        | cstr_eq[key, "build.optimize"];
}

// the hash of those settings in the SIGMA.toml at path (0: none there)
func unit_toml_sha[path: i64] return[i64] {
    expr t = toml_in_dir[cstr_addr[path_dir[path]]];
    if[t == 0] {
        return 0;
    };
    expr b     = buf_new[256];
    mut e: i64 = toml_first[t];
    limit[e != 0][e = toml_entry_next[e]] {
        if[toml_key_counts[toml_entry_key[e]] == 1] {
            buf_cstr[b, cstr_at[toml_entry_key[e]]];
            buf_byte[b, 48 +% toml_entry_kind[e]];
            buf_cstr[b, cstr_at[toml_entry_text[e]]];
            buf_byte[b, 10];
        };
    };
    return sha_buf[b];
}

mut G_ufk_in: i64  = 0; // unit_full_key's memo: .in paths ...
mut G_ufk_key: i64 = 0; // ... and the keys they gave

// K for k0 and its inputs file inf (0: uncacheable or not built yet). A
// key, once found, is kept for the rest of the process: each module's is
// asked for at its start and again when it is recorded.
export func unit_full_key[k0: i64, inf: i64] return[i64] {
    if[G_ufk_in == 0] {
        fe_perm_begin[];
        set G_ufk_in = vec_new[];
        fe_perm_end[];
        set G_ufk_key = vec_new[];
    };
    mut mi: i64 = 0;
    limit[mi < vec_len[G_ufk_in]][mi +%= 1] {
        if[cstr_eq[vec_at[G_ufk_in, mi], cstr_at[inf]] == 1] {
            return vec_at[G_ufk_key, mi];
        };
    };
    expr k = unit_full_key_of[k0, inf];
    if[k != 0] {
        vec_push[G_ufk_in, cstr_at[inf]];
        vec_push[G_ufk_key, cstr_at[k]];
    };
    return k;
}

// a compile rewrote inf: its memoized key is stale
func unit_full_key_forget[inf: i64] {
    @unsafe {
        if[G_ufk_in == 0] {
            return;
        };
        mut mi: i64 = 0;
        limit[mi < vec_len[G_ufk_in]][mi +%= 1] {
            if[cstr_eq[vec_at[G_ufk_in, mi], cstr_at[inf]] == 1] {
                set deref[bitcast[deref[bitcast[G_ufk_in, rawptr], i64] +% mi *% 8, rawptr], i64] = cstr_addr[""];
            };
        };
    };
}

func unit_full_key_of[k0: i64, inf: i64] return[i64] {
    mut t: i64 = read_file[inf];
    // a failed read is retried (a transient error must not turn K into
    // the -nc key, whose group was never written)
    mut tries: i64 = 0;
    limit[t == 0 && tries < 3 && path_exists[inf] == 1][tries +%= 1] {
        fe_syscall[SYS_SCHED_YIELD, cstr_at[0], 0, 0, 0, 0]; // sched_yield
        set t = read_file[inf];
    };
    if[t == 0] {
        return 0;
    };
    expr b = buf_new[256];
    buf_cstr[b, cstr_at[k0]];
    expr p     = buf_data[t];
    expr n     = buf_len[t];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        if[j > i] {
            expr f = fe_cstr_of[p +% i, j -% i];
            if[cstr_eq[f, "!nocache"] == 1] {
                return 0;
            };
            buf_cstr[b, cstr_at[f]];
            buf_byte[b, 10];
            expr tp      = toml_input[f];
            mut fh: cstr = null;
            if[tp != 0] {
                set fh = cstr_at[unit_toml_sha[tp]];
            } else {
                set fh = cstr_at[unit_file_sha[f]];
            };
            if[fh == null] {
                buf_cstr[b, "-missing-"];
            } else {
                buf_cstr[b, fh];
            };
            buf_byte[b, 10];
        };
        set i = j +% 1;
    };
    return sha_buf[b];
}

/*
 * ── the shared std cache ────────────────────────────────────────────────
 *
 * The std modules (canonical name std.*) are the same in every project, so
 * they are cached once per toolchain, not once per project: SIGMA_STD_CACHE,
 * else <toolchain root>/.sigma-cache/std/, then mod/<target>/. A module's key
 * already hashes its source, its imports' interfaces, the compiler, the
 * target and the options, and every cache file is written through a
 * temporary and renamed, so any number of projects (and test cases) share
 * it at once. An explicit SIGMA_CACHE keeps everything in that one place;
 * a std root that cannot be written falls back to the project's cache,
 * but is still read: an installed toolchain's (root-owned, filled by make
 * install) gives every user its std modules, and only a module it lacks
 * is compiled into the project's cache (unit_file).
 */

mut G_ustd: i64    = 0; // the std cache root (with '/'), 0 not yet, 1 none
mut G_ustd_ro: i64 = 0; // a std root only to read: <root>mod/<target>/

export func unit_std_root[] return[i64] {
    if[G_ustd == 0] {
        set G_ustd = 1;
        expr c     = drv_getenv["SIGMA_CACHE"];
        // with a prebuilt libsig there is no toolchain std cache: the few std
        // modules it leaves out (tool drivers) go in the project's cache
        if[(c == 0 || byte_of[c] == 0) && unit_prebuilt[] == 0] {
            mut r: cstr = drv_tool["SIGMA_STD_CACHE", ".sigma-cache/std/"];
            if[cstr_len[r] > 0 && byte_at[cstr_addr[r], cstr_len[r] -% 1] != '/' as i64] {
                set r = cat2[r, "/"];
            };
            // .../mod/<arch>/: scope.sig's pkg_span finds a cached
            // interface's package by that segment (internal members)
            set r = cat2[r, "mod/"];
            mkdir_parents[cstr_addr[cat2[r, "x"]]];
            if[fe_syscall[SYS_ACCESS, r, 2, 0, 0, 0] == 0] { // access(W_OK)
                set G_ustd = cstr_addr[r];
            } elif[fe_syscall[SYS_ACCESS, r, 4, 0, 0, 0] == 0] { // R_OK
                fe_perm_begin[];
                set G_ustd_ro = cstr_addr[cat3[r, drv_target_name[], "/"]];
                fe_perm_end[];
            };
        };
    };
    if[G_ustd == 1] {
        return 0;
    };
    return G_ustd;
}

// 1 for a module of the toolchain's own libraries (std, term): the same in
// every project, so cached once per toolchain
func unit_shared_canon[canon: i64] return[i64] {
    expr n = cstr_len[cstr_at[canon]];
    if[n >= 4 && mem_eq[canon, 4, "std.", 4] == 1] {
        return 1;
    };
    if[n >= 5 && mem_eq[canon, 5, "term.", 5] == 1] {
        return 1;
    };
    return 0;
}

// 1 when the read-only shared std cache has canon's group under key (its
// .ok: every file of the group is there), or for an input key's own files
// (.in, .in.key: the map to the group's key) that file
func unit_std_ro_has[canon: i64, key: i64, ext_text: cstr] return[i64] {
    expr ct = cstr_at[canon];
    if[unit_shared_canon[canon] == 0] {
        return 0;
    };
    unit_std_root[];
    if[G_ustd_ro == 0] {
        return 0;
    };
    expr b = buf_new[160];
    buf_cstr[b, cstr_at[G_ustd_ro]];
    buf_cstr[b, ct];
    buf_byte[b, 46];
    buf_cstr[b, cstr_at[key]];
    if[cstr_eq[cstr_addr[ext_text], ".in"] == 1 || cstr_eq[cstr_addr[ext_text], ".in.key"] == 1] {
        buf_cstr[b, ext_text];
    } else {
        buf_cstr[b, ".ok"];
    };
    if[fe_syscall[SYS_ACCESS, cstr_at[buf_cstr_copy[b]], 4, 0, 0, 0] == 0] {
        return 1;
    };
    return 0;
}

mut G_ustd_dir: i64 = 0; // unit_std_dir's answer, once made

// the shared cache directory a std module's files live in, or 0
func unit_std_dir[canon_text: cstr] return[i64] {
    expr canon = cstr_addr[canon_text];
    if[unit_shared_canon[canon] == 0] {
        return 0;
    };
    expr r: cstr = cstr_at[unit_std_root[]];
    if[r == null] {
        return 0;
    };
    // made once: unit_file asks for every file of every std module
    if[G_ustd_dir == 0] {
        set G_ustd_dir = cstr_addr[cat3[r, drv_target_name[], "/"]];
        mkdir_parents[cstr_addr[cat2[cstr_at[G_ustd_dir], "x"]]];
    };
    return G_ustd_dir;
}

// a cache hit marks its files used now: the GC evicts the least recently used
// (only when the group's .ok is over 10 minutes old: the GC's clock needs
// no finer grain, and each touch is eight system calls a module)
export func unit_touch[cache: i64, canon: i64, k0: i64, k: i64] {
    @unsafe {
        expr st = fe_alloc[160];
        if[fe_syscall[SYS_STAT, cstr_at[unit_file[cache, canon, k, ".ok"]], st, 0, 0, 0] == 0] {
            expr ts = fe_alloc[16];
            fe_syscall[SYS_CLOCK_GETTIME, cstr_at[0], ts, 0, 0, 0];
            if[deref[bitcast[ts, rawptr], i64] -% deref[bitcast[st +% 88, rawptr], i64] < 600] {
                return;
            };
        };
    };
    unit_touch_all[cache, canon, k0, k];
}

func unit_touch_all[cache: i64, canon: i64, k0: i64, k: i64] {
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k0, ".in"], 0, 0, 0]; // utimensat(AT_FDCWD, p, NULL)
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k, ".o"], 0, 0, 0];
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k, ".sigi"], 0, 0, 0];
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k, ".sigil"], 0, 0, 0];
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k, ".s"], 0, 0, 0];
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k, ".log"], 0, 0, 0];
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k, ".libc"], 0, 0, 0];
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], unit_file[cache, canon, k, ".ok"], 0, 0, 0];
}

/*
 * ── the commit marker ───────────────────────────────────────────────────
 *
 * A module's artifacts under K are one group: .sigil .sigi .inl .o .libc .log.
 * Its .ok is written last, through a temporary and a rename, once the child
 * succeeded: it names k0 (whose .in the group was keyed by) and each member
 * that exists. Only a group whose .ok exists and whose listed members all
 * still exist is a cache hit; the GC removes groups whole, .ok first.
 */

func unit_member_exts[] return[i64] {
    expr v = vec_new[];
    vec_push[v, ".sigil"];
    vec_push[v, ".sigi"];
    vec_push[v, ".inl"];
    vec_push[v, ".o"];
    vec_push[v, ".libc"];
    vec_push[v, ".log"];
    return v;
}

// publish K's group -> 0, or -1
export func unit_commit[cache: i64, canon: i64, k0: i64, k: i64] return[i64] {
    expr b = buf_new[128];
    buf_cstr[b, "k0 "];
    buf_cstr[b, cstr_at[k0]];
    buf_byte[b, 10];
    expr ev    = unit_member_exts[];
    mut i: i64 = 0;
    limit[i < vec_len[ev]][i +%= 1] {
        if[path_exists[unit_file[cache, canon, k, cstr_at[vec_at[ev, i]]]] == 1] {
            buf_cstr[b, cstr_at[vec_at[ev, i]]];
            buf_byte[b, 10];
        };
    };
    // the interface's hash: a hit reads it here instead of hashing the .sigi
    expr ift = read_file[unit_file[cache, canon, k, ".sigi"]];
    if[ift != 0] {
        buf_cstr[b, "isha "];
        buf_cstr[b, cstr_at[sha_buf[unit_iface_inl[ift, unit_file[cache, canon, k, ".inl"]]]]];
        buf_byte[b, 10];
    };
    return unit_write[unit_file[cache, canon, k, ".ok"], b];
}

// the interface hash K's .ok recorded, else the SHA-256 of ift
func unit_ok_isha[cache: i64, canon: i64, k: i64, ift: i64] return[cstr] {
    expr ok = read_file[unit_file[cache, canon, k, ".ok"]];
    if[ok != 0] {
        expr p     = buf_data[ok];
        expr n     = buf_len[ok];
        mut i: i64 = 0;
        limit[i < n] {
            mut j: i64 = line_end[p, n, i];
            if[j -% i == 69 && mem_eq[p +% i, 5, "isha ", 5] == 1] {
                return cstr_at[fe_cstr_of[p +% i +% 5, 64]];
            };
            set i = j +% 1;
        };
    };
    return cstr_at[sha_buf[unit_iface_inl[ift, unit_file[cache, canon, k, ".inl"]]]];
}

/*
 * the interface as its importers see it: the .sigi, then the bodies they
 * may inline (the .inl sigil wrote beside the object): an importer's
 * object holds copies of those, so it is rebuilt when one changes
 */
func unit_iface_inl[ift: i64, inl: i64] return[i64] {
    expr bt = read_file[inl];
    if[bt == 0 || buf_len[bt] == 0] {
        return ift;
    };
    expr b = buf_new[buf_len[ift] +% buf_len[bt] +% 16];
    buf_mem[b, buf_data[ift], buf_len[ift]];
    buf_cstr[b, "\n//@inl\n"];
    buf_mem[b, buf_data[bt], buf_len[bt]];
    return b;
}

// a bundle interface's inline bodies (unit_inl_of): their name, 0 for none,
// or -1 when iface is not "B#OFF:LEN:ILEN"
func unit_bundle_inl[iface: i64] return[i64] {
    mut h: i64 = 0 -% 1;
    mut i: i64 = 0;
    limit[byte_at[iface, i] != 0][i +%= 1] {
        if[byte_at[iface, i] == '#' as i64] {
            set h = i;
        };
    };
    if[h < 0] {
        return h;
    };
    mut nums: array[i64, 3] = [0, 0, 0];
    mut f: i64              = 0;
    set i                   = h +% 1;
    limit[byte_at[iface, i] != 0][i +%= 1] {
        expr c = byte_at[iface, i];
        if[c == ':' as i64 && f < 2] {
            set f += 1;
        } elif[c >= '0' as i64 && c <= '9' as i64] {
            set nums[f] = nums[f] *% 10 +% (c -% '0' as i64);
        } else {
            return 0 -% 1;
        };
    };
    if[f != 2] {
        return 0 -% 1;
    };
    if[nums[2] == 0] {
        return 0;
    };
    expr b = buf_new[64];
    buf_mem[b, iface, h +% 1];
    buf_int[b, nums[0] +% nums[1]];
    buf_byte[b, ':' as i64];
    buf_int[b, nums[2]];
    return buf_cstr_copy[b];
}

// a module's .inl beside its interface (x.sigi -> x.inl), as a cstr
export func unit_inl_of[iface: i64] return[i64] {
    // in a package's bundle (core/rt's rt_member): "B#OFF:LEN:ILEN" ->
    // "B#OFF+LEN:ILEN", the bytes after the interface; 0 for ILEN 0
    expr bi = unit_bundle_inl[iface];
    if[bi >= 0] {
        return bi;
    };
    expr n = cstr_len[cstr_at[iface]];
    if[n < 5 || mem_eq[iface +% n -% 5, 5, ".sigi", 5] == 0] {
        return 0;
    };
    return cstr_addr[cat2[cstr_at[fe_cstr_of[iface, n -% 5]], ".inl"]];
}

// 1 when K's group is committed and whole
export func unit_group_ok[cache: i64, canon: i64, k: i64] return[i64] {
    expr ok = read_file[unit_file[cache, canon, k, ".ok"]];
    if[ok == 0] {
        return 0;
    };
    expr p     = buf_data[ok];
    expr n     = buf_len[ok];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        if[j > i && byte_at[p, i] == '.' as i64 && path_exists[unit_file[cache, canon, k, cstr_at[fe_cstr_of[p +% i, j -% i]]]] == 0] {
            return 0;
        };
        set i = j +% 1;
    };
    return 1;
}

/*
 * ── the build transaction: leases and generations ───────────────────────
 *
 * While a build runs, lease.<pid> in each cache directory it uses (the
 * project's, the shared std one) names every group it hits or makes, one
 * "<canon>.<key>" a line, written before the hit test. The GC keeps every
 * group a live lease names; the lease goes when the build ends, however
 * it ends. A build that linked (or wrote its library manifest) commits a
 * generation: gen/<name>.<seq> lists "<canon> <key>" for every module, then
 * gen/<name>.head names <seq>; both through unit_write. Two are kept.
 */

mut G_uleases: i64  = 0; // the lease files this build has written
mut G_ulockfds: i64 = 0; // the cache locks it holds shared

func unit_lease_of[dir: i64] return[i64] {
    expr lp = cat3[cstr_at[dir], "lease.", cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]]];
    if[G_uleases == 0] {
        fe_perm_begin[];
        set G_uleases = vec_new[];
        fe_perm_end[];
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_uleases]][i +%= 1] {
        if[cstr_eq[vec_at[G_uleases, i], lp] == 1] {
            set G_ulease_fd = vec_at[G_uleasefds, i];
            return cstr_addr[lp];
        };
    };
    fe_perm_begin[];
    if[G_uleasefds == 0] {
        set G_uleasefds = vec_new[];
    };
    vec_push[G_uleases, cstr_at[fe_cstr_of[cstr_addr[lp], cstr_len[lp]]]];
    // kept open: a lease line is one write (O_WRONLY|O_APPEND|O_CREAT|O_CLOEXEC)
    set G_ulease_fd = fe_syscall[SYS_OPEN, lp, 1089 | 524288, 420, 0, 0];
    vec_push[G_uleasefds, cstr_at[G_ulease_fd]];
    fe_perm_end[];
    // the GC's lock, shared while this build runs (closed at its end)
    expr lfd: cstr = cstr_at[fe_syscall[SYS_OPEN, cat2[cstr_at[dir], "../lock"], 66, 420, 0, 0]];
    if[cstr_addr[lfd] >= 0] {
        fe_syscall[SYS_FLOCK, lfd, 1, 0, 0, 0]; // flock(LOCK_SH)
        if[G_ulockfds == 0] {
            fe_perm_begin[];
            set G_ulockfds = vec_new[];
            fe_perm_end[];
        };
        vec_push[G_ulockfds, lfd];
    };
    return cstr_addr[lp];
}

// the build uses canon's group under key: lease it
export func unit_lease_add[cache: i64, canon: i64, key: i64] {
    if[key == 0] {
        return;
    };
    mut dir: i64 = unit_std_dir[cstr_at[canon]];
    if[dir == 0] {
        set dir = cache;
    };
    expr b = buf_new[128];
    buf_cstr[b, cstr_at[canon]];
    buf_byte[b, 46];
    buf_cstr[b, cstr_at[key]];
    buf_byte[b, 10];
    expr lp = unit_lease_of[dir];
    if[G_ulease_fd >= 0] {
        fd_write_all[G_ulease_fd, buf_data[b], buf_len[b]];
    } else {
        drv_append[lp, b];
    };
}

mut G_uleasefds: i64 = 0;      // the open lease files, as G_uleases
mut G_ulease_fd: i64 = 0 -% 1; // unit_lease_of's, for unit_lease_add

// the build is over: its leases go
export func unit_lease_end[] {
    if[G_uleases == 0] {
        return;
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_uleases]][i +%= 1] {
        drv_unlink[vec_at[G_uleases, i]];
        if[G_uleasefds != 0 && vec_at[G_uleasefds, i] >= 0] {
            fe_syscall[SYS_CLOSE, cstr_at[vec_at[G_uleasefds, i]], 0, 0, 0, 0];
        };
    };
    set G_uleases   = 0;
    set G_uleasefds = 0;
    if[G_ulockfds != 0] {
        set i = 0;
        limit[i < vec_len[G_ulockfds]][i +%= 1] {
            fe_syscall[SYS_CLOSE, cstr_at[vec_at[G_ulockfds, i]], 0, 0, 0, 0];
        };
        set G_ulockfds = 0;
    };
}

func ugen_int[b: i64] return[i64] {
    if[b == 0] {
        return 0;
    };
    expr p     = buf_data[b];
    mut n: i64 = 0;
    mut i: i64 = 0;
    limit[i < buf_len[b] && byte_at[p, i] >= '0' as i64 && byte_at[p, i] <= '9' as i64][i +%= 1] {
        set n = n *% 10 +% (byte_at[p, i] -% 48);
    };
    return n;
}

// commit the build's generation for output outbase -> 0, or -1
export func unit_gen_commit[cache: i64, outbase: i64] return[i64] {
    @unsafe {
        // the name: outbase's base name
        mut bn: cstr = cstr_at[outbase];
        mut j: i64   = 0;
        limit[byte_at[outbase, j] != 0][j +%= 1] {
            if[byte_at[outbase, j] == '/' as i64] {
                set bn = cstr_at[outbase +% j +% 1];
            };
        };
        expr gd = cat2[cstr_at[cache], "gen/"];
        mkdir_parents[cstr_addr[cat2[gd, "x"]]];
        expr hp  = cstr_addr[cat3[gd, bn, ".head"]];
        expr seq = ugen_int[read_file[hp]] +% 1;
        expr b   = buf_new[4096];
        buf_cstr[b, "# sigma-gen 1\nout "];
        buf_cstr[b, path_abs[cstr_at[outbase]]];
        buf_cstr[b, "\ntarget "];
        buf_cstr[b, drv_target_name[]];
        buf_byte[b, 10];
        mut m: i64 = 0;
        limit[m < use_mod_count[]][m +%= 1] {
            expr k: cstr = cstr_at[deref[bitcast[G_ukeyv +% m *% 8, rawptr], i64]];
            if[use_mod_is_header[m] == 0 && k != null] {
                buf_cstr[b, cstr_at[deref[bitcast[G_ucanons +% m *% 8, rawptr], i64]]];
                buf_byte[b, 32];
                buf_cstr[b, k];
                buf_byte[b, 10];
            };
        };
        expr gbase = cat3[gd, bn, "."];
        if[unit_write[cstr_addr[cat2[gbase, cstr_at[int_text[seq]]]], b] != 0] {
            return 0 -% 1;
        };
        expr hb = buf_new[16];
        buf_cstr[hb, cstr_at[int_text[seq]]];
        buf_byte[hb, 10];
        if[unit_write[hp, hb] != 0] {
            return 0 -% 1;
        };
        if[seq > 2] {
            drv_unlink[cstr_addr[cat2[gbase, cstr_at[int_text[seq -% 2]]]]];
        };
        return 0;
    };
}

/*
 * ── the cache GC ────────────────────────────────────────────────────────
 *
 * sigc test runs it on exit over the std cache and the working directory's
 * .sigma-cache/mod: a file unused for SIGMA_CACHE_DAYS days (default 7, 0
 * never) goes, a stray map./log. file or temporary older than an hour goes,
 * and while a cache directory tree is over SIGMA_CACHE_MAX MiB (default
 * 2048) its least recently used files go until it is at 3/4 of that.
 * SIGMA_CACHE_GC=0 turns it off.
 */

func ugc_env_int[name: i64, dflt: i64] return[i64] {
    expr v = drv_getenv[cstr_at[name]];
    if[v == 0 || byte_of[v] == 0] {
        return dflt;
    };
    mut n: i64 = 0;
    mut i: i64 = 0;
    limit[byte_at[v, i] >= '0' as i64 && byte_at[v, i] <= '9' as i64][i +%= 1] {
        set n = n *% 10 +% (byte_at[v, i] -% 48);
    };
    return n;
}

mut G_ugc_toml: i64 = 0; // the SIGMA.toml whose [build.cache] applies, or 0
mut G_ugc_std: i64  = 0; // 1 while the shared std cache is collected
mut G_ugc_dry: i64  = 0; // 1: count what would go, remove nothing

// the [build.cache] key's raw text in the governing SIGMA.toml, or 0
func ugc_toml_text[key: i64] return[i64] {
    @unsafe {
        if[G_ugc_toml == 0 || G_ugc_std == 1] {
            return 0;
        };
        expr e = toml_get[G_ugc_toml, cat2["build.cache.", cstr_at[key]]];
        if[e == 0] {
            return 0;
        };
        return deref[bitcast[e +% 16, rawptr], i64];
    };
}

// "512MB", "2G", "300 KiB", "64" (MiB) -> MiB (at least 1 when nonzero)
export func unit_size_mib[v: i64] return[i64] {
    mut n: i64 = 0;
    mut i: i64 = 0;
    limit[byte_at[v, i] >= '0' as i64 && byte_at[v, i] <= '9' as i64][i +%= 1] {
        set n = n *% 10 +% (byte_at[v, i] -% 48);
    };
    limit[byte_at[v, i] == ' ' as i64][i +%= 1] {};
    expr u = byte_at[v, i] | 32;
    if[u == 107] { // k
        if[n > 0 && n < 1024] {
            return 1;
        };
        return n / 1024;
    };
    if[u == 103] { // g
        return n *% 1024;
    };
    if[u == 116] { // t
        return n *% 1048576;
    };
    return n;
}

// a GC setting: the environment, else [build.cache] key, else dflt;
// size settings are in MiB
func ugc_setting[env_text: cstr, key_text: cstr, dflt: i64, issize: i64] return[i64] {
    expr env = cstr_addr[env_text];
    expr key = cstr_addr[key_text];
    expr v   = drv_getenv[env_text];
    if[v != 0 && byte_of[v] != 0] {
        if[issize == 1] {
            return unit_size_mib[v];
        };
        return ugc_env_int[env, dflt];
    };
    if[key != 0] {
        expr t = ugc_toml_text[key];
        if[t != 0] {
            if[issize == 1] {
                return unit_size_mib[t];
            };
            if[cstr_eq[t, "true"] == 1] {
                return 1;
            };
            if[cstr_eq[t, "false"] == 1] {
                return 0;
            };
            return unit_size_mib[t];
        };
    };
    return dflt;
}

// unlink a file the GC drops (only counted under --dry-run)
func ugc_rm[p: i64] {
    if[G_ugc_dry == 0] {
        drv_unlink[p];
    };
}

// a name that is a build's leftover, never a cache entry: map.<pid>.*,
// log.<pid>.*, or a *.tmp<pid> temporary
func ugc_is_scratch[nm: i64] return[i64] {
    expr n = cstr_len[cstr_at[nm]];
    if[n > 4 && (mem_eq[nm, 4, "map.", 4] == 1 || mem_eq[nm, 4, "log.", 4] == 1)] {
        return 1;
    };
    mut i: i64 = 0;
    limit[i +% 4 <= n][i +%= 1] {
        if[mem_eq[nm +% i, 4, ".tmp", 4] == 1] {
            return 1;
        };
    };
    return 0;
}

// every regular file below dir -> paths, sizes, mtimes (parallel vecs)
func ugc_scan[dir: i64, ps: i64, ss: i64, ts: i64] {
    expr entries = dir_entries[dir];
    if[entries == 0] {
        return;
    };
    mut i: i64 = 0;
    limit[i < vec_len[entries]][i +%= 1] {
        expr e    = vec_at[entries, i];
        expr path = cstr_addr[cat3[cstr_at[dir], "/", dirent_name[e]]];
        if[dirent_kind[e] == DT_DIR] {
            ugc_scan[path, ps, ss, ts];
            continue;
        };
        if[dirent_kind[e] != DT_REG] {
            continue;
        };
        expr st = lstat_of[path];
        if[st != 0] {
            vec_push[ps, cstr_at[path]];
            vec_push[ss, stat_bytes[st]];
            vec_push[ts, stat_mtime[st]];
        };
    };
}

// sort idx[lo..hi) by ts, oldest first (merge sort through tmp)
func ugc_sort[idx: i64, tmp: i64, ts: i64, lo: i64, hi: i64] {
    @unsafe {
        if[hi -% lo < 2] {
            return;
        };
        expr mid = lo +% (hi -% lo) / 2;
        ugc_sort[idx, tmp, ts, lo, mid];
        ugc_sort[idx, tmp, ts, mid, hi];
        mut i: i64 = lo;
        mut j: i64 = mid;
        mut o: i64 = lo;
        limit[o < hi][o +%= 1] {
            mut takei: i64 = 0;
            if[j >= hi] {
                set takei = 1;
            } elif[i < mid] {
                expr a = deref[bitcast[idx +% i *% 8, rawptr], i64];
                expr c = deref[bitcast[idx +% j *% 8, rawptr], i64];
                if[vec_at[ts, a] <= vec_at[ts, c]] {
                    set takei = 1;
                };
            };
            if[takei == 1] {
                set deref[bitcast[tmp +% o *% 8, rawptr], i64] = deref[bitcast[idx +% i *% 8, rawptr], i64];
                set i += 1;
            } else {
                set deref[bitcast[tmp +% o *% 8, rawptr], i64] = deref[bitcast[idx +% j *% 8, rawptr], i64];
                set j += 1;
            };
        };
        mut q: i64 = lo;
        limit[q < hi][q +%= 1] {
            set deref[bitcast[idx +% q *% 8, rawptr], i64] = deref[bitcast[tmp +% q *% 8, rawptr], i64];
        };
    };
}

// a < b as C strings -> 1
func ugc_lt[a: i64, b: i64] return[i64] {
    mut i: i64 = 0;
    limit {
        expr ca = byte_at[a, i];
        expr cb = byte_at[b, i];
        if[ca != cb] {
            return (ca < cb) as i64;
        };
        if[ca == 0] {
            return 0;
        };
        set i +%= 1;
    };
    return 0;
}

// sort idx[lo..hi) by the strings in ss (merge sort through tmp)
func ugc_sort_s[idx: i64, tmp: i64, ss: i64, lo: i64, hi: i64] {
    @unsafe {
        if[hi -% lo < 2] {
            return;
        };
        expr mid = lo +% (hi -% lo) / 2;
        ugc_sort_s[idx, tmp, ss, lo, mid];
        ugc_sort_s[idx, tmp, ss, mid, hi];
        mut i: i64 = lo;
        mut j: i64 = mid;
        mut o: i64 = lo;
        limit[o < hi][o +%= 1] {
            mut takei: i64 = 0;
            if[j >= hi] {
                set takei = 1;
            } elif[i < mid] {
                expr a = deref[bitcast[idx +% i *% 8, rawptr], i64];
                expr c = deref[bitcast[idx +% j *% 8, rawptr], i64];
                if[ugc_lt[vec_at[ss, c], vec_at[ss, a]] == 0] {
                    set takei = 1;
                };
            };
            if[takei == 1] {
                set deref[bitcast[tmp +% o *% 8, rawptr], i64] = deref[bitcast[idx +% i *% 8, rawptr], i64];
                set i += 1;
            } else {
                set deref[bitcast[tmp +% o *% 8, rawptr], i64] = deref[bitcast[idx +% j *% 8, rawptr], i64];
                set j += 1;
            };
        };
        mut q: i64 = lo;
        limit[q < hi][q +%= 1] {
            set deref[bitcast[idx +% q *% 8, rawptr], i64] = deref[bitcast[tmp +% q *% 8, rawptr], i64];
        };
    };
}

// the offset of a path's base name (after its last '/')
func ugc_base[nm: i64] return[i64] {
    mut bn: i64 = 0;
    mut j: i64  = 0;
    limit[byte_at[nm, j] != 0][j +%= 1] {
        if[byte_at[nm, j] == '/' as i64] {
            set bn = j +% 1;
        };
    };
    return bn;
}

// a path without its last extension: the group it belongs to
func ugc_group_of[nm: i64] return[i64] {
    expr bn    = ugc_base[nm];
    mut d: i64 = 0 -% 1;
    mut j: i64 = bn;
    limit[byte_at[nm, j] != 0][j +%= 1] {
        if[byte_at[nm, j] == '.' as i64] {
            set d = j;
        };
    };
    if[d < 0] {
        return nm;
    };
    return fe_cstr_of[nm, d];
}

// 1 when path ends in ext
func ugc_ends[nm: i64, ext_text: cstr] return[i64] {
    expr n = cstr_len[cstr_at[nm]];
    expr e = cstr_len[ext_text];
    return (n >= e && mem_eq[nm +% n -% e, e, ext_text, e] == 1) as i64;
}

// 1 when the sorted live vec holds s
func ugc_live[live: i64, lv: i64, s: i64] return[i64] {
    @unsafe {
        mut lo: i64 = 0;
        mut hi: i64 = vec_len[lv];
        limit[lo < hi] {
            expr mid = lo +% (hi -% lo) / 2;
            expr x   = vec_at[lv, deref[bitcast[live +% mid *% 8, rawptr], i64]];
            if[cstr_eq[x, cstr_at[s]] == 1] {
                return 1;
            };
            if[ugc_lt[x, s] == 1] {
                set lo = mid +% 1;
            } else {
                set hi = mid;
            };
        };
        return 0;
    };
}

// a lease file: its pid's, if the process lives and the lease is under a
// day old (a reused pid) -> its lines pushed onto lv and 1; else 0
func ugc_lease[nm: i64, bn: i64, age: i64, lv: i64] return[i64] {
    mut pid: i64 = 0;
    mut j: i64   = bn +% 6;
    limit[byte_at[nm, j] >= '0' as i64 && byte_at[nm, j] <= '9' as i64][j +%= 1] {
        set pid = pid *% 10 +% (byte_at[nm, j] -% 48);
    };
    if[pid <= 0 || age > 86400] {
        return 0;
    };
    // kill(pid, 0): 0 or -EPERM alive, -ESRCH gone
    expr kr = fe_syscall[SYS_KILL, cstr_at[pid], 0, 0, 0, 0];
    if[kr != 0 && kr != 0 -% 1] {
        return 0;
    };
    expr b = read_file[nm];
    if[b == 0] {
        return 1;
    };
    expr p     = buf_data[b];
    expr n     = buf_len[b];
    mut i: i64 = 0;
    limit[i < n] {
        mut e: i64 = line_end[p, n, i];
        if[e > i] {
            vec_push[lv, cstr_at[fe_cstr_of[p +% i, e -% i]]];
        };
        set i = e +% 1;
    };
    return 1;
}

// the members the generation manifests among ps list, as "<key>.<value>" in lv
func ugc_gen_lines[ps: i64, lv: i64] {
    mut i: i64 = 0;
    limit[i < vec_len[ps]][i +%= 1] {
        expr path = vec_at[ps, i];
        if[ugc_is_gen_manifest[path]] {
            ugc_manifest_members[read_file[path], lv];
        };
    };
}

func ugc_is_member_line[line: i64] return[bool] {
    return byte_of[line] != '#' as i64 && mem_eq[
        line,
        4,
        "out ",
        4,
    ] == 0 && mem_eq[line, 7, "target ", 7] == 0;
}

// the first ' ' in p[lo..hi), or -1
func ugc_first_space[p: i64, lo: i64, hi: i64] return[i64] {
    mut i: i64 = lo;
    limit[i < hi][i +%= 1] {
        if[byte_at[p, i] == ' ' as i64] {
            return i;
        };
    };
    return 0 -% 1;
}

// each "<key> <value>" line of manifest b (0: none) but comments and the
// out / target lines, as "<key>.<value>" in lv
func ugc_manifest_members[b: i64, lv: i64] {
    if[b == 0] {
        return;
    };
    expr p      = buf_data[b];
    expr n      = buf_len[b];
    mut at: i64 = 0;
    limit[at < n] {
        expr eol   = line_end[p, n, at];
        expr space = ugc_first_space[p, at, eol];
        if[space > at && ugc_is_member_line[p +% at]] {
            expr lb = buf_new[128];
            buf_mem[lb, p +% at, space -% at];
            buf_byte[lb, '.' as i64];
            buf_mem[lb, p +% space +% 1, eol -% space -% 1];
            vec_push[lv, cstr_at[buf_cstr_copy[lb]]];
        };
        set at = eol +% 1;
    };
}

// a generation manifest: .../gen/<name>, not its .head
func ugc_is_gen_manifest[path: i64] return[bool] {
    expr name_at = ugc_base[path];
    return name_at >= 5 && mem_eq[path +% name_at -% 5, 5, "/gen/", 5] == 1 && ugc_ends[path, ".head"] == 0;
}

// remove group g whole: its .ok first, so that no reader sees a commit
// marker whose members are going -> the bytes freed
func ugc_drop_group[g: i64, gm: i64, ps: i64, ss: i64, gone: i64] return[i64] {
    @unsafe {
        expr m         = vec_at[gm, g];
        mut freed: i64 = 0;
        mut pass: i64  = 0;
        limit[pass < 2][pass +%= 1] {
            mut i: i64 = 0;
            limit[i < vec_len[m]][i +%= 1] {
                expr f   = vec_at[m, i];
                expr isk = ugc_ends[vec_at[ps, f], ".ok"];
                if[byte_at[gone, f] == 0 && ((pass == 0 && isk == 1) || (pass == 1 && isk == 0))] {
                    ugc_rm[vec_at[ps, f]];
                    set deref[bitcast[gone +% f, rawptr], u8] = 1;
                    set freed += vec_at[ss, f];
                };
            };
        };
        return freed;
    };
}

/*
 * one cache tree -> the bytes it freed. Scratch files go singly; every
 * other file belongs to the group named by its path minus its extension
 * (<canon>.<K>), and groups go whole: one unused for SIGMA_CACHE_DAYS, one
 * with artifacts but no .ok older than an hour (a build that died, or a
 * cache from before commit markers), then the least recently used while
 * the tree is over SIGMA_CACHE_MAX.
 */
export func unit_cache_gc_dir[dir: i64, seed: i64] return[i64] {
    // builds hold <dir>/lock shared while they run: a GC that cannot have
    // it alone right now skips this time instead of waiting
    expr lfd: cstr = cstr_at[fe_syscall[SYS_OPEN, cat2[cstr_at[dir], "/lock"], 66, 420, 0, 0]]; // O_RDWR|O_CREAT
    if[cstr_addr[lfd] < 0] {
        return 0;
    };
    if[fe_syscall[SYS_FLOCK, lfd, 6, 0, 0, 0] != 0] { // flock(LOCK_EX|LOCK_NB)
        fe_syscall[SYS_CLOSE, lfd, 0, 0, 0, 0];
        return 0;
    };
    expr fr = ugc_run[dir, seed];
    fe_syscall[SYS_CLOSE, lfd, 0, 0, 0, 0];
    return fr;
}

/*
 * one GC pass over a cache tree. Files are indexed as ugc_scan lists them
 * (paths, sizes, mtimes); a file in a module group has that group's path
 * in group_of, and the groups (runs of equal group paths) are indexed in
 * the group_* vecs
 */
store gc_pass {
    mut paths:      i64; // vec: every regular file
    mut sizes:      i64; // vec: its bytes
    mut mtimes:     i64; // vec: its mtime
    mut gone:       i64; // flags: the file was removed
    mut group_of:   i64; // vec: the file's group path (0: none)
    mut live:       i64; // vec: live "<canon>.<key>"s (leases, generations)
    mut live_order: i64; // index array: live sorted
    mut members:    i64; // vec: group -> vec of its files
    mut newest:     i64; // vec: group -> its newest mtime
    mut bytes:      i64; // vec: group -> its bytes
    mut committed:  i64; // vec: group -> 1 committed (or no artifacts)
    mut artifacts:  i64; // vec: group -> 1 has a .o, .sigi or .sigil
    mut dropped:    i64; // flags: group -> 1 removed, 2 leased (kept)
    mut total:      i64; // bytes the groups hold
    mut freed:      i64; // bytes removed
    mut now:        i64;
}

const UGC_SCRATCH_AGE: i64 = 3600; // seconds: older scratch and uncommitted groups are garbage
const SECS_PER_DAY: i64    = 86400;
const MIB: i64             = 1048576;
const GROUP_LEASED: i64    = 2; // a gc_pass.dropped value: kept for a running build

func as_gc_pass[h: i64] return[ptr[gc_pass]] {
    @unsafe {
        return bitcast[h, ptr[gc_pass]];
    };
}

// an array of n i64s; index arrays hold 0..n-1 (ugc_iota)
func ia_get[a: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[a +% i *% 8, ptr[i64]]];
    };
}

func ia_set[a: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a +% i *% 8, ptr[i64]]] = v;
    };
}

func ugc_iota[n: i64] return[i64] {
    expr a     = fe_alloc[n *% 8 +% 8];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        ia_set[a, i, i];
    };
    return a;
}

// a byte per index, zeroed
func flag_set[a: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a +% i, ptr[u8]]] = v as u8;
    };
}

/*
 * the GC proper over dir's files: dead leases and old scratch go, then whole module groups: expired ones,
 * those beyond SIGMA_CACHE_GENERATIONS per module, and the oldest while the
 * tree is over its size cap. seed: live names the caller knows of. ->
 * the bytes freed
 */
func ugc_run[dir: i64, seed: i64] return[i64] {
    expr h       = fe_alloc[sizeof[gc_pass] as i64];
    expr g       = as_gc_pass[h];
    set g.paths  = vec_new[];
    set g.sizes  = vec_new[];
    set g.mtimes = vec_new[];
    ugc_scan[dir, g.paths, g.sizes, g.mtimes];
    if[vec_len[g.paths] == 0] {
        return 0;
    };
    set g.now  = wall_clock_secs[];
    set g.live = vec_new[];
    if[seed != 0] {
        mut i: i64 = 0;
        limit[i < vec_len[seed]][i +%= 1] {
            vec_push[g.live, cstr_at[vec_at[seed, i]]];
        };
    };
    ugc_gen_lines[g.paths, g.live];
    expr nl          = vec_len[g.live];
    set g.live_order = ugc_iota[nl];
    ugc_sort_s[g.live_order, fe_alloc[nl *% 8 +% 8], g.live, 0, nl];

    ugc_sweep_files[h];
    ugc_collect_groups[h];
    ugc_drop_expired[h, ugc_setting["SIGMA_CACHE_DAYS", "max_age_days", 7, 0]];
    ugc_keep_generations[h, ugc_setting["SIGMA_CACHE_GENERATIONS", "max_generations", 3, 0]];
    ugc_shrink_to[h, ugc_cap_bytes[]];
    return g.freed;
}

// the size cap of this tree in bytes (0: none)
func ugc_cap_bytes[] return[i64] {
    mut mib: i64 = ugc_setting["SIGMA_CACHE_MAX", "max_size", 2048, 1];
    if[G_ugc_std == 1] {
        set mib = ugc_setting["SIGMA_STD_CACHE_MAX", cstr_at[0], mib, 1];
    };
    return mib *% MIB;
}

// file i is removed now
func ugc_remove_file[h: i64, i: i64] {
    expr g = as_gc_pass[h];
    ugc_rm[vec_at[g.paths, i]];
    flag_set[g.gone, i, 1];
    set g.freed += vec_at[g.sizes, i];
}

/*
 * the files that are not module groups: dead leases and old scratch are
 * removed; generation manifests, the lock and the GC stamp are kept. Every
 * other file gets its group path
 */
func ugc_sweep_files[h: i64] {
    expr g         = as_gc_pass[h];
    expr n         = vec_len[g.paths];
    set g.gone     = fe_alloc[n];
    set g.group_of = vec_new[];
    mut i: i64     = 0;
    limit[i < n][i +%= 1] {
        expr path = vec_at[g.paths, i];
        expr name = path +% ugc_base[path];
        expr age  = g.now -% vec_at[g.mtimes, i];
        if[cstr_len[cstr_at[path]] -% ugc_base[path] > 6 && mem_eq[name, 6, "lease.", 6] == 1] {
            vec_push[g.group_of, cstr_at[0]];
            if[ugc_lease[path, ugc_base[path], age, g.live] == 0] {
                ugc_remove_file[h, i];
            };
        } elif[ugc_is_kept_file[path]] {
            vec_push[g.group_of, cstr_at[0]];
        } elif[ugc_is_scratch[name] == 1] {
            vec_push[g.group_of, cstr_at[0]];
            if[age > UGC_SCRATCH_AGE] {
                ugc_remove_file[h, i];
            };
        } else {
            vec_push[g.group_of, cstr_at[ugc_group_of[path]]];
        };
    };
}

// generation manifests, the lock, the stamp
func ugc_is_kept_file[path: i64] return[bool] {
    expr at   = ugc_base[path];
    expr name = path +% at;
    return (at >= 5 && mem_eq[
        name -% 5,
        5,
        "/gen/",
        5,
    ] == 1) || cstr_eq[name, "lock"] == 1 || cstr_eq[name, "gc.stamp"] == 1;
}

// the groups: the grouped files sorted by group path, then runs of equal paths
func ugc_collect_groups[h: i64] {
    expr g     = as_gc_pass[h];
    expr n     = vec_len[g.paths];
    expr order = fe_alloc[n *% 8 +% 8];
    mut m: i64 = 0;
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[vec_at[g.group_of, i] != 0] {
            ia_set[order, m, i];
            set m += 1;
        };
    };
    ugc_sort_s[order, fe_alloc[n *% 8 +% 8], g.group_of, 0, m];
    set g.members   = vec_new[];
    set g.newest    = vec_new[];
    set g.bytes     = vec_new[];
    set g.committed = vec_new[];
    set g.artifacts = vec_new[];
    mut r: i64      = 0;
    limit[r < m] {
        expr first: cstr = cstr_at[vec_at[g.group_of, ia_get[order, r]]];
        expr files: cstr = cstr_at[vec_new[]];
        mut newest: i64  = 0;
        mut bytes: i64   = 0;
        mut has_ok: i64  = 0;
        mut arts: i64    = 0;
        mut e: i64       = r;
        limit[e < m && cstr_eq[vec_at[g.group_of, ia_get[order, e]], first] == 1][e +%= 1] {
            expr f    = ia_get[order, e];
            expr path = vec_at[g.paths, f];
            vec_push[cstr_addr[files], cstr_at[f]];
            if[vec_at[g.mtimes, f] > newest] {
                set newest = vec_at[g.mtimes, f];
            };
            set bytes += vec_at[g.sizes, f];
            if[ugc_ends[path, ".ok"] == 1] {
                set has_ok = 1;
            } elif[ugc_is_artifact[path]] {
                set arts = 1;
            };
        };
        vec_push[g.members, files];
        vec_push[g.newest, cstr_at[newest]];
        vec_push[g.bytes, cstr_at[bytes]];
        vec_push[g.committed, cstr_at[(has_ok == 1 || arts == 0) as i64]];
        vec_push[g.artifacts, cstr_at[arts]];
        set g.total += bytes;
        set r = e;
    };
    set g.dropped = fe_alloc[vec_len[g.members] +% 1];
}

func ugc_is_artifact[path: i64] return[bool] {
    return ugc_ends[
        path,
        ".o",
    ] == 1 || ugc_ends[path, ".sigi"] == 1 || ugc_ends[path, ".sigil"] == 1 || ugc_ends[path, ".inl"] == 1;
}

// group k's first file
func ugc_group_head[h: i64, k: i64] return[i64] {
    expr g = as_gc_pass[h];
    return vec_at[g.paths, vec_at[vec_at[g.members, k], 0]];
}

// group k is removed now
func ugc_remove_group[h: i64, k: i64] {
    expr g = as_gc_pass[h];
    set g.freed += ugc_drop_group[k, g.members, g.paths, g.sizes, g.gone];
    set g.total -= vec_at[g.bytes, k];
    flag_set[g.dropped, k, 1];
}

/*
 * leased groups (a running build holds them) are marked kept; groups older
 * than days, and uncommitted ones older than UGC_SCRATCH_AGE, go
 */
func ugc_drop_expired[h: i64, days: i64] {
    expr g     = as_gc_pass[h];
    expr nl    = vec_len[g.live];
    mut k: i64 = 0;
    limit[k < vec_len[g.members]][k +%= 1] {
        expr head = ugc_group_head[h, k];
        if[nl > 0 && ugc_live[g.live_order, g.live, ugc_group_of[head] +% ugc_base[head]] == 1] {
            flag_set[g.dropped, k, GROUP_LEASED];
            continue;
        };
        expr age     = g.now -% vec_at[g.newest, k];
        expr expired = days > 0 && age > days *% SECS_PER_DAY;
        expr stale   = vec_at[g.committed, k] == 0 && age > UGC_SCRATCH_AGE;
        if[expired || stale] {
            ugc_remove_group[h, k];
        };
    };
}

/*
 * each module keeps its newest `keep` groups of each kind (artifacts, .in);
 * older ones go unless kept already
 */
func ugc_keep_generations[h: i64, keep: i64] {
    expr g  = as_gc_pass[h];
    expr ng = vec_len[g.members];
    if[keep <= 0 || ng == 0] {
        return;
    };
    // group -> "<dir/canon>\x01<kind>": the runs to keep `keep` of
    expr kinds = vec_new[];
    mut k: i64 = 0;
    limit[k < ng][k +%= 1] {
        expr cb = buf_new[128];
        buf_cstr[cb, cstr_at[ugc_group_of[ugc_group_of[ugc_group_head[h, k]]]]];
        buf_byte[cb, 1];
        buf_byte[cb, '0' as i64 +% vec_at[g.artifacts, k]];
        vec_push[kinds, cstr_at[buf_cstr_copy[cb]]];
    };
    expr order = ugc_iota[ng];
    ugc_sort_s[order, fe_alloc[ng *% 8 +% 8], kinds, 0, ng];
    expr kept  = fe_alloc[ng +% 1];
    mut r: i64 = 0;
    limit[r < ng] {
        expr first: cstr = cstr_at[vec_at[kinds, ia_get[order, r]]];
        mut e: i64       = r;
        limit[e < ng && cstr_eq[vec_at[kinds, ia_get[order, e]], first] == 1][e +%= 1] {};
        ugc_mark_newest[h, order, r, e, keep, kept];
        mut y: i64 = r;
        limit[y < e][y +%= 1] {
            expr grp = ia_get[order, y];
            if[byte_at[kept, grp] == 0 && byte_at[g.dropped, grp] == 0] {
                ugc_remove_group[h, grp];
            };
        };
        set r = e;
    };
}

// of the groups order[lo..hi), the newest keep get their flag in kept
func ugc_mark_newest[h: i64, order: i64, lo: i64, hi: i64, keep: i64, kept: i64] {
    expr g        = as_gc_pass[h];
    mut pick: i64 = 0;
    limit[pick < keep][pick +%= 1] {
        mut best: i64 = 0 -% 1;
        mut x: i64    = lo;
        limit[x < hi][x +%= 1] {
            expr grp = ia_get[order, x];
            if[byte_at[kept, grp] == 0 && (best < 0 || vec_at[g.newest, grp] > vec_at[g.newest, best])] {
                set best = grp;
            };
        };
        if[best >= 0] {
            flag_set[kept, best, 1];
        };
    };
}

// over cap bytes, the oldest groups go until three quarters of it are left
func ugc_shrink_to[h: i64, cap: i64] {
    expr g = as_gc_pass[h];
    if[cap <= 0 || g.total <= cap] {
        return;
    };
    expr ng    = vec_len[g.members];
    expr order = ugc_iota[ng];
    ugc_sort[order, fe_alloc[ng *% 8 +% 8], g.newest, 0, ng];
    expr goal  = cap / 4 *% 3;
    mut q: i64 = 0;
    limit[q < ng && g.total > goal][q +%= 1] {
        expr grp = ia_get[order, q];
        if[byte_at[g.dropped, grp] == 0] {
            set g.freed += ugc_drop_group[grp, g.members, g.paths, g.sizes, g.gone];
            set g.total -= vec_at[g.bytes, grp];
        };
    };
}

// d with exactly one trailing '/'
func ugc_dirslash[d: i64] return[i64] {
    expr n = cstr_len[cstr_at[d]];
    if[n > 0 && byte_at[d, n -% 1] == '/' as i64] {
        return d;
    };
    return cstr_addr[cat2[cstr_at[d], "/"]];
}

// 1 when the GC is switched off: SIGMA_CACHE_GC=0, else [build.cache] gc = false
func ugc_off[] return[i64] {
    return (ugc_setting["SIGMA_CACHE_GC", "gc", 1, 0] == 0) as i64;
}

/*
 * 1 when tree dir is due a GC: its dir/gc.stamp is older than the interval
 * (SIGMA_CACHE_GC_INTERVAL, [build.cache] gc_interval; default 3600); then
 * the stamp is renewed. A missing stamp is written and gives ifnew (a new
 * cache has nothing to collect, so a build there need not scan anything).
 */
func ugc_due[dir: i64, ifnew: i64] return[i64] {
    // under a CI memory limit (SIGMA_MEMCG) never on its own: a collection
    // stats every file of the cache, and the kernel charges their dentries
    // and inodes to the limit the jobs share (`sigc cache gc` still runs)
    if[drv_getenv["SIGMA_MEMCG"] != 0] {
        return 0;
    };
    @unsafe {
        expr stamp = cstr_addr[cat2[cstr_at[dir], "/gc.stamp"]];
        expr st    = fe_alloc[160];
        expr tsp   = fe_alloc[16];
        fe_syscall[SYS_CLOCK_GETTIME, cstr_at[0], tsp, 0, 0, 0];
        mut due: i64 = ifnew;
        if[fe_syscall[SYS_STAT, cstr_at[stamp], st, 0, 0, 0] == 0] {
            expr every = ugc_setting["SIGMA_CACHE_GC_INTERVAL", "gc_interval", 3600, 0];
            if[deref[bitcast[tsp, rawptr], i64] -% deref[bitcast[st +% 88, rawptr], i64] < every] {
                return 0;
            };
            set due = 1;
        };
        expr sb = buf_new[8];
        buf_cstr[sb, "gc\n"];
        mkdir_parents[stamp];
        unit_write[stamp, sb];
        return due;
    };
}

/*
 * One project cache tree (moddir, no trailing '/') under the [build.cache]
 * of the SIGMA.toml in tomldir (0: none), then, withstd, the shared std
 * cache, which the project's generations also protect -> the bytes freed
 * (or, under dry, that would be). force (sigc cache gc) ignores gc = false
 * and the interval; otherwise each tree, the std one too, is collected
 * only when ugc_due says so (ifnew: what a tree without a stamp gets).
 */
export func unit_cache_gc_run[moddir: i64, tomldir: i64, withstd: i64, force: i64, dry: i64] return[i64] {
    return ugc_run_trees[cstr_at[moddir], tomldir, withstd, force, dry, 1];
}

func ugc_run_trees[moddir_text: cstr, tomldir: i64, withstd: i64, force: i64, dry: i64, ifnew: i64] return[i64] {
    expr moddir    = cstr_addr[moddir_text];
    set G_ugc_toml = 0;
    if[tomldir != 0] {
        set G_ugc_toml = toml_in_dir[ugc_dirslash[tomldir]];
    };
    set G_ugc_std = 0;
    set G_ugc_dry = dry;
    if[force == 0 && ugc_off[] == 1] {
        return 0;
    };
    mut freed: i64 = 0;
    if[withstd == 1] {
        expr r = unit_std_root[];
        if[r != 0] {
            expr sd       = fe_cstr_of[r, cstr_len[cstr_at[r]] -% 1];
            set G_ugc_std = 1;
            if[force == 1 || ugc_due[sd, ifnew] == 1] {
                expr ps = vec_new[];
                expr ss = vec_new[];
                expr ts = vec_new[];
                ugc_scan[moddir, ps, ss, ts];
                expr gl = vec_new[];
                ugc_gen_lines[ps, gl];
                set freed += unit_cache_gc_dir[sd, gl];
            };
            set G_ugc_std = 0;
        };
    };
    if[dir_exists[moddir] == 1 && (force == 1 || ugc_due[moddir, ifnew] == 1)] {
        set freed += unit_cache_gc_dir[moddir, 0];
    };
    set G_ugc_dry = 0;
    return freed;
}

// sigc test's exit: the std cache, then the working directory's own, each
// when due (a cache never collected is due)
export func unit_cache_gc[] {
    ugc_run_trees[".sigma-cache/mod", cstr_addr[path_abs["."]], 1, 0, 0, 1];
}

// after a top-level build: its project's cache and the std cache, each
// when due; a brand-new cache only gets its stamp
export func unit_cache_gc_auto[rootdir: i64] {
    expr c     = unit_cache_dir[rootdir];
    mut e: i64 = cstr_len[cstr_at[c]] -% 1; // c ends in "<arch>/": its parent
    limit[e > 0 && byte_at[c, e -% 1] != '/' as i64][e -%= 1] {};
    if[e <= 1] {
        return;
    };
    ugc_run_trees[cstr_at[fe_cstr_of[c, e -% 1]], rootdir, 1, 0, 0, 0];
}

// every regular file below dir -> paths, sizes, mtimes (for sigc cache)
export func unit_cache_scan[dir: i64, ps: i64, ss: i64, ts: i64] {
    ugc_scan[dir, ps, ss, ts];
}

// the cache path of one of a module's files (a std module's: the shared one;
// from a read-only shared cache when it has the module's group)
export func unit_file[cache: i64, canon: i64, key: i64, ext_text: cstr] return[i64] {
    expr b       = buf_new[128];
    mut sd: cstr = cstr_at[unit_std_dir[cstr_at[canon]]];
    if[sd == null && key != 0 && unit_std_ro_has[canon, key, ext_text] == 1] {
        set sd = cstr_at[G_ustd_ro];
    };
    if[sd != null] {
        buf_cstr[b, sd];
    } else {
        buf_cstr[b, cstr_at[cache]];
    };
    buf_cstr[b, cstr_at[canon]];
    buf_byte[b, 46];
    buf_cstr[b, cstr_at[key]];
    buf_cstr[b, ext_text];
    return buf_cstr_copy[b];
}

// K, or for an uncacheable module a name of its own that is rebuilt
export func unit_key_or_nc[k0: i64, inf: i64] return[i64] {
    expr k = unit_full_key[k0, inf];
    if[k == 0] {
        return cstr_addr[cat2[cstr_at[k0], "-nc"]];
    };
    return k;
}

// write path atomically: a temporary beside it, then rename
export func unit_write[path: i64, b: i64] return[i64] {
    expr tmp = cat3[cstr_at[path], ".tmp", cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]]];
    if[write_file[tmp, b] != 0] {
        return 0 -% 1;
    };
    if[fe_syscall[SYS_RENAME, tmp, path, 0, 0, 0] != 0] {
        return 0 -% 1;
    };
    return 0;
}

// ── a --unit compile's outputs ──────────────────────────────────────────

// after sema and gen: the inputs file, then the interface, the sigIL and
// the object under K (book 18.12.2)
export func unit_child_finish[out: i64, prog: i64] return[i64] {
    expr inf: cstr = cstr_at[unit_file[G_ucache, G_ucanon, G_ukey, ".in"]];
    if[write_deps[cstr_addr[inf], 1] != 0] {
        zork_reason["cache-write"];
        zork_what[inf];
        zork_report[PH_DRIVER, "D041", cat2["Failed to write ", inf], 0 -% 1, 0];
        return 1;
    };
    expr k: cstr = cstr_at[unit_key_or_nc[G_ukey, cstr_addr[inf]]];
    // K for the parent (unit_record), with the inputs file it is of:
    // otherwise it hashes every input again
    expr kb = buf_new[160];
    buf_cstr[kb, k];
    buf_byte[kb, 10];
    buf_cstr[kb, stat_id[cstr_addr[inf]]];
    unit_write[cstr_addr[cat2[inf, ".key"]], kb];
    expr fbase: cstr = cstr_at[unit_file[G_ucache, G_ucanon, cstr_addr[k], ""]];
    expr sigf        = cstr_addr[cat2[fbase, ".sigil"]];
    if[unit_write[sigf, out] != 0] {
        zork_reason["cache-write"];
        zork_what[cstr_at[sigf]];
        zork_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 -% 1, 0];
        return 1;
    };
    expr p = buf_data[out];
    if[buf_len[out] > 19 && mem_eq[p, 19, "# sigma-link: libc\n", 19] == 1] {
        // through unit_write like every other member of the group
        expr lb = buf_new[8];
        buf_cstr[lb, "libc\n"];
        if[unit_write[cstr_addr[cat2[fbase, ".libc"]], lb] != 0] {
            zork_reason["cache-write"];
            zork_report[PH_CODEGEN, "C041", "Failed to write the libc marker", 0 -% 1, 0];
            return 1;
        };
    };
    mut itext: i64 = 0;
    if[G_uroot == 0 && (types_is_aggregate[0] == 1 || unit_source_count[] > 1)] {
        set itext = unit_iface_write[];
    } elif[G_uroot == 0] {
        set itext = iface_write[prog];
    };
    if[G_uroot == 0 && unit_write[cstr_addr[cat2[fbase, ".sigi"]], itext] != 0] {
        zork_reason["cache-write"];
        zork_report[PH_CODEGEN, "C041", "Failed to write the module interface", 0 -% 1, 0];
        return 1;
    };
    return unit_assemble[out, sigf, cstr_addr[fbase], G_uroot, umap_avails[]];
}

// ── the program: every module, then the link ────────────────────────────

// the module cache: SIGMA_CACHE, else .sigma-cache/mod/<arch>/ in the
// project root (the root module's SIGMA.toml directory, or its directory)
export func unit_cache_dir[rootdir: i64] return[i64] {
    mut c: i64 = drv_getenv["SIGMA_CACHE"];
    expr b     = buf_new[128];
    if[c != 0 && byte_of[c] != 0] {
        buf_cstr[b, cstr_at[c]];
        if[byte_at[c, cstr_len[cstr_at[c]] -% 1] != '/' as i64] {
            buf_byte[b, 47];
        };
    } else {
        buf_cstr[b, cstr_at[rootdir]];
        if[cstr_len[cstr_at[rootdir]] > 0 && byte_at[rootdir, cstr_len[cstr_at[rootdir]] -% 1] != '/' as i64] {
            buf_byte[b, 47];
        };
        buf_cstr[b, ".sigma-cache/mod/"];
    };
    buf_cstr[b, drv_target_name[]];
    buf_byte[b, 47];
    return buf_cstr_copy[b];
}

mut G_uprogdir: i64 = 0; // the root module's directory, for the --unit compiles
// one build's per-module state, indexed by module id
mut G_ucanons: i64  = 0; // canonical name
mut G_uihash: i64   = 0; // its interface's hash (SHA-256 of the .sigi)
mut G_uobjs: i64    = 0; // its object file
mut G_uk0: i64      = 0; // the key its child was given
mut G_ukeyv: i64    = 0; // the key its outputs live under
mut G_upids: i64    = 0; // its child, while one runs
mut G_umapfs: i64   = 0; // the map file its child was given
mut G_ulogfs: i64   = 0; // its child's log
mut G_ucmds: i64    = 0; // its child's command line, to reproduce a crash
mut G_ustate: i64   = 0; // 0 pending, 1 running, 2 done
mut G_ulibobj: i64  = 0; // a dependency library's object for it
mut G_uiface: i64   = 0; // ... and its interface
mut G_udeplibs: i64 = 0; // --lib: the manifests of the libraries depended on
mut G_upidtxt: i64  = 0; // this process's pid, for unique child file names
mut G_urc: i64      = 0; // the status of the last child reaped

// a module that comes from a dependency's manifest (book 24.5): its
// canonical name, its interface and its object, all already built
export func unit_set_lib[mid: i64, canon: i64, obj: i64, iface: i64] {
    @unsafe {
        if[G_ucanons == 0] {
            fe_perm_begin[];
            set G_ucanons = fe_alloc[8192];
            fe_perm_end[];
            set G_ulibobj = fe_alloc[8192];
            set G_uiface  = fe_alloc[8192];
        };
        set deref[bitcast[G_ucanons +% mid *% 8, rawptr], i64] = canon;
        set deref[bitcast[G_ulibobj +% mid *% 8, rawptr], i64] = obj;
        set deref[bitcast[G_uiface +% mid *% 8, rawptr], i64]  = iface;
    };
}

// --lib <manifest>
// push onto v the objects of the modules that come from dependency
// libraries, once each: a whole-program link needs them (book 24.5)
export func unit_lib_objs[v: i64] {
    if[G_ulibobj == 0] {
        return;
    };
    @unsafe {
        mut i: i64 = 0;
        limit[i < use_mod_count[]][i +%= 1] {
            expr o: cstr = cstr_at[deref[bitcast[G_ulibobj +% i *% 8, rawptr], i64]];
            if[o != null] {
                mut seen: i64 = 0;
                mut j: i64    = 0;
                limit[j < vec_len[v]][j +%= 1] {
                    if[cstr_eq[vec_at[v, j], o] == 1] {
                        set seen = 1;
                    };
                };
                if[seen == 0] {
                    vec_push[v, o];
                };
            };
        };
    };
}

export func unit_add_deplib[p: i64] {
    if[G_udeplibs == 0] {
        fe_perm_begin[];
        set G_udeplibs = vec_new[];
        fe_perm_end[];
    };
    vec_push[G_udeplibs, cstr_at[p]];
}

/*
 * merge the libraries' manifests into the module map: their modules are
 * found by source path (like our own) and by canonical name (so that the
 * source need not exist), and are never compiled here (book 24.5)
 * -> 0, or 1 after reporting
 */
/*
 * an installed toolchain's prebuilt std/term (libsig/<arch>/libsig.manifest
 * under the root, written by tools/tasks/libsig.sigs): when it is there, std
 * and term come from it like a --lib dependency (never compiled, never cached)
 * and their objects from libsig.a, or libsig.so with --dynamic. A dev tree
 * has none; SIGMA_LIB (other std sources) turns it off.
 */
mut G_uprebuilt: i64 = 0; // 1 once looked for, then the manifest's path or 1
export func unit_prebuilt[] return[i64] {
    if[G_uprebuilt == 0] {
        set G_uprebuilt = 1;
        expr sl         = drv_getenv["SIGMA_LIB"];
        if[sl == 0 || byte_of[sl] == 0] {
            expr mp: cstr = drv_tool["SIGMA_LIBSIG", cat3["libsig/", drv_target_name[], "/libsig.manifest"]];
            if[fe_syscall[SYS_ACCESS, mp, 4, 0, 0, 0] == 0] { // R_OK
                fe_perm_begin[];
                set G_uprebuilt = cstr_addr[cat2[mp, ""]];
                fe_perm_end[];
            };
        };
    };
    if[G_uprebuilt == 1] {
        return 0;
    };
    return G_uprebuilt;
}

// a whole-program compile: std comes from source, never from libsig
export func unit_prebuilt_off[] {
    set G_uprebuilt = 1;
}

// a manifest's path field: relative ones are relative to the manifest
func unit_lib_path[dir: cstr, d: i64, n: i64] return[i64] {
    if[n > 0 && byte_at[d, 0] != '/' as i64] {
        return cstr_addr[path_abs[cat2[dir, cstr_at[fe_cstr_of[d, n]]]]];
    };
    return cstr_addr[cstr_at[fe_cstr_of[d, n]]];
}

export func unit_load_deplibs[] return[i64] {
    if[unit_prebuilt[] != 0] {
        unit_add_deplib[unit_prebuilt[]];
    };
    if[G_udeplibs == 0] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_udeplibs]][i +%= 1] {
        expr p: cstr = cstr_at[vec_at[G_udeplibs, i]];
        expr b       = read_file[cstr_addr[p]];
        // the manifest's directory, for its relative paths
        expr pn     = cstr_len[p];
        mut ps: i64 = pn;
        limit[ps > 0 && byte_at[cstr_addr[p], ps -% 1] != '/' as i64][ps -%= 1] {};
        mut mdir: cstr = "./";
        if[ps > 0] {
            set mdir = cstr_at[fe_cstr_of[cstr_addr[p], ps]];
        };
        // "# archive F" / "# shared F": every module's object is that file
        mut lobj: i64 = 0;
        if[b == 0] {
            zork_reason["lib-manifest"];
            zork_what[p];
            zork_report[
                PH_DRIVER,
                "D041",
                cat2["Failed to load the library manifest ", p],
                0 -% 1,
                0,
            ];
            return 1;
        };
        expr d     = buf_data[b];
        expr n     = buf_len[b];
        mut k: i64 = 0;
        limit[k < n] {
            mut e: i64 = line_end[d, n, k];
            // the first line names the target it was built for
            if[e -% k > 12 && byte_at[d, k] == '#' as i64 && mem_eq[d +% k, 12, "# sigma-lib ", 12] == 1] {
                mut a2: i64 = k +% 12;
                limit[a2 < e && byte_at[d, a2] != ' ' as i64][a2 +%= 1] {};
                if[cstr_eq[fe_cstr_of[d +% k +% 12, a2 -% k -% 12], drv_target_name[]] == 0] {
                    zork_reason["lib-target"];
                    zork_what[p];
                    zork_expected[drv_target_name[]];
                    zork_report[
                        PH_DRIVER,
                        "D041",
                        cat3["The library manifest ", p, " was built for another target"],
                        0 -% 1,
                        0,
                    ];
                    return 1;
                };
            } elif[e -% k > 8 && mem_eq[d +% k, 8, "# tools ", 8] == 1] {
                // the tools that built it: <root>/build/tools.id, if any, must agree
                expr tid = read_file[cstr_addr[drv_tool["SIGMA_TOOLS_ID", "build/tools.id"]]];
                if[tid != 0] {
                    mut tn: i64 = buf_len[tid];
                    limit[tn > 0 && byte_at[buf_data[tid], tn -% 1] <= 32][tn -%= 1] {};
                    if[tn != e -% k -% 8 || mem_eq[buf_data[tid], tn, cstr_at[d +% k +% 8], tn] == 0] {
                        zork_reason["lib-tools"];
                        zork_what[p];
                        zork_expected[cstr_at[fe_cstr_of[buf_data[tid], tn]]];
                        zork_fix["reinstall the toolchain (make install): its libsig and its tools must come from one build"];
                        zork_report[
                            PH_DRIVER,
                            "D041",
                            cat3["The library manifest ", p, " was built by other tools than this sigc"],
                            0 -% 1,
                            0,
                        ];
                        return 1;
                    };
                };
            } elif[e -% k > 10 && mem_eq[d +% k, 10, "# archive ", 10] == 1] {
                if[lobj == 0 || drv_dynamic_mode[] == 0] {
                    set lobj = unit_lib_path[mdir, d +% k +% 10, e -% k -% 10];
                };
            } elif[e -% k > 9 && mem_eq[d +% k, 9, "# shared ", 9] == 1] {
                if[drv_dynamic_mode[] == 1] {
                    set lobj = unit_lib_path[mdir, d +% k +% 9, e -% k -% 9];
                };
            } elif[e > k && byte_at[d, k] != '#' as i64] {
                mut t1: i64 = k;
                limit[t1 < e && byte_at[d, t1] != '\t' as i64][t1 +%= 1] {};
                mut t2: i64 = t1 +% 1;
                limit[t2 < e && byte_at[d, t2] != '\t' as i64][t2 +%= 1] {};
                mut t3: i64 = t2 +% 1;
                limit[t3 < e && byte_at[d, t3] != '\t' as i64][t3 +%= 1] {};
                if[t3 < e] {
                    mut obj: i64 = lobj;
                    if[obj == 0] {
                        set obj = unit_lib_path[mdir, d +% t3 +% 1, e -% t3 -% 1];
                    };
                    umap_add[
                        fe_cstr_of[
                            d +% k,
                            t1 -% k,
                        ],
                        unit_lib_path[mdir, d +% t1 +% 1, t2 -% t1 -% 1],
                        unit_lib_path[mdir, d +% t2 +% 1, t3 -% t2 -% 1],
                        obj,
                    ];
                };
            };
            set k = e +% 1;
        };
    };
    return 0;
}

// the per-module arrays, and the canonical names: a module's path below
// its library or root directory; a dependency's module gets its
// interface's hash, since it is not compiled again -> the cache directory
export func unit_setup[rootdir: i64] return[i64] {
    @unsafe {
        // the discovery pass lexed and parsed every module here; each unit
        // compile reports its own file's warnings again, so drop ours
        zork_drop_warnings[];
        expr cache = unit_cache_dir[rootdir];
        mkdir_parents[cstr_addr[cat2[cstr_at[cache], "x"]]];
        // hold both caches' GC locks (shared) before the first cache read:
        // taking them only at the first lease left a window in which another
        // run's GC could drop the groups this build was about to read
        unit_lease_of[cache];
        expr sdir = unit_std_dir["std.x"];
        if[sdir != 0] {
            unit_lease_of[sdir];
        };
        expr n = use_mod_count[] +% 1;
        if[G_ucanons == 0] {
            fe_perm_begin[];
            set G_ucanons = fe_alloc[n *% 8];
            fe_perm_end[];
            set G_ulibobj = fe_alloc[n *% 8];
            set G_uiface  = fe_alloc[n *% 8];
        };
        set G_uihash = fe_alloc[n *% 8];
        set G_uobjs  = fe_alloc[n *% 8];
        set G_uk0    = fe_alloc[n *% 8];
        set G_ukeyv  = fe_alloc[n *% 8];
        set G_upids  = fe_alloc[n *% 8];
        set G_umapfs = fe_alloc[n *% 8];
        set G_ulogfs = fe_alloc[n *% 8];
        set G_ucmds  = fe_alloc[n *% 8];
        set G_ustate = fe_alloc[n *% 8];
        mut i: i64   = 0;
        limit[i < use_mod_count[]][i +%= 1] {
            if[deref[bitcast[G_ulibobj +% i *% 8, rawptr], i64] != 0] {
                // a dependency library's module: already compiled (book 24.5)
                expr ift = read_file[deref[bitcast[G_uiface +% i *% 8, rawptr], i64]];
                guard[ift != 0] else {
                    zork_reason["lib-iface"];
                    zork_what[cstr_at[deref[bitcast[G_uiface +% i *% 8, rawptr], i64]]];
                    zork_report[
                        PH_DRIVER,
                        "D041",
                        cat2[
                            "Failed to load the module interface ",
                            cstr_at[deref[bitcast[G_uiface +% i *% 8, rawptr], i64]],
                        ],
                        0 -% 1,
                        0,
                    ];
                    return cache;
                };
                expr ifp0     = deref[bitcast[G_uiface +% i *% 8, rawptr], i64];
                mut ift2: i64 = ift;
                if[unit_inl_of[ifp0] != 0] {
                    set ift2 = unit_iface_inl[ift, unit_inl_of[ifp0]];
                };
                set deref[bitcast[G_uihash +% i *% 8, rawptr], i64] = sha_buf[ift2];
                set deref[bitcast[G_uobjs +% i *% 8, rawptr], i64]  = deref[bitcast[G_ulibobj +% i *% 8, rawptr], i64];
            } elif[use_mod_is_header[i] == 0 && deref[bitcast[G_ucanons +% i *% 8, rawptr], i64] == 0] {
                mut c: cstr = cstr_at[unit_canon_of[
                    cstr_addr[path_abs[use_mod_path[i]]],
                    rootdir,
                    use_libdirs[],
                    use_nlib[],
                ]];
                // two files with one canonical name: the later one is renamed
                mut j: i64 = 0;
                limit[j < i][j +%= 1] {
                    if[deref[bitcast[G_ucanons +% j *% 8, rawptr], i64] != 0 && cstr_eq[deref[bitcast[G_ucanons +% j *% 8, rawptr], i64], c] == 1] {
                        set c = cat3[c, "_m", cstr_at[int_text[i]]];
                    };
                };
                set deref[bitcast[G_ucanons +% i *% 8, rawptr], i64] = cstr_addr[c];
            };
        };
        // import cycles between units: each compiles as one (book 18.12.7)
        unit_components[];
        // the units' imports change with the components: asked afresh
        set G_udepsm = 0;
        return cache;
    };
}

// start compiling a module unless its key is unchanged: 0, or a failure
// code; an unchanged module is recorded at once and its state is 2, a
// compiled one's state is 1 while its child runs (book 18.12.2)
export func unit_start[mid: i64, isroot: i64, cache: i64] return[i64] {
    @unsafe {
        expr path      = use_mod_path[mid];
        expr canon     = deref[bitcast[G_ucanons +% mid *% 8, rawptr], i64];
        expr ispkg     = unit_is_multi[mid];
        mut srch: cstr = cstr_at[0];
        if[ispkg == 1] {
            set srch = unit_files_sha[mid];
        } else {
            set srch = cstr_at[unit_file_sha[cstr_addr[path]]];
        };
        if[srch == null] {
            zork_reason["source-read"];
            zork_what[path];
            zork_report[PH_DRIVER, "D041", cat2["Failed to load the file ", path], 0 -% 1, 0];
            return 1;
        };
        expr kb = buf_new[512];
        buf_cstr[kb, unit_config[unit_shared_canon[canon]]];
        buf_cstr[kb, cstr_at[canon]];
        if[isroot == 1] {
            buf_cstr[kb, " root"];
            if[gget_G_prov[] != 0] {
                buf_cstr[kb, " provenance "];
                buf_cstr[kb, cstr_at[gget_G_prov[]]];
            };
            if[G_ulibc == 1] {
                buf_cstr[kb, " libc"];
            };
        };
        // its test flags (sigc test): the root's and batch members' only
        expr tflags = unit_test_flags[cstr_addr[path], isroot];
        mut tq: i64 = 0;
        limit[tq < vec_len[tflags]][tq +%= 1] {
            buf_cstr[kb, " "];
            buf_cstr[kb, cstr_at[vec_at[tflags, tq]]];
        };
        // the checks a nested SIGMA.toml makes stricter for its modules (24.2)
        expr nested = settings_nested[cstr_addr[path]];
        set tq      = 0;
        limit[tq < vec_len[nested]][tq +%= 1] {
            buf_cstr[kb, " "];
            buf_cstr[kb, cstr_at[vec_at[nested, tq]]];
        };
        // the build.sig files[...] rules that match this module (24.19)
        expr frules = vec_new[];
        expr fcs    = drv_filecfg[];
        if[fcs != 0] {
            expr apath  = cstr_addr[path_abs[path]];
            mut fr: i64 = 0;
            limit[fr < vec_len[fcs]][fr +%= 1] {
                expr rr     = vec_at[fcs, fr];
                mut tb: i64 = 0;
                limit[byte_at[rr, tb] != '\t' as i64 && byte_at[rr, tb] != 0][tb +%= 1] {};
                if[byte_at[rr, tb] == '\t' as i64 && drv_glob_match[fe_cstr_of[rr, tb], 0, apath, 0] == 1] {
                    vec_push[frules, cstr_at[rr +% tb +% 1]];
                    buf_cstr[kb, " rule "];
                    buf_cstr[kb, cstr_at[rr +% tb +% 1]];
                };
            };
        };
        buf_byte[kb, 10];
        buf_cstr[kb, srch];
        buf_byte[kb, 10];
        // the interfaces it imports (header modules are never cached)
        expr nc     = unit_has_header[mid];
        expr deps   = unit_deps[mid];
        mut di: i64 = 0;
        limit[di < vec_len[deps]][di +%= 1] {
            expr dep = vec_at[deps, di];
            buf_cstr[kb, cstr_at[deref[bitcast[G_ucanons +% dep *% 8, rawptr], i64]]];
            buf_byte[kb, 32];
            buf_cstr[kb, cstr_at[deref[bitcast[G_uihash +% dep *% 8, rawptr], i64]]];
            buf_byte[kb, 10];
        };
        if[isroot == 1 && G_ulibc == 1] {
            unit_forward["--libc"];
        };
        mut k0: i64 = sha_buf[kb];
        if[nc == 1] {
            // a C header's declarations are not tracked: always compiled
            set k0 = cstr_addr[cat2[cstr_at[k0], "h"]];
        };
        set deref[bitcast[G_uk0 +% mid *% 8, rawptr], i64] = k0;
        expr inf                                           = unit_file[cache, canon, k0, ".in"];
        mut k: i64                                         = unit_full_key[k0, inf];
        if[nc == 1 || drv_force[] == 1] {
            set k = 0;
        };
        // leased before the hit test, so a GC that reads the lease keeps it
        unit_lease_add[cache, canon, k0];
        unit_lease_add[cache, canon, k];
        mut hit: i64 = 0;
        if[k != 0 && unit_group_ok[cache, canon, k] == 1 && path_exists[unit_file[cache, canon, k, ".o"]] == 1] {
            set hit = 1;
            if[isroot == 0 && path_exists[unit_file[cache, canon, k, ".sigi"]] == 0] {
                set hit = 0;
            };
            // the link reads the root's sigIL
            if[isroot == 1 && path_exists[unit_file[cache, canon, k, ".sigil"]] == 0] {
                set hit = 0;
            };
        };
        if[drv_verbose[] == 1] {
            // printed in build order, whatever the timing of the children
            err_cstr["sigc: "];
            err_cstr[cstr_at[canon]];
            if[hit == 1] {
                err_cstr[" hit\n"];
            } else {
                err_cstr[" miss\n"];
            };
        };
        if[hit == 1] {
            unit_touch[cache, canon, k0, k];
            set deref[bitcast[G_ukeyv +% mid *% 8, rawptr], i64] = k;
            expr old                                             = read_file[unit_file[cache, canon, k, ".log"]];
            if[old != 0 && buf_len[old] > 0] {
                err_cstr[cstr_at[buf_data[old]]];
            };
            set deref[bitcast[G_ustate +% mid *% 8, rawptr], i64] = 2;
            return unit_record[mid, isroot, cache];
        };
        // its own map and log, so that several modules can compile at once
        expr mapf      = cat3[cstr_at[cache], "map.", cat3[cstr_at[G_upidtxt], ".", cstr_at[canon]]];
        mut mtext: i64 = 0;
        if[isroot == 1] {
            set mtext = umap_text[];
        } else {
            set mtext = umap_text_for[mid];
        };
        // the hashes the unit's key will need again: its source, its toml
        if[ispkg == 1] {
            expr ufs    = unit_files[mid];
            mut fi: i64 = 0;
            limit[fi < vec_len[ufs]][fi +%= 1] {
                fhash_seed_line[mtext, cstr_addr[path_abs[cstr_at[vec_at[ufs, fi]]]]];
            };
        } else {
            fhash_seed_line[mtext, cstr_addr[path_abs[path]]];
        };
        expr mtoml = module_toml[cstr_addr[path]];
        if[mtoml != 0] {
            fhash_seed_line[mtext, cstr_addr[path_abs[cstr_at[deref[bitcast[mtoml +% 24, rawptr], i64]]]]];
        };
        if[write_file[mapf, mtext] != 0] {
            zork_reason["cache-write"];
            zork_what[mapf];
            zork_report[PH_DRIVER, "D041", cat2["Failed to write ", mapf], 0 -% 1, 0];
            return 1;
        };
        expr av = vec_new[];
        vec_push[av, drv_self[]];
        vec_push[av, "--unit"];
        vec_push[av, cstr_at[canon]];
        if[isroot == 1] {
            vec_push[av, "--unit-root"];
        };
        vec_push[av, "--unit-map"];
        vec_push[av, mapf];
        vec_push[av, "--unit-cache"];
        vec_push[av, cstr_at[cache]];
        vec_push[av, "--unit-key"];
        vec_push[av, cstr_at[k0]];
        // the other units of its import cycle, compiled with it
        expr wms    = unit_mods[mid];
        mut wi: i64 = 0;
        limit[wi < vec_len[wms]][wi +%= 1] {
            expr wm = vec_at[wms, wi];
            if[wm != mid && types_member_owner[wm] == 0] {
                vec_push[av, "--unit-with"];
                vec_push[av, cstr_at[deref[bitcast[G_ucanons +% wm *% 8, rawptr], i64]]];
                vec_push[av, use_mod_path[wm]];
            };
        };
        mut tf: i64 = 0;
        limit[tf < vec_len[tflags]][tf +%= 1] {
            vec_push[av, cstr_at[vec_at[tflags, tf]]];
        };
        vec_push[av, "--unit-progdir"];
        vec_push[av, cstr_at[G_uprogdir]];
        // the program's target and level, not the module's own SIGMA.toml's
        vec_push[av, "-t"];
        vec_push[av, drv_target_name[]];
        if[byte_of[cstr_addr[drv_opt_flag[]]] != 0] {
            vec_push[av, drv_opt_flag[]];
        };
        if[G_ufwd != 0] {
            mut fi: i64 = 0;
            limit[fi < vec_len[G_ufwd]][fi +%= 1] {
                vec_push[av, cstr_at[vec_at[G_ufwd, fi]]];
            };
        };
        mut nq: i64 = 0;
        limit[nq < vec_len[nested]][nq +%= 1] {
            vec_push[av, cstr_at[vec_at[nested, nq]]];
        };
        if[G_uoutbase != 0] {
            // what @ctx[].link_* asks about (not part of the key: a module
            // that asks is never cached)
            vec_push[av, "--link-output"];
            vec_push[av, cstr_at[G_uoutbase]];
        };
        mut fq: i64 = 0;
        limit[fq < vec_len[frules]][fq +%= 1] {
            vec_push[av, "--file-rule"];
            vec_push[av, cstr_at[vec_at[frules, fq]]];
        };
        vec_push[av, path];
        // its diagnostics are kept with its object, to be shown again
        // whenever the cached object is used (warnings, book 18.12.2)
        expr logf                                             = cstr_addr[cat3[cstr_at[cache], "log.", cat3[cstr_at[G_upidtxt], ".", cstr_at[canon]]]];
        set deref[bitcast[G_umapfs +% mid *% 8, rawptr], i64] = cstr_addr[mapf];
        set deref[bitcast[G_ulogfs +% mid *% 8, rawptr], i64] = logf;
        expr cmd                                              = buf_new[512];
        mut ca: i64                                           = 0;
        limit[ca < vec_len[av]][ca +%= 1] {
            if[ca > 0] {
                buf_byte[cmd, 32];
            };
            buf_cstr[cmd, cstr_at[vec_at[av, ca]]];
        };
        set deref[bitcast[G_ucmds +% mid *% 8, rawptr], i64] = buf_cstr_copy[cmd];
        expr pid                                             = drv_spawn[av, logf, 1];
        if[pid < 0] {
            drv_unlink[cstr_addr[mapf]];
            set deref[bitcast[G_ulogfs +% mid *% 8, rawptr], i64] = 0;
            return 1;
        };
        set deref[bitcast[G_upids +% mid *% 8, rawptr], i64]  = pid;
        set deref[bitcast[G_ustate +% mid *% 8, rawptr], i64] = 1;
        return 0;
    };
}

// a finished module's child: its log, then its outputs -> 0, or its code
export func unit_reap[mid: i64, rc: i64, isroot: i64, cache: i64] return[i64] {
    @unsafe {
        expr logf                                             = deref[bitcast[G_ulogfs +% mid *% 8, rawptr], i64];
        expr mapf                                             = deref[bitcast[G_umapfs +% mid *% 8, rawptr], i64];
        set deref[bitcast[G_upids +% mid *% 8, rawptr], i64]  = 0;
        set deref[bitcast[G_ulogfs +% mid *% 8, rawptr], i64] = 0;
        mut lg: i64                                           = 0;
        if[logf != 0] {
            set lg = read_file[logf];
            if[lg != 0 && buf_len[lg] > 0] {
                err_cstr[cstr_at[buf_data[lg]]];
            };
        };
        if[rc > 128 && rc < 128 +% 65] {
            // killed by a signal: the compiler itself crashed. Its map is
            // kept, so the same command reproduces it (under a debugger)
            unit_report_crash[mid, rc -% 128, mapf];
        } elif[rc == 1 && lg != 0 && buf_has[lg, "Null pointer dereference"] == 1] {
            // the runtime's null-access handler (core/rt) stopped it: the
            // same crash, already explained by the handler's line
            unit_report_crash[mid, 0, mapf];
        } elif[drv_getenv["SIGMA_KEEP_MAPS"] == 0] {
            drv_unlink[mapf];
        };
        if[rc != 0] {
            if[logf != 0] {
                drv_unlink[logf];
            };
            return rc;
        };
        expr canon = deref[bitcast[G_ucanons +% mid *% 8, rawptr], i64];
        expr k0    = deref[bitcast[G_uk0 +% mid *% 8, rawptr], i64];
        expr k     = unit_key_or_nc[k0, unit_file[cache, canon, k0, ".in"]];
        expr kept  = unit_file[cache, canon, k, ".log"];
        if[lg != 0 && buf_len[lg] > 0] {
            if[logf != 0] {
                fe_syscall[SYS_RENAME, cstr_at[logf], kept, 0, 0, 0];
            };
        } else {
            if[logf != 0] {
                drv_unlink[logf];
            };
            drv_unlink[kept];
        };
        // the commit point: the group becomes a cache hit only now
        if[unit_commit[cache, canon, k0, k] != 0] {
            zork_reason["cache-write"];
            zork_report[
                PH_DRIVER,
                "D041",
                cat2["Failed to commit ", cstr_at[unit_file[cache, canon, k, ".ok"]]],
                0 -% 1,
                0,
            ];
            return 1;
        };
        set deref[bitcast[G_ustate +% mid *% 8, rawptr], i64] = 2;
        return unit_record[mid, isroot, cache];
    };
}

// K as the compile that wrote inf left it in inf.key, if inf is still the
// file it was taken of; else 0
func unit_key_of_child[inf: i64] return[i64] {
    expr t = read_file[cstr_addr[cat2[cstr_at[inf], ".key"]]];
    if[t == 0] {
        return 0;
    };
    expr p     = buf_data[t];
    expr n     = buf_len[t];
    mut j: i64 = line_end[p, n, 0];
    if[j == 0 || j >= n] {
        return 0;
    };
    expr id = stat_id[inf];
    if[n -% j -% 1 != cstr_len[id] || mem_eq[p +% j +% 1, n -% j -% 1, id, cstr_len[id]] == 0] {
        return 0;
    };
    return fe_cstr_of[p, j];
}

// after a module's object exists under K: its object, the libc marker of
// its initialization, the files it read (for sigc --deps), its interface
// and its entry in the module map (book 18.12)
export func unit_record[mid: i64, isroot: i64, cache: i64] return[i64] {
    @unsafe {
        expr canon = deref[bitcast[G_ucanons +% mid *% 8, rawptr], i64];
        expr inf   = unit_file[cache, canon, deref[bitcast[G_uk0 +% mid *% 8, rawptr], i64], ".in"];
        // the compile may have rewritten inf since the key was first taken;
        // the unit that did says what K became (unit_child_finish)
        expr kprev = unit_full_key[deref[bitcast[G_uk0 +% mid *% 8, rawptr], i64], inf]; // the hit test's key (memoized)
        unit_full_key_forget[inf];
        mut k: i64 = unit_key_of_child[inf];
        if[k == 0] {
            set k = unit_key_or_nc[deref[bitcast[G_uk0 +% mid *% 8, rawptr], i64], inf];
            // -nc although the hit test had a real key whose group is there:
            // the .in could not be read just now, not a module turned uncacheable
            if[kprev != 0 && ends_with[k, "-nc"] == 1 && path_exists[unit_file[cache, canon, k, ".sigi"]] == 0 && unit_group_ok[cache, canon, kprev] == 1] {
                set k = kprev;
            };
        };
        set deref[bitcast[G_ukeyv +% mid *% 8, rawptr], i64] = k;
        unit_lease_add[cache, canon, k];
        expr fbase: cstr                                     = cstr_at[unit_file[cache, canon, k, ""]];
        set deref[bitcast[G_uobjs +% mid *% 8, rawptr], i64] = cstr_addr[cat2[fbase, ".o"]];
        if[path_exists[cstr_addr[cat2[fbase, ".libc"]]] == 1] {
            set G_ulibc = 1;
        };
        // what it read, for sigc --deps
        expr ins = read_file[inf];
        if[ins != 0] {
            expr ip    = buf_data[ins];
            expr iln   = buf_len[ins];
            mut i: i64 = 0;
            limit[i < iln] {
                mut j: i64 = line_end[ip, iln, i];
                if[j > i] {
                    expr f = fe_cstr_of[ip +% i, j -% i];
                    if[cstr_eq[f, "!nocache"] == 1] {
                        fe_note_nocache[];
                    } else {
                        fe_note_input[f];
                    };
                };
                set i = j +% 1;
            };
        };
        if[isroot == 0] {
            expr ifp = cat2[fbase, ".sigi"];
            expr ift = read_file[cstr_addr[ifp]];
            if[ift == 0] {
                zork_reason["cache-read"];
                zork_what[ifp];
                zork_report[
                    PH_DRIVER,
                    "D041",
                    cat2["Failed to load the module interface ", ifp],
                    0 -% 1,
                    0,
                ];
                return 1;
            };
            // the interface plus its imports' hashes: a module that
            // re-exports (a hub) changes when what it re-exports does, so
            // importers that instantiate those generics rebuild
            expr hb = buf_new[256];
            buf_cstr[hb, unit_ok_isha[cache, canon, k, ift]];
            buf_byte[hb, 10];
            expr rdeps   = unit_deps[mid];
            mut rdi: i64 = 0;
            limit[rdi < vec_len[rdeps]][rdi +%= 1] {
                expr hd: cstr = cstr_at[deref[bitcast[G_uihash +% vec_at[rdeps, rdi] *% 8, rawptr], i64]];
                if[hd != null] {
                    buf_cstr[hb, hd];
                    buf_byte[hb, 10];
                };
            };
            set deref[bitcast[G_uihash +% mid *% 8, rawptr], i64] = sha_buf[hb];
            // every module of the unit names the one interface (a package's
            // directory with its '/')
            expr rms    = unit_mods[mid];
            mut ri: i64 = 0;
            limit[ri < vec_len[rms]][ri +%= 1] {
                expr mm = vec_at[rms, ri];
                set deref[
                    bitcast[G_uihash +% mm *% 8, rawptr],
                    i64,
                ] = deref[bitcast[G_uihash +% mid *% 8, rawptr], i64];
                mut msrc: i64 = cstr_addr[path_abs[use_mod_path[mm]]];
                if[types_is_aggregate[mm] == 1] {
                    set msrc = cstr_addr[cat2[cstr_at[msrc], "/"]];
                };
                umap_add[deref[bitcast[G_ucanons +% mm *% 8, rawptr], i64], msrc, cstr_addr[ifp], 0];
            };
        };
        return 0;
    };
}

// 1 when every module it imports is built (the import graph is acyclic,
// D049, so a build always makes progress)
export func unit_ready[mid: i64] return[i64] {
    @unsafe {
        expr deps   = unit_deps[mid];
        mut di: i64 = 0;
        limit[di < vec_len[deps]][di +%= 1] {
            if[deref[bitcast[G_ustate +% vec_at[deps, di] *% 8, rawptr], i64] != 2] {
                return 0;
            };
        };
        return 1;
    };
}

/*
 * each module's priority: its source size plus the heaviest chain of
 * modules that import it (sizes stand in for compile times). The modules
 * that start first are those the most work waits on: in import order a
 * deep chain (std's crypto -> x509 -> tls -> http) started late and ran
 * alone at the end of a cold build
 */
mut G_uprio: i64 = 0;

func unit_priorities[] {
    @unsafe {
        expr n = use_mod_count[];
        fe_perm_begin[];
        expr w      = fe_alloc[(n +% 1) *% 8];
        set G_uprio = fe_alloc[(n +% 1) *% 8];
        fe_perm_end[];
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            mut b: i64  = 4096; // a module's own fixed cost
            mut st: i64 = 0;
            if[cstr_addr[use_mod_path[i]] != 0] {
                set st = lstat_of[cstr_addr[use_mod_path[i]]];
            };
            if[st != 0] {
                set b +%= cstr_addr[stat_bytes[st]]; // st_size
            };
            set deref[bitcast[w +% i *% 8, rawptr], i64]       = b;
            set deref[bitcast[G_uprio +% i *% 8, rawptr], i64] = b;
        };
        // importers come after their imports in topo order: from the end
        mut oi: i64 = use_ntopo[];
        limit[oi > 0][oi -%= 1] {
            expr mid    = use_topo_at[oi -% 1];
            expr pm     = deref[bitcast[G_uprio +% mid *% 8, rawptr], i64];
            expr deps   = unit_deps[mid];
            mut di: i64 = 0;
            limit[di < vec_len[deps]][di +%= 1] {
                expr d = vec_at[deps, di];
                expr c = deref[bitcast[w +% d *% 8, rawptr], i64] +% pm;
                if[c > deref[bitcast[G_uprio +% d *% 8, rawptr], i64]] {
                    set deref[bitcast[G_uprio +% d *% 8, rawptr], i64] = c;
                };
            };
        };
    };
}

// the module that can start with the most work waiting on it, or -1
export func unit_next_ready[] return[i64] {
    @unsafe {
        mut best: i64 = 0 -% 1;
        mut bp: i64   = 0 -% 1;
        mut oi: i64   = 0;
        limit[oi < use_ntopo[]][oi +%= 1] {
            expr mid = use_topo_at[oi];
            if[deref[bitcast[G_ustate +% mid *% 8, rawptr], i64] == 0 && unit_ready[mid] == 1] {
                mut p: i64 = 0;
                if[G_uprio != 0] {
                    set p = deref[bitcast[G_uprio +% mid *% 8, rawptr], i64];
                };
                if[p > bp] {
                    set best = mid;
                    set bp   = p;
                };
            };
        };
        return best;
    };
}

// wait for any child -> the module it compiled, or -1
/*
 * module mid's child was killed (SIGKILL: the OOM killer, in a container
 * whose memory the running children shared) -> 1 when it goes back to
 * waiting, to be compiled again when fewer run (at most 4 times)
 */
mut G_uoom: i64 = 0;

func unit_oom_retry[mid: i64] return[i64] {
    @unsafe {
        if[G_uoom == 0] {
            set G_uoom = fe_alloc[(use_mod_count[] +% 1) *% 8];
        };
        expr k = deref[bitcast[G_uoom +% mid *% 8, rawptr], i64];
        if[k >= 4] {
            return 0;
        };
        set deref[bitcast[G_uoom +% mid *% 8, rawptr], i64]   = k +% 1;
        set deref[bitcast[G_upids +% mid *% 8, rawptr], i64]  = 0;
        set deref[bitcast[G_ustate +% mid *% 8, rawptr], i64] = 0;
        return 1;
    };
}

// wait for any child, the footer ticking meanwhile (driver/progress)
func unit_wait_ticking[] return[i64] {
    if[pr_live[] == 0] {
        return drv_wait[0 -% 1];
    };
    limit {
        expr p = drv_poll[];
        if[p != 0] {
            return p;
        };
        pr_draw[0];
        pr_poll[0 -% 1, 50];
    };
    return 0 -% 1;
}

export func unit_wait_any[] return[i64] {
    @unsafe {
        expr p    = unit_wait_ticking[];
        set G_urc = drv_wstatus[];
        if[p <= 0] {
            return 0 -% 1;
        };
        mut mid: i64 = 0 -% 1;
        mut i: i64   = 0;
        limit[i < use_mod_count[]][i +%= 1] {
            if[deref[bitcast[G_upids +% i *% 8, rawptr], i64] == p] {
                set mid = i;
            };
        };
        return mid;
    };
}

/*
 * compile every module of the program: those whose imports are done run
 * at the same time, up to -j (book 28.3.1). withroot=0 leaves the root to
 * the caller (it carries the entry and the link); withroot=1 compiles it
 * like the others (a library, book 24.5) -> 0, or a failure code
 */
export func unit_build_all[cache: i64, withroot: i64] return[i64] {
    @unsafe {
        expr n        = use_mod_count[];
        mut jobs: i64 = drv_jobs[];
        if[jobs < 1] {
            set jobs = unit_default_jobs[];
        };
        if[drv_getenv["SIGMA_MEMCG"] != 0] {
            // under a CI memory limit the parallel jobs are the tests above
            // this compile (sigc test): its modules go one at a time
            set jobs = 1;
        };
        if[jobs < 1] {
            set jobs = 1;
        };
        if[jobs > n] {
            set jobs = n;
        };
        set G_upidtxt = int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]];
        fhash_open[cat2[cstr_at[cache], "fhash"]];
        mut left: i64 = 0;
        mut i: i64    = 0;
        limit[i <= n][i +%= 1] {
            set deref[bitcast[G_ustate +% i *% 8, rawptr], i64] = 0;
        };
        set i = 0;
        limit[i < n][i +%= 1] {
            if[use_mod_is_header[i] == 1 || deref[bitcast[G_ulibobj +% i *% 8, rawptr], i64] != 0 || unit_of[i] != i] {
                // (a package member compiles inside its package's unit)
                // a header's declarations are not tracked; a library's modules
                // are already compiled
                set deref[bitcast[G_ustate +% i *% 8, rawptr], i64] = 2;
            } elif[i != 0 || withroot == 1] {
                set left += 1;
            } else {
                set deref[bitcast[G_ustate +% i *% 8, rawptr], i64] = 2;
            };
        };
        unit_priorities[];
        mut running: i64 = 0;
        mut fail: i64    = 0;
        // the footer: these modules, and the root after them
        pr_total[left +% 1 -% withroot];
        pr_phase[cat2["sema · sigIL → ", drv_target_name[]]];
        limit[left > 0 && fail == 0] {
            mut mm: i64 = unit_next_ready[];
            // and only while the memory left can hold one more (driver)
            limit[mm >= 0 && running < jobs && fail == 0 && drv_mem_admit[running] == 1] {
                set fail = unit_start[mm, 0, cache];
                if[fail == 0] {
                    if[deref[bitcast[G_ustate +% mm *% 8, rawptr], i64] == 2] {
                        set left -= 1;
                        pr_step[]; // a cache hit
                    } else {
                        set running += 1;
                        pr_start[pr_mod_name[cstr_at[deref[bitcast[G_ucanons +% mm *% 8, rawptr], i64]]]];
                    };
                };
                set mm = unit_next_ready[];
            };
            if[fail == 0 && left > 0] {
                if[running == 0] {
                    // every module left waits for one that is not being built
                    zork_reason["order-stuck"];
                    zork_report[PH_DRIVER, "D049", "The import graph could not be ordered", 0 -% 1, 0];
                    set fail = 1;
                } else {
                    expr mid = unit_wait_any[];
                    if[mid < 0] {
                        set fail = 1;
                    } elif[G_urc == 137 && drv_getenv["SIGMA_MEMCG"] != 0 && unit_oom_retry[mid] == 1] {
                        // the OOM killer took it (the memory is shared with
                        // other jobs): again later, after a pause
                        set running -= 1;
                        drv_backoff[1];
                    } else {
                        pr_stop[pr_mod_name[cstr_at[deref[bitcast[G_ucanons +% mid *% 8, rawptr], i64]]]];
                        set fail = unit_reap[mid, G_urc, 0, cache];
                        set running -= 1;
                        set left -= 1;
                        pr_step[];
                    };
                };
            };
        };
        // a failure leaves the other children to be collected, never zombies
        limit[running > 0] {
            expr mid = unit_wait_any[];
            set running -= 1;
        };
        fhash_save[];
        return fail;
    };
}

/*
 * unit_program(root directory, output, program directory) -> exit code:
 * every module of the loaded program, then the root and the link (book
 * 18.12)
 * a program build as one transaction: leased while it runs, its
 * generation committed only when the link succeeded
 */
export func unit_program[rootdir: i64, outbase: i64, progdir: i64] return[i64] {
    mut rc: i64 = unit_program_build[rootdir, outbase, progdir];
    if[rc == 0 && unit_gen_commit[unit_cache_dir[rootdir], outbase] != 0] {
        zork_reason["cache-write"];
        zork_report[PH_DRIVER, "D041", "Failed to commit the build generation", 0 -% 1, 0];
        set rc = 1;
    };
    unit_lease_end[];
    return rc;
}

func unit_program_build[rootdir: i64, outbase: i64, progdir: i64] return[i64] {
    @unsafe {
        set G_uprogdir = progdir;
        if[byte_of[progdir] == 0] {
            set G_uprogdir = cstr_addr["./"];
        };
        set G_uoutbase = outbase;
        set G_usmall   = drv_small_image[];
        if[G_usmall == 1] {
            // the module compiles are child sigc processes: they get the
            // choice as an option, which is also part of every key
            unit_forward["--small-image"];
        };
        expr cache = unit_setup[rootdir];
        expr rc    = unit_build_all[cache, 0];
        if[rc != 0] {
            return rc;
        };
        // the root: its object holds the entry, the runtime and the inits
        mut rrc: i64    = 0;
        mut rtries: i64 = 0;
        pr_phase[cat2["root · sigIL → ", drv_target_name[]]];
        limit {
            set rrc = unit_start[0, 1, cache];
            if[rrc == 0 && deref[bitcast[G_ustate, rawptr], i64] == 1] {
                pr_start["main"];
                unit_wait_ticking[];
                if[drv_wstatus[] == 137 && rtries < 4 && drv_getenv["SIGMA_MEMCG"] != 0] {
                    // the OOM killer took the root's compile: again after a pause
                    set rtries +%= 1;
                    set deref[bitcast[G_upids, rawptr], i64]  = 0;
                    set deref[bitcast[G_ustate, rawptr], i64] = 0;
                    drv_backoff[rtries];
                    continue;
                };
                set rrc = unit_reap[0, drv_wstatus[], 1, cache];
            };
            break;
        };
        pr_stop["main"];
        pr_step[];
        if[rrc != 0] {
            return rrc;
        };
        pr_start["link"];
        pr_phase["sigld"];
        // the root's object goes first, the others in import order
        expr objs    = vec_new[];
        expr seenobj = smap_new[];
        vec_push[objs, cstr_at[deref[bitcast[G_uobjs, rawptr], i64]]];
        mut oi: i64 = 0;
        limit[oi < use_ntopo[]][oi +%= 1] {
            expr mid = use_topo_at[oi];
            expr ob  = deref[bitcast[G_uobjs +% mid *% 8, rawptr], i64];
            if[mid != 0 && use_mod_is_header[mid] == 0 && ob != 0 && smap_get[seenobj, ob] == 0] {
                // a unit of several modules has one object
                smap_put[seenobj, ob, 1];
                vec_push[objs, cstr_at[ob]];
            };
        };
        expr rbase: cstr = cstr_at[deref[bitcast[G_uobjs, rawptr], i64]];
        expr rsig        = read_file[cstr_addr[cat2[cstr_at[fe_cstr_of[cstr_addr[rbase], cstr_len[rbase] -% 2]], ".sigil"]]];
        expr lrc         = unit_link[objs, rsig, outbase, G_ulibc];
        if[lrc != 0 && G_usmall == 1] {
            // the link context's prediction did not hold (the image grew past
            // adr's reach): build again without it
            drv_set_link_ctx_off[];
            expr kept   = vec_new[];
            mut fi: i64 = 0;
            limit[fi < vec_len[G_ufwd]][fi +%= 1] {
                if[cstr_eq[vec_at[G_ufwd, fi], "--small-image"] == 0] {
                    vec_push[kept, cstr_at[vec_at[G_ufwd, fi]]];
                };
            };
            set G_ufwd = kept;
            return unit_program_build[rootdir, outbase, progdir];
        };
        return lrc;
    };
}

// a library target (book 24.5): every module compiled on its own, no root
// and no link; the artifact is the manifest <outbase>.lib
export func unit_library[rootdir: i64, outbase: i64, progdir: i64] return[i64] {
    mut rc: i64 = unit_library_build[rootdir, outbase, progdir];
    if[rc == 0 && unit_gen_commit[unit_cache_dir[rootdir], outbase] != 0] {
        zork_reason["cache-write"];
        zork_report[PH_DRIVER, "D041", "Failed to commit the build generation", 0 -% 1, 0];
        set rc = 1;
    };
    unit_lease_end[];
    return rc;
}

func unit_library_build[rootdir: i64, outbase: i64, progdir: i64] return[i64] {
    @unsafe {
        set G_uprogdir = progdir;
        if[byte_of[progdir] == 0] {
            set G_uprogdir = cstr_addr["./"];
        };
        expr cache = unit_setup[rootdir];
        expr rc    = unit_build_all[cache, 1];
        if[rc != 0] {
            return rc;
        };
        expr b = buf_new[4096];
        buf_cstr[b, "# sigma-lib "];
        buf_cstr[b, drv_target_name[]];
        if[byte_of[cstr_addr[drv_opt_flag[]]] != 0] {
            buf_byte[b, 32];
            buf_cstr[b, drv_opt_flag[]];
        };
        buf_byte[b, 10];
        mut oi: i64 = 0;
        limit[oi < use_ntopo[]][oi +%= 1] {
            expr mid = use_topo_at[oi];
            if[use_mod_is_header[mid] == 0 && deref[bitcast[G_ulibobj +% mid *% 8, rawptr], i64] == 0 && unit_of[mid] == mid] {
                expr fbase: cstr = cstr_at[unit_file[
                    cache,
                    deref[bitcast[G_ucanons +% mid *% 8, rawptr], i64],
                    deref[bitcast[G_ukeyv +% mid *% 8, rawptr], i64],
                    "",
                ]];
                // every module of the unit: an importer may reach any of them
                expr lms    = unit_mods[mid];
                mut li: i64 = 0;
                limit[li < vec_len[lms]][li +%= 1] {
                    expr lm = vec_at[lms, li];
                    buf_cstr[b, cstr_at[deref[bitcast[G_ucanons +% lm *% 8, rawptr], i64]]];
                    buf_byte[b, 9];
                    buf_cstr[b, path_abs[use_mod_path[lm]]];
                    if[types_is_aggregate[lm] == 1] {
                        buf_byte[b, 47];
                    };
                    buf_byte[b, 9];
                    buf_cstr[b, path_abs[cat2[fbase, ".sigi"]]];
                    buf_byte[b, 9];
                    buf_cstr[b, path_abs[cstr_at[deref[bitcast[G_uobjs +% mid *% 8, rawptr], i64]]]];
                    buf_byte[b, 10];
                };
            };
        };
        expr mp = cat2[cstr_at[outbase], ".lib"];
        mkdir_parents[cstr_addr[mp]];
        if[unit_write[cstr_addr[mp], b] != 0] {
            zork_reason["output-write"];
            zork_what[mp];
            zork_report[PH_DRIVER, "D041", cat2["Failed to write ", mp], 0 -% 1, 0];
            return 1;
        };
        drv_kind["lib"];
        return 0;
    };
}

// D054: the child compiling module mid was killed by signal sig
export func unit_report_crash[mid: i64, sig: i64, mapf: i64] {
    @unsafe {
        expr b = buf_new[256];
        buf_cstr[b, "The compiler crashed while compiling module "];
        buf_cstr[b, use_mod_path[mid]];
        if[sig == 0] {
            buf_cstr[b, " (a null pointer dereference"];
        } else {
            buf_cstr[b, " (killed by signal "];
            buf_int[b, sig];
        };
        if[sig == 11] {
            buf_cstr[b, ", SIGSEGV"];
        } elif[sig == 6] {
            buf_cstr[b, ", SIGABRT"];
        } elif[sig == 7] {
            buf_cstr[b, ", SIGBUS"];
        };
        buf_cstr[b, "): an internal error, not a problem in the program"];
        expr cmd: cstr = cstr_at[deref[bitcast[G_ucmds +% mid *% 8, rawptr], i64]];
        if[cmd != null] {
            expr w = buf_new[256];
            buf_cstr[w, "The module map "];
            buf_cstr[w, cstr_at[mapf]];
            buf_cstr[w, " is kept; the crash reproduces with: gdb --args "];
            buf_cstr[w, cmd];
            zork_fix[cstr_at[buf_cstr_copy[w]]];
        };
        zork_ref["24.5"];
        zork_report[PH_DRIVER, "D054", cstr_at[buf_cstr_copy[b]], 0 -% 1, 0];
    };
}

// does buffer b contain text t?
export func buf_has[b: i64, t_text: cstr] return[i64] {
    expr t: cstr = t_text;
    expr n       = buf_len[b];
    expr m       = cstr_len[t];
    mut i: i64   = 0;
    limit[i +% m <= n][i +%= 1] {
        if[mem_eq[buf_data[b] +% i, m, t, m] == 1] {
            return 1;
        };
    };
    return 0;
}
