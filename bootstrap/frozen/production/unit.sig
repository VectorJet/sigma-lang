// compiler/production/unit.sig — separate compilation (book 18.12).
//
// `sigc prog.sig` loads the program's modules (parsing only), then
// compiles each one on its own, after the modules it imports, by running
// itself with --unit: a module is compiled against the interfaces (.sigi) of the
// modules it imports, never their source, and leaves its interface, its
// sigIL and its object in the module cache. Each module has a key, a
// SHA-256 over its source, the interface hashes of its direct imports,
// the compiler's identity, the target and the options; a module whose key
// is unchanged is not compiled again. The root module is compiled the
// same way (with the runtime and the entry), and the objects are linked.
// Modules whose imports are all compiled run at the same time, up to -j
// (the host's CPU count by default); the link order does not depend on it.
//
// A build target with no main is a library: its modules are compiled the
// same way, there is no root and no link, and its artifact is a manifest,
// <output>.lib, one "canonical name <TAB> source <TAB> interface <TAB>
// object" line per module. A target that depends on it is given --lib
// <that manifest>: those modules come from it (its interfaces are read and
// its objects linked), never from their source.
//
// Cache files, in .sigma-cache/mod/<arch>/ beside the project root
// (SIGMA_CACHE overrides):
//   <module>.<K0>.in     the files the last compile read (its sigc --deps)
//   <module>.<K>.sigi / .sigil / .s / .o, with K = K0 + those files' contents
// A module map file tells a --unit compile where each module's interface
// is: one "canonical name <TAB> source path <TAB> interface <TAB> object"
// line per module (the object is "-" for a module compiled here).

declare op[unit_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

expr[G_umap] = 0;       // vec of [canonical name, source, interface, object]
expr[G_ucanon] = 0;     // --unit: this module's canonical name
expr[G_uroot] = 0;      // --unit-root: this module is the program's root
expr[G_ucache] = 0;     // --unit-cache: the module cache directory
expr[G_ukey] = 0;       // --unit-key: K0
expr[G_ufwd] = 0;       // the options every --unit compile is given
expr[G_ulibc] = 0;      // some module calls C: the root links libc

// ── the module map ──────────────────────────────────────────────────────

declare func[umap_add(canon[ptr], src[ptr], iface[ptr], obj[ptr])] return[void] {
    if[G_umap == 0] {
        op set[G_umap] = vec_new[];
    };
    expr[e] = fe_alloc[32];
    op set[qword[e]] = canon;
    op set[qword[e + 8]] = src;
    op set[qword[e + 16]] = iface;
    op set[qword[e + 24]] = obj;
    eval vec_push[G_umap, e];
}

declare func[umap_text()] return[ptr] {
    expr[b] = buf_new[1024];
    if[G_umap == 0] {
        return b;
    };
    mut expr[i] = 0;
    limit[][i < vec_len[G_umap]][i += 1] {
        expr[e] = vec_at[G_umap, i];
        eval buf_cstr[b, qword[e]];
        eval buf_byte[b, 9];
        eval buf_cstr[b, qword[e + 8]];
        eval buf_byte[b, 9];
        eval buf_cstr[b, qword[e + 16]];
        eval buf_byte[b, 9];
        if[qword[e + 24] != 0] {
            eval buf_cstr[b, qword[e + 24]];
        } else {
            eval buf_byte[b, 45];
        };
        eval buf_byte[b, 10];
    };
    return b;
}

// read a module map file (--unit-map)
declare func[umap_load(path[ptr])] return[int] {
    expr[src] = read_file[path];
    if[src == 0] {
        return 0 - 1;
    };
    expr[p] = buf_data[src];
    expr[n] = buf_len[src];
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        // up to four tab-separated fields; the last is the object, or "-"
        mut expr[t1] = i;
        limit[][t1 < j && deref[p + t1] != 9][t1 += 1] { };
        mut expr[t2] = t1 + 1;
        limit[][t2 < j && deref[p + t2] != 9][t2 += 1] { };
        mut expr[t3] = t2 + 1;
        limit[][t3 < j && deref[p + t3] != 9][t3 += 1] { };
        if[t2 < j] {
            mut expr[ob] = 0;
            if[t3 < j && deref[p + t3 + 1] != 45] {
                op set[ob] = fe_cstr_of[p + t3 + 1, j - t3 - 1];
            };
            eval umap_add[fe_cstr_of[p + i, t1 - i], fe_cstr_of[p + t1 + 1, t2 - t1 - 1], fe_cstr_of[p + t2 + 1, t3 - t2 - 1], ob];
        };
        op set[i] = j + 1;
    };
    return 0;
}

// the entry for a module's source path (absolute), or 0
declare func[umap_by_path(abs[ptr])] return[ptr] {
    if[G_umap == 0] {
        return 0;
    };
    mut expr[i] = 0;
    limit[][i < vec_len[G_umap]][i += 1] {
        expr[e] = vec_at[G_umap, i];
        if[cstr_eq[qword[e + 8], abs] == 1] {
            return e;
        };
    };
    return 0;
}

// the entry for a source path that a dependency's library built (one with
// an object), or 0 (book 24.5)
declare func[umap_by_libpath(abs[ptr])] return[ptr] {
    if[G_umap == 0] {
        return 0;
    };
    mut expr[i] = 0;
    limit[][i < vec_len[G_umap]][i += 1] {
        expr[e] = vec_at[G_umap, i];
        if[qword[e + 24] != 0 && cstr_eq[qword[e + 8], abs] == 1] {
            return e;
        };
    };
    return 0;
}

// the entry for a canonical name, or 0
declare func[umap_by_canon(canon[ptr])] return[ptr] {
    if[G_umap == 0] {
        return 0;
    };
    mut expr[i] = 0;
    limit[][i < vec_len[G_umap]][i += 1] {
        expr[e] = vec_at[G_umap, i];
        if[cstr_eq[qword[e], canon] == 1] {
            return e;
        };
    };
    return 0;
}

// ── options ─────────────────────────────────────────────────────────────

declare func[unit_set(which[int], v[ptr])] return[void] {
    if[which == 1] { op set[G_ucanon] = v; };
    if[which == 2] { op set[G_uroot] = 1; };
    if[which == 3] { op set[G_ucache] = v; };
    if[which == 4] { op set[G_ukey] = v; };
    if[which == 5] {
        if[umap_load[v] != 0] {
            eval diag_report[PH_DRIVER, "D041", cat2["Failed to load the module map ", v], 0 - 1, 0];
        };
    };
}

// 0: not a --unit compile; 1 a module; 2 the root
declare func[unit_mode()] return[int] {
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
declare func[unit_tmp_base()] return[ptr] {
    return unit_file[G_ucache, G_ucanon, G_ukey, ".tmp"];
}

declare func[unit_canon()] return[ptr] {
    return G_ucanon;
}

// an option the --unit compiles are given too
declare func[unit_forward(a[ptr])] return[void] {
    if[G_ufwd == 0] {
        op set[G_ufwd] = vec_new[];
    };
    eval vec_push[G_ufwd, a];
}

// ── canonical names (book 18.6) ─────────────────────────────────────────

// a module's canonical name: its path below its root, '/' as '.', without
// .sig; characters that are not identifier characters become '_'
declare func[unit_canon_of(abs[ptr], rootdir[ptr], libdirs[ptr], nlib[int])] return[ptr] {
    mut expr[fbase] = 0;
    mut expr[li] = 0;
    limit[][li < nlib && fbase == 0][li += 1] {
        expr[ld] = path_abs[qword[libdirs + li * 8]];
        if[under_dir[abs, ld] == 1] {
            op set[fbase] = ld;
        };
    };
    if[fbase == 0 && under_dir[abs, rootdir] == 1] {
        op set[fbase] = rootdir;
    };
    mut expr[rel] = abs;
    if[fbase != 0] {
        mut expr[bl] = cstr_len[fbase];
        if[bl > 0 && deref[fbase + bl - 1] != 47] {
            op set[bl] += 1;
        };
        op set[rel] = abs + bl;
    } else {
        // outside every root: the file name alone
        mut expr[st] = cstr_len[abs];
        limit[][st > 0 && deref[abs + st - 1] != 47][st -= 1] { };
        op set[rel] = abs + st;
    };
    expr[b] = buf_new[64];
    mut expr[n] = cstr_len[rel];
    if[n > 4 && deref[rel + n - 4] == 46] {
        op set[n] = n - 4;
    };
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[c] = deref[rel + i];
        if[c == 47] {
            eval buf_byte[b, 46];
        } elif[(c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95] {
            if[c >= 48 && c <= 57 && (i == 0 || deref[rel + i - 1] == 47)] {
                eval buf_byte[b, 95];
            };
            eval buf_byte[b, c];
        } else {
            eval buf_byte[b, 95];
        };
    };
    return buf_cstr_copy[b];
}

// is path inside directory dir?
declare func[under_dir(path[ptr], dir[ptr])] return[int] {
    if[dir == 0] {
        return 0;
    };
    mut expr[dl] = cstr_len[dir];
    limit[][dl > 1 && deref[dir + dl - 1] == 47][dl -= 1] { };
    if[cstr_len[path] <= dl || mem_eq[path, dl, dir, dl] == 0] {
        return 0;
    };
    if[deref[path + dl] != 47] {
        return 0;
    };
    return 1;
}

// ── keys ────────────────────────────────────────────────────────────────

// the compiler's identity and the options, for every key
declare func[unit_config()] return[ptr] {
    expr[b] = buf_new[256];
    eval buf_cstr[b, "sigma-unit-1\n"];
    eval buf_cstr[b, drv_tools_id[]];
    eval buf_byte[b, 10];
    eval buf_cstr[b, drv_target_name[]];
    eval buf_byte[b, 32];
    eval buf_cstr[b, drv_opt_flag[]];
    eval buf_byte[b, 10];
    if[G_ufwd != 0] {
        mut expr[i] = 0;
        limit[][i < vec_len[G_ufwd]][i += 1] {
            eval buf_cstr[b, vec_at[G_ufwd, i]];
            eval buf_byte[b, 31];
        };
    };
    eval buf_byte[b, 10];
    return buf_cstr_copy[b];
}

// K from K0 and the inputs file of the last compile: 0 when there is none
// yet, or when a C input makes the module uncacheable
declare func[unit_full_key(k0[ptr], inf[ptr])] return[ptr] {
    expr[t] = read_file[inf];
    if[t == 0] {
        return 0;
    };
    expr[b] = buf_new[256];
    eval buf_cstr[b, k0];
    expr[p] = buf_data[t];
    expr[n] = buf_len[t];
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        if[j > i] {
            expr[f] = fe_cstr_of[p + i, j - i];
            if[cstr_eq[f, "!nocache"] == 1] {
                return 0;
            };
            eval buf_cstr[b, f];
            eval buf_byte[b, 10];
            expr[fc] = read_file[f];
            if[fc == 0] {
                eval buf_cstr[b, "-missing-"];
            } else {
                eval buf_cstr[b, sha_buf[fc]];
            };
            eval buf_byte[b, 10];
        };
        op set[i] = j + 1;
    };
    return sha_buf[b];
}

// the cache path of one of a module's files
declare func[unit_file(cache[ptr], canon[ptr], key[ptr], ext[ptr])] return[ptr] {
    expr[b] = buf_new[128];
    eval buf_cstr[b, cache];
    eval buf_cstr[b, canon];
    eval buf_byte[b, 46];
    eval buf_cstr[b, key];
    eval buf_cstr[b, ext];
    return buf_cstr_copy[b];
}

// K, or for an uncacheable module a name of its own that is rebuilt
declare func[unit_key_or_nc(k0[ptr], inf[ptr])] return[ptr] {
    expr[k] = unit_full_key[k0, inf];
    if[k == 0] {
        return cat2[k0, "-nc"];
    };
    return k;
}

// write path atomically: a temporary beside it, then rename
declare func[unit_write(path[ptr], b[ptr])] return[int] {
    expr[tmp] = cat3[path, ".tmp", int_text[fe_syscall[39, 0, 0, 0, 0, 0]]];
    if[write_file[tmp, b] != 0] {
        return 0 - 1;
    };
    if[fe_syscall[82, tmp, path, 0, 0, 0] != 0] {
        return 0 - 1;
    };
    return 0;
}

// ── a --unit compile's outputs ──────────────────────────────────────────

// after sema and gen: the inputs file, then the interface, the sigIL and
// the object under K (book 18.12.2)
declare func[unit_child_finish(out[ptr], prog[ptr])] return[int] {
    expr[inf] = unit_file[G_ucache, G_ucanon, G_ukey, ".in"];
    if[write_deps[inf] != 0] {
        eval diag_report[PH_DRIVER, "D041", cat2["Failed to write ", inf], 0 - 1, 0];
        return 1;
    };
    expr[k] = unit_key_or_nc[G_ukey, inf];
    expr[fbase] = unit_file[G_ucache, G_ucanon, k, ""];
    expr[sigf] = cat2[fbase, ".sigil"];
    if[unit_write[sigf, out] != 0] {
        eval diag_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 - 1, 0];
        return 1;
    };
    expr[p] = buf_data[out];
    if[buf_len[out] > 19 && mem_eq[p, 19, "# sigma-link: libc\n", 19] == 1] {
        eval write_text[cat2[fbase, ".libc"], "libc\n"];
    };
    if[G_uroot == 0] {
        if[unit_write[cat2[fbase, ".sigi"], iface_write[prog]] != 0] {
            eval diag_report[PH_CODEGEN, "C041", "Failed to write the module interface", 0 - 1, 0];
            return 1;
        };
    };
    return unit_assemble[out, sigf, fbase, G_uroot];
}

// ── the program: every module, then the link ────────────────────────────

// the module cache: SIGMA_CACHE, else .sigma-cache/mod/<arch>/ in the
// project root (the root module's SIGMA.toml directory, or its directory)
declare func[unit_cache_dir(rootdir[ptr])] return[ptr] {
    mut expr[c] = drv_getenv["SIGMA_CACHE"];
    expr[b] = buf_new[128];
    if[c != 0 && deref[c] != 0] {
        eval buf_cstr[b, c];
        if[deref[c + cstr_len[c] - 1] != 47] {
            eval buf_byte[b, 47];
        };
    } else {
        eval buf_cstr[b, rootdir];
        if[cstr_len[rootdir] > 0 && deref[rootdir + cstr_len[rootdir] - 1] != 47] {
            eval buf_byte[b, 47];
        };
        eval buf_cstr[b, ".sigma-cache/mod/"];
    };
    eval buf_cstr[b, drv_target_name[]];
    eval buf_byte[b, 47];
    return buf_cstr_copy[b];
}


expr[G_uprogdir] = 0;   // the root module's directory, for the --unit compiles

// one build's per-module state, indexed by module id
expr[G_ucanons] = 0;    // canonical name
expr[G_uihash] = 0;     // its interface's hash (SHA-256 of the .sigi)
expr[G_uobjs] = 0;      // its object file
expr[G_uk0] = 0;        // the key its child was given
expr[G_ukeyv] = 0;      // the key its outputs live under
expr[G_upids] = 0;      // its child, while one runs
expr[G_umapfs] = 0;     // the map file its child was given
expr[G_ulogfs] = 0;     // its child's log
expr[G_ustate] = 0;     // 0 pending, 1 running, 2 done
expr[G_ulibobj] = 0;    // a dependency library's object for it
expr[G_uiface] = 0;     // ... and its interface
expr[G_udeplibs] = 0;   // --lib: the manifests of the libraries depended on
expr[G_upidtxt] = 0;    // this process's pid, for unique child file names
expr[G_urc] = 0;        // the status of the last child reaped

// a module that comes from a dependency's manifest (book 24.5): its
// canonical name, its interface and its object, all already built
declare func[unit_set_lib(mid[int], canon[ptr], obj[ptr], iface[ptr])] return[void] {
    if[G_ucanons == 0] {
        op set[G_ucanons] = fe_alloc[8192];
        op set[G_ulibobj] = fe_alloc[8192];
        op set[G_uiface] = fe_alloc[8192];
    };
    op set[qword[G_ucanons + mid * 8]] = canon;
    op set[qword[G_ulibobj + mid * 8]] = obj;
    op set[qword[G_uiface + mid * 8]] = iface;
}

// --lib <manifest>
declare func[unit_add_deplib(p[ptr])] return[void] {
    if[G_udeplibs == 0] {
        op set[G_udeplibs] = vec_new[];
    };
    eval vec_push[G_udeplibs, p];
}

// merge the libraries' manifests into the module map: their modules are
// found by source path (like our own) and by canonical name (so that the
// source need not exist), and are never compiled here (book 24.5)
// -> 0, or 1 after reporting
declare func[unit_load_deplibs()] return[int] {
    if[G_udeplibs == 0] {
        return 0;
    };
    mut expr[i] = 0;
    limit[][i < vec_len[G_udeplibs]][i += 1] {
        expr[p] = vec_at[G_udeplibs, i];
        expr[b] = read_file[p];
        if[b == 0] {
            eval diag_report[PH_DRIVER, "D041", cat2["Failed to load the library manifest ", p], 0 - 1, 0];
            return 1;
        };
        expr[d] = buf_data[b];
        expr[n] = buf_len[b];
        mut expr[k] = 0;
        limit[][k < n][] {
            mut expr[e] = k;
            limit[][e < n && deref[d + e] != 10][e += 1] { };
            // the first line names the target it was built for
            if[e > k && deref[d + k] == 35] {
                if[e - k > 12 && mem_eq[d + k, 12, "# sigma-lib ", 12] == 1] {
                    mut expr[a2] = k + 12;
                    limit[][a2 < e && deref[d + a2] != 32][a2 += 1] { };
                    if[cstr_eq[fe_cstr_of[d + k + 12, a2 - k - 12], drv_target_name[]] == 0] {
                        eval diag_report[PH_DRIVER, "D041", cat3["The library manifest ", p, " was built for another target"], 0 - 1, 0];
                        return 1;
                    };
                };
            } elif[e > k] {
                mut expr[t1] = k;
                limit[][t1 < e && deref[d + t1] != 9][t1 += 1] { };
                mut expr[t2] = t1 + 1;
                limit[][t2 < e && deref[d + t2] != 9][t2 += 1] { };
                mut expr[t3] = t2 + 1;
                limit[][t3 < e && deref[d + t3] != 9][t3 += 1] { };
                if[t3 < e] {
                    eval umap_add[fe_cstr_of[d + k, t1 - k], fe_cstr_of[d + t1 + 1, t2 - t1 - 1], fe_cstr_of[d + t2 + 1, t3 - t2 - 1], fe_cstr_of[d + t3 + 1, e - t3 - 1]];
                };
            };
            op set[k] = e + 1;
        };
    };
    return 0;
}

// the per-module arrays, and the canonical names: a module's path below
// its library or root directory; a dependency's module gets its
// interface's hash, since it is not compiled again -> the cache directory
declare func[unit_setup(rootdir[ptr])] return[ptr] {
    expr[cache] = unit_cache_dir[rootdir];
    eval mkdir_parents[cat2[cache, "x"]];
    expr[n] = main_mod_count[] + 1;
    if[G_ucanons == 0] {
        op set[G_ucanons] = fe_alloc[n * 8];
        op set[G_ulibobj] = fe_alloc[n * 8];
        op set[G_uiface] = fe_alloc[n * 8];
    };
    op set[G_uihash] = fe_alloc[n * 8];
    op set[G_uobjs] = fe_alloc[n * 8];
    op set[G_uk0] = fe_alloc[n * 8];
    op set[G_ukeyv] = fe_alloc[n * 8];
    op set[G_upids] = fe_alloc[n * 8];
    op set[G_umapfs] = fe_alloc[n * 8];
    op set[G_ulogfs] = fe_alloc[n * 8];
    op set[G_ustate] = fe_alloc[n * 8];
    mut expr[i] = 0;
    limit[][i < main_mod_count[]][i += 1] {
        if[qword[G_ulibobj + i * 8] != 0] {
            // a dependency library's module: already compiled (book 24.5)
            expr[ift] = read_file[qword[G_uiface + i * 8]];
            if[ift == 0] {
                eval diag_report[PH_DRIVER, "D041", cat2["Failed to load the module interface ", qword[G_uiface + i * 8]], 0 - 1, 0];
                return cache;
            };
            op set[qword[G_uihash + i * 8]] = sha_buf[ift];
            op set[qword[G_uobjs + i * 8]] = qword[G_ulibobj + i * 8];
        } elif[main_mod_is_header[i] == 0 && qword[G_ucanons + i * 8] == 0] {
            mut expr[c] = unit_canon_of[path_abs[main_mod_path[i]], rootdir, main_libdirs[], main_nlib[]];
            // two files with one canonical name: the later one is renamed
            mut expr[j] = 0;
            limit[][j < i][j += 1] {
                if[qword[G_ucanons + j * 8] != 0 && cstr_eq[qword[G_ucanons + j * 8], c] == 1] {
                    op set[c] = cat3[c, "_m", int_text[i]];
                };
            };
            op set[qword[G_ucanons + i * 8]] = c;
        };
    };
    return cache;
}

// start compiling a module unless its key is unchanged: 0, or a failure
// code; an unchanged module is recorded at once and its state is 2, a
// compiled one's state is 1 while its child runs (book 18.12.2)
declare func[unit_start(mid[int], isroot[int], cache[ptr])] return[int] {
    expr[path] = main_mod_path[mid];
    expr[canon] = qword[G_ucanons + mid * 8];
    expr[src] = read_file[path];
    if[src == 0] {
        eval diag_report[PH_DRIVER, "D041", cat2["Failed to load the file ", path], 0 - 1, 0];
        return 1;
    };
    expr[kb] = buf_new[512];
    eval buf_cstr[kb, unit_config[]];
    eval buf_cstr[kb, canon];
    if[isroot == 1] {
        eval buf_cstr[kb, " root"];
        if[G_ulibc == 1] {
            eval buf_cstr[kb, " libc"];
        };
    };
    eval buf_byte[kb, 10];
    eval buf_cstr[kb, sha_buf[src]];
    eval buf_byte[kb, 10];
    // the interfaces it imports (header modules are never cached)
    mut expr[nc] = 0;
    mut expr[it] = qword[sema_module_prog[mid] + NA];
    limit[][it != 0][] {
        if[qword[it] == N_USE] {
            if[(qword[it + NFLAGS] & F_FOREIGN) != 0] {
                op set[nc] = 1;
            } elif[qword[it + NE] != 0] {
                expr[dep] = qword[it + NE] - 1;
                eval buf_cstr[kb, qword[G_ucanons + dep * 8]];
                eval buf_byte[kb, 32];
                eval buf_cstr[kb, qword[G_uihash + dep * 8]];
                eval buf_byte[kb, 10];
            };
        };
        op set[it] = qword[it + NNEXT];
    };
    if[isroot == 1 && G_ulibc == 1] {
        eval unit_forward["--libc"];
    };
    mut expr[k0] = sha_buf[kb];
    if[nc == 1] {
        // a C header's declarations are not tracked: always compiled
        op set[k0] = cat2[k0, "h"];
    };
    op set[qword[G_uk0 + mid * 8]] = k0;
    expr[inf] = unit_file[cache, canon, k0, ".in"];
    mut expr[k] = unit_full_key[k0, inf];
    if[nc == 1 || drv_force[] == 1] {
        op set[k] = 0;
    };
    mut expr[hit] = 0;
    if[k != 0 && path_exists[unit_file[cache, canon, k, ".o"]] == 1] {
        op set[hit] = 1;
        if[isroot == 0 && path_exists[unit_file[cache, canon, k, ".sigi"]] == 0] {
            op set[hit] = 0;
        };
    };
    if[drv_verbose[] == 1] {
        // printed in build order, whatever the timing of the children
        eval err_cstr["sigc: "];
        eval err_cstr[canon];
        if[hit == 1] {
            eval err_cstr[" hit\n"];
        } else {
            eval err_cstr[" miss\n"];
        };
    };
    if[hit == 1] {
        op set[qword[G_ukeyv + mid * 8]] = k;
        expr[old] = read_file[unit_file[cache, canon, k, ".log"]];
        if[old != 0 && buf_len[old] > 0] {
            eval err_cstr[buf_data[old]];
        };
        op set[qword[G_ustate + mid * 8]] = 2;
        return unit_record[mid, isroot, cache];
    };
    // its own map and log, so that several modules can compile at once
    expr[mapf] = cat3[cache, "map.", cat3[G_upidtxt, ".", canon]];
    if[write_file[mapf, umap_text[]] != 0] {
        eval diag_report[PH_DRIVER, "D041", cat2["Failed to write ", mapf], 0 - 1, 0];
        return 1;
    };
    expr[av] = vec_new[];
    eval vec_push[av, drv_self[]];
    eval vec_push[av, "--unit"];
    eval vec_push[av, canon];
    if[isroot == 1] {
        eval vec_push[av, "--unit-root"];
    };
    eval vec_push[av, "--unit-map"];
    eval vec_push[av, mapf];
    eval vec_push[av, "--unit-cache"];
    eval vec_push[av, cache];
    eval vec_push[av, "--unit-key"];
    eval vec_push[av, k0];
    eval vec_push[av, "--unit-progdir"];
    eval vec_push[av, G_uprogdir];
    // the program's target and level, not the module's own SIGMA.toml's
    eval vec_push[av, "-t"];
    eval vec_push[av, drv_target_name[]];
    if[deref[drv_opt_flag[]] != 0] {
        eval vec_push[av, drv_opt_flag[]];
    };
    if[G_ufwd != 0] {
        mut expr[fi] = 0;
        limit[][fi < vec_len[G_ufwd]][fi += 1] {
            eval vec_push[av, vec_at[G_ufwd, fi]];
        };
    };
    eval vec_push[av, path];
    // its diagnostics are kept with its object, to be shown again
    // whenever the cached object is used (warnings, book 18.12.2)
    expr[logf] = cat3[cache, "log.", cat3[G_upidtxt, ".", canon]];
    op set[qword[G_umapfs + mid * 8]] = mapf;
    op set[qword[G_ulogfs + mid * 8]] = logf;
    expr[pid] = drv_spawn[av, logf, 1];
    if[pid < 0] {
        eval drv_unlink[mapf];
        op set[qword[G_ulogfs + mid * 8]] = 0;
        return 1;
    };
    op set[qword[G_upids + mid * 8]] = pid;
    op set[qword[G_ustate + mid * 8]] = 1;
    return 0;
}

// a finished module's child: its log, then its outputs -> 0, or its code
declare func[unit_reap(mid[int], rc[int], isroot[int], cache[ptr])] return[int] {
    expr[logf] = qword[G_ulogfs + mid * 8];
    expr[mapf] = qword[G_umapfs + mid * 8];
    op set[qword[G_upids + mid * 8]] = 0;
    op set[qword[G_ulogfs + mid * 8]] = 0;
    eval drv_unlink[mapf];
    mut expr[lg] = 0;
    if[logf != 0] {
        op set[lg] = read_file[logf];
        if[lg != 0 && buf_len[lg] > 0] {
            eval err_cstr[buf_data[lg]];
        };
    };
    if[rc != 0] {
        if[logf != 0] {
            eval drv_unlink[logf];
        };
        return rc;
    };
    expr[canon] = qword[G_ucanons + mid * 8];
    expr[k0] = qword[G_uk0 + mid * 8];
    expr[k] = unit_key_or_nc[k0, unit_file[cache, canon, k0, ".in"]];
    expr[kept] = unit_file[cache, canon, k, ".log"];
    if[lg != 0 && buf_len[lg] > 0] {
        if[logf != 0] {
            eval fe_syscall[82, logf, kept, 0, 0, 0];
        };
    } else {
        if[logf != 0] {
            eval drv_unlink[logf];
        };
        eval drv_unlink[kept];
    };
    op set[qword[G_ustate + mid * 8]] = 2;
    return unit_record[mid, isroot, cache];
}

// after a module's object exists under K: its object, the libc marker of
// its initialization, the files it read (for sigc --deps), its interface
// and its entry in the module map (book 18.12)
declare func[unit_record(mid[int], isroot[int], cache[ptr])] return[int] {
    expr[canon] = qword[G_ucanons + mid * 8];
    expr[inf] = unit_file[cache, canon, qword[G_uk0 + mid * 8], ".in"];
    expr[k] = unit_key_or_nc[qword[G_uk0 + mid * 8], inf];
    op set[qword[G_ukeyv + mid * 8]] = k;
    expr[fbase] = unit_file[cache, canon, k, ""];
    op set[qword[G_uobjs + mid * 8]] = cat2[fbase, ".o"];
    if[path_exists[cat2[fbase, ".libc"]] == 1] {
        op set[G_ulibc] = 1;
    };
    // what it read, for sigc --deps
    expr[ins] = read_file[inf];
    if[ins != 0] {
        expr[ip] = buf_data[ins];
        expr[iln] = buf_len[ins];
        mut expr[i] = 0;
        limit[][i < iln][] {
            mut expr[j] = i;
            limit[][j < iln && deref[ip + j] != 10][j += 1] { };
            if[j > i] {
                expr[f] = fe_cstr_of[ip + i, j - i];
                if[cstr_eq[f, "!nocache"] == 1] {
                    eval fe_note_nocache[];
                } else {
                    eval fe_note_input[f];
                };
            };
            op set[i] = j + 1;
        };
    };
    if[isroot == 0] {
        expr[ifp] = cat2[fbase, ".sigi"];
        expr[ift] = read_file[ifp];
        if[ift == 0] {
            eval diag_report[PH_DRIVER, "D041", cat2["Failed to load the module interface ", ifp], 0 - 1, 0];
            return 1;
        };
        op set[qword[G_uihash + mid * 8]] = sha_buf[ift];
        eval umap_add[canon, path_abs[main_mod_path[mid]], ifp, 0];
    };
    return 0;
}

// 1 when every module it imports is built (the import graph is acyclic,
// D049, so a build always makes progress)
declare func[unit_ready(mid[int])] return[int] {
    mut expr[it] = qword[sema_module_prog[mid] + NA];
    limit[][it != 0][] {
        if[qword[it] == N_USE && qword[it + NE] != 0] {
            expr[dep] = qword[it + NE] - 1;
            if[qword[G_ustate + dep * 8] != 2] {
                return 0;
            };
        };
        op set[it] = qword[it + NNEXT];
    };
    return 1;
}

// the first module in import order that can start, or -1
declare func[unit_next_ready()] return[int] {
    mut expr[oi] = 0;
    limit[][oi < main_ntopo[]][oi += 1] {
        expr[mid] = main_topo_at[oi];
        if[qword[G_ustate + mid * 8] == 0 && unit_ready[mid] == 1] {
            return mid;
        };
    };
    return 0 - 1;
}

// wait for any child -> the module it compiled, or -1
declare func[unit_wait_any()] return[int] {
    expr[p] = drv_wait[0 - 1];
    op set[G_urc] = drv_wstatus[];
    if[p <= 0] {
        return 0 - 1;
    };
    mut expr[mid] = 0 - 1;
    mut expr[i] = 0;
    limit[][i < main_mod_count[]][i += 1] {
        if[qword[G_upids + i * 8] == p] {
            op set[mid] = i;
        };
    };
    return mid;
}

// compile every module of the program: those whose imports are done run
// at the same time, up to -j (book 28.3.1). withroot=0 leaves the root to
// the caller (it carries the entry and the link); withroot=1 compiles it
// like the others (a library, book 24.5) -> 0, or a failure code
declare func[unit_build_all(cache[ptr], withroot[int])] return[int] {
    expr[n] = main_mod_count[];
    mut expr[jobs] = drv_jobs[];
    if[jobs < 1] {
        op set[jobs] = cpu_count[];
    };
    if[jobs < 1] {
        op set[jobs] = 1;
    };
    if[jobs > n] {
        op set[jobs] = n;
    };
    op set[G_upidtxt] = int_text[fe_syscall[39, 0, 0, 0, 0, 0]];
    mut expr[left] = 0;
    mut expr[i] = 0;
    limit[][i <= n][i += 1] {
        op set[qword[G_ustate + i * 8]] = 0;
    };
    op set[i] = 0;
    limit[][i < n][i += 1] {
        if[main_mod_is_header[i] == 1 || qword[G_ulibobj + i * 8] != 0] {
            // a header's declarations are not tracked; a library's modules
            // are already compiled
            op set[qword[G_ustate + i * 8]] = 2;
        } elif[i != 0 || withroot == 1] {
            op set[left] += 1;
        } else {
            op set[qword[G_ustate + i * 8]] = 2;
        };
    };
    mut expr[running] = 0;
    mut expr[fail] = 0;
    limit[][left > 0 && fail == 0][] {
        mut expr[mm] = unit_next_ready[];
        limit[][mm >= 0 && running < jobs && fail == 0][] {
            op set[fail] = unit_start[mm, 0, cache];
            if[fail == 0] {
                if[qword[G_ustate + mm * 8] == 2] {
                    op set[left] -= 1;
                } else {
                    op set[running] += 1;
                };
            };
            op set[mm] = unit_next_ready[];
        };
        if[fail == 0 && left > 0] {
            if[running == 0] {
                // every module left waits for one that is not being built
                eval diag_report[PH_DRIVER, "D049", "The import graph could not be ordered", 0 - 1, 0];
                op set[fail] = 1;
            } else {
                expr[mid] = unit_wait_any[];
                if[mid < 0] {
                    op set[fail] = 1;
                } else {
                    op set[fail] = unit_reap[mid, G_urc, 0, cache];
                    op set[running] -= 1;
                    op set[left] -= 1;
                };
            };
        };
    };
    // a failure leaves the other children to be collected, never zombies
    limit[][running > 0][] {
        expr[mid] = unit_wait_any[];
        op set[running] -= 1;
    };
    return fail;
}

// unit_program(root directory, output, program directory) -> exit code:
// every module of the loaded program, then the root and the link (book
// 18.12)
declare func[unit_program(rootdir[ptr], outbase[ptr], progdir[ptr])] return[int] {
    op set[G_uprogdir] = progdir;
    if[deref[progdir] == 0] {
        op set[G_uprogdir] = "./";
    };
    expr[cache] = unit_setup[rootdir];
    expr[rc] = unit_build_all[cache, 0];
    if[rc != 0] {
        return rc;
    };
    // the root: its object holds the entry, the runtime and the inits
    mut expr[rrc] = unit_start[0, 1, cache];
    if[rrc == 0 && qword[G_ustate] == 1] {
        eval drv_wait[qword[G_upids]];
        op set[rrc] = unit_reap[0, drv_wstatus[], 1, cache];
    };
    if[rrc != 0] {
        return rrc;
    };
    // the root's object goes first, the others in import order
    expr[objs] = vec_new[];
    eval vec_push[objs, qword[G_uobjs]];
    mut expr[oi] = 0;
    limit[][oi < main_ntopo[]][oi += 1] {
        expr[mid] = main_topo_at[oi];
        if[mid != 0 && main_mod_is_header[mid] == 0] {
            eval vec_push[objs, qword[G_uobjs + mid * 8]];
        };
    };
    expr[rbase] = qword[G_uobjs];
    expr[rsig] = read_file[cat2[fe_cstr_of[rbase, cstr_len[rbase] - 2], ".sigil"]];
    return unit_link[objs, rsig, outbase, G_ulibc];
}

// a library target (book 24.5): every module compiled on its own, no root
// and no link; the artifact is the manifest <outbase>.lib
declare func[unit_library(rootdir[ptr], outbase[ptr], progdir[ptr])] return[int] {
    op set[G_uprogdir] = progdir;
    if[deref[progdir] == 0] {
        op set[G_uprogdir] = "./";
    };
    expr[cache] = unit_setup[rootdir];
    expr[rc] = unit_build_all[cache, 1];
    if[rc != 0] {
        return rc;
    };
    expr[b] = buf_new[4096];
    eval buf_cstr[b, "# sigma-lib "];
    eval buf_cstr[b, drv_target_name[]];
    if[deref[drv_opt_flag[]] != 0] {
        eval buf_byte[b, 32];
        eval buf_cstr[b, drv_opt_flag[]];
    };
    eval buf_byte[b, 10];
    mut expr[oi] = 0;
    limit[][oi < main_ntopo[]][oi += 1] {
        expr[mid] = main_topo_at[oi];
        if[main_mod_is_header[mid] == 0 && qword[G_ulibobj + mid * 8] == 0] {
            expr[fbase] = unit_file[cache, qword[G_ucanons + mid * 8], qword[G_ukeyv + mid * 8], ""];
            eval buf_cstr[b, qword[G_ucanons + mid * 8]];
            eval buf_byte[b, 9];
            eval buf_cstr[b, path_abs[main_mod_path[mid]]];
            eval buf_byte[b, 9];
            eval buf_cstr[b, path_abs[cat2[fbase, ".sigi"]]];
            eval buf_byte[b, 9];
            eval buf_cstr[b, path_abs[qword[G_uobjs + mid * 8]]];
            eval buf_byte[b, 10];
        };
    };
    expr[mp] = cat2[outbase, ".lib"];
    eval mkdir_parents[mp];
    if[write_file[mp, b] != 0] {
        eval diag_report[PH_DRIVER, "D041", cat2["Failed to write ", mp], 0 - 1, 0];
        return 1;
    };
    eval drv_kind["lib"];
    return 0;
}
