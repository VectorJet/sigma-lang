/*
 * compiler/cli/buildlib.sig — `sigc build --lib`, a library package
 * (book 24.5; docs/internals/libraries.md).
 *
 *   sigc build --lib SRC -o DIR [--name N] [--dynamic] [--soversion V] [--no-receipt] [--only P]... [--exclude P]...
 *                  [--source-base ABS=REL] [compile flags...]
 *
 * SRC is a library's root module (a file with no main) or a directory, whose
 * every module becomes part of the library. SRC is compiled as a library build
 * target (a child sigc --build-target, which leaves the modules' interfaces and
 * objects in the caches), and the library is packaged in DIR:
 *
 *   libN.a          the modules' objects (sigld --ar)
 *   libN.so.V       --dynamic (or --shared), with libN.so linking to it: the same modules compiled --pic-shared and
 *                   linked sigld -shared; sigc --dynamic links it instead
 *   libN.iface      every module's interface, each followed by its inline
 *                   bodies; the manifest names a module's "libN.iface#OFF:LEN:ILEN"
 *                   (core/rt's read_file and sigil read such a slice)
 *   libN.manifest   a library manifest whose paths are relative to it, with
 *                   "# archive libN.a" and "# tools ID": --lib takes it
 *   tools.id        ID, the tools' contents (an installed toolchain keeps it
 *                   as build/tools.id; unit.sig checks the two agree)
 *
 * A module is packaged when its canonical name starts with an --only prefix
 * (all modules without one, but std's and term's, which libsig provides) and
 * with no --exclude prefix. N is SRC's name without .sig unless --name. A
 * source path below ABS is written as REL plus the rest (the installed layout).
 * The other flags (-t, -O1, -j, --deps, --kind-file ...) go to the compile.
 */

use[DT_DIR, DT_REG, SYS_RMDIR, SYS_SYMLINK, SYS_UNLINK from defs];
use[
    buf_byte,
    buf_cstr,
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
    fe_cstr_of,
    fe_syscall,
    mem_eq,
    out_buf,
    path_exists,
    read_file,
    write_file,
    from rt
];
use[path_abs from sigma::compiler::driver::toml];
use[
    cat2,
    cat3,
    dir_entries,
    dirent_kind,
    dirent_name,
    line_end,
    mkdir_parents,
    rmtree,
    sha_buf,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    from util
];
use[drv_spawn, drv_tool, drv_wait, drv_wstatus, gget_G_self from sigma::compiler::driver::driver];
use[cli_argv_at from sigma::compiler::cli::args];

// does s start with p (a cstr)?
func bl_starts[s: i64, p: i64] return[i64] {
    expr n = cstr_len[cstr_at[p]];
    if[cstr_len[cstr_at[s]] < n] {
        return 0;
    };
    return mem_eq[s, n, cstr_at[p], n];
}

// is canonical name c packaged under the --only / --exclude prefixes?
func bl_wanted[c: i64, only: i64, excl: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < vec_len[excl]][i +%= 1] {
        if[bl_starts[c, vec_at[excl, i]] == 1] {
            return 0;
        };
    };
    if[vec_len[only] == 0] {
        // std and term: libsig's, never another library's
        if[bl_starts[c, cstr_addr["std."]] == 1 || bl_starts[c, cstr_addr["term."]] == 1] {
            return 0;
        };
        return 1;
    };
    set i = 0;
    limit[i < vec_len[only]][i +%= 1] {
        if[bl_starts[c, vec_at[only, i]] == 1] {
            return 1;
        };
    };
    return 0;
}

// a directory library's modules: one use line per .sig below dir, its path
// below top as the module path (a/b.sig -> a::b)
func bl_walk[top: i64, dir: i64, b: i64, n: i64, only: i64, excl: i64] return[i64] {
    expr es    = dir_entries[dir];
    mut k: i64 = n;
    if[es == 0] {
        return k;
    };
    mut i: i64 = 0;
    limit[i < vec_len[es]][i +%= 1] {
        expr e    = vec_at[es, i];
        expr name = dirent_name[e];
        if[byte_of[cstr_addr[name]] == '.' as i64] {
            continue;
        };
        expr p = cstr_addr[cat3[cstr_at[dir], "/", name]];
        if[dirent_kind[e] == DT_DIR] {
            set k = bl_walk[top, p, b, k, only, excl];
        } elif[dirent_kind[e] == DT_REG] {
            expr pn = cstr_len[cstr_at[p]];
            expr tn = cstr_len[cstr_at[top]] +% 1;
            // its canonical name, for the --only / --exclude prefixes
            expr cb    = buf_new[64];
            mut q: i64 = tn;
            limit[q < pn -% 4][q +%= 1] {
                if[byte_at[p, q] == '/' as i64] {
                    buf_byte[cb, 46];
                } else {
                    buf_byte[cb, byte_at[p, q]];
                };
            };
            if[pn > 4 && mem_eq[p +% pn -% 4, 4, ".sig", 4] == 1 && bl_wanted[buf_data_cstr[cb], only, excl] == 1] {
                buf_cstr[b, "use["];
                mut j: i64 = tn;
                limit[j < pn -% 4][j +%= 1] {
                    if[byte_at[p, j] == '/' as i64] {
                        buf_cstr[b, "::"];
                    } else {
                        buf_byte[b, byte_at[p, j]];
                    };
                };
                buf_cstr[b, " as bl_m"];
                buf_cstr[b, cstr_at[int_cstr[k]]];
                buf_cstr[b, "];\n"];
                set k +%= 1;
            };
        };
    };
    return k;
}

func int_cstr[v: i64] return[i64] {
    expr b = buf_new[24];
    if[v == 0] {
        buf_byte[b, 48];
        return cstr_addr[cat2[cstr_at[buf_data_cstr[b]], ""]];
    };
    mut d: i64 = 1;
    limit[d *% 10 <= v][d *%= 10] {};
    mut x: i64 = v;
    limit[d > 0][d = d / 10] {
        buf_byte[b, 48 +% x / d];
        set x = x % d;
    };
    return buf_data_cstr[b];
}

func buf_data_cstr[b: i64] return[i64] {
    return fe_cstr_of[buf_data[b], buf_len[b]];
}

// a then b, in a new buffer
func bl_join[a: i64, b: i64] return[i64] {
    expr r = buf_new[buf_len[a] +% buf_len[b] +% 16];
    buf_mem[r, buf_data[a], buf_len[a]];
    buf_mem[r, buf_data[b], buf_len[b]];
    return r;
}

func bl_fail[msg: cstr, what: i64] return[i64] {
    err_cstr["sigc build --lib: "];
    err_cstr[msg];
    if[what != 0] {
        err_cstr[cstr_at[what]];
    };
    err_cstr["\n"];
    return 1;
}

// run av; its exit status
func bl_run[av: i64] return[i64] {
    expr pid = drv_spawn[av, 0, 0];
    if[pid < 0] {
        return 2;
    };
    drv_wait[pid];
    return drv_wstatus[];
}

// the tools' contents: what a package was built by (tools.id)
func bl_tools_id[] return[i64] {
    expr b     = buf_new[1 << 22];
    expr names = vec_new[];
    vec_push[names, cstr_at[cstr_addr[drv_tool["SIGC", "build/sigc"]]]];
    vec_push[names, cstr_at[cstr_addr[drv_tool["SIGIL", "build/sigil"]]]];
    vec_push[names, cstr_at[cstr_addr[drv_tool["SIGLD", "build/sigld"]]]];
    vec_push[names, cstr_at[cstr_addr[drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]]]];
    vec_push[names, cstr_at[cstr_addr[drv_tool["SIGMA_RUNTIME_LIBC", "runtime/thread_libc.sigil"]]]];
    vec_push[names, cstr_at[cstr_addr[drv_tool["SIGMA_RUNTIME_RAW", "runtime/thread_raw.sigil"]]]];
    mut i: i64 = 0;
    limit[i < vec_len[names]][i +%= 1] {
        expr f = read_file[vec_at[names, i]];
        if[f != 0] {
            buf_mem[b, buf_data[f], buf_len[f]];
        };
    };
    return sha_buf[b];
}

// libN.so from the --pic-shared compile's manifest: its packaged modules'
// objects, linked -shared (imports of the program's runtime stay undefined)
/*
 * libN.so's version: --soversion, else 12 hex digits of a hash over the
 * packaged interfaces and inline bodies (the libN.iface bundle) and the
 * tools. A program built --dynamic inlines the library's .inl bodies, so it
 * is bound to exactly this build: any change to them, or to the tools,
 * gives another soname, and a program built against an earlier one fails to
 * load (the loader names the missing libN.so.V) instead of running with
 * inlined code that no longer matches. A rebuild drops the earlier files.
 */
func bl_soversion[dir: cstr, name: i64, tid: i64] return[i64] {
    expr b = buf_new[1 << 20];
    expr f = read_file[cstr_addr[cat3[dir, cat3["lib", cstr_at[name], ".iface"], ""]]];
    if[f != 0] {
        buf_mem[b, buf_data[f], buf_len[f]];
    };
    buf_cstr[b, cstr_at[tid]];
    return fe_cstr_of[sha_buf[b], 12];
}

// drop dir's libN.so and libN.so.* (an earlier build's versions)
func bl_drop_sos[dir: cstr, name: i64] {
    expr pre   = cat3["lib", cstr_at[name], ".so"];
    expr es    = dir_entries[cstr_addr[dir]];
    mut i: i64 = 0;
    limit[es != 0 && i < vec_len[es]][i +%= 1] {
        expr nm = cstr_addr[dirent_name[vec_at[es, i]]];
        if[bl_starts[nm, cstr_addr[pre]] == 1
            && (byte_at[nm, cstr_len[pre]] == 0 || byte_at[nm, cstr_len[pre]] == '.' as i64)] {
            fe_syscall[SYS_UNLINK, cat2[dir, cstr_at[nm]], 0, 0, 0, 0];
        };
    };
}

func bl_link_shared[
    dir: cstr,
    work: cstr,
    name: i64,
    only: i64,
    excl: i64,
    isdir: i64,
    sover: i64,
    tid: i64,
] return[i64] {
    expr lp = cat3[work, cstr_at[name], ".pic.lib"];
    expr lb = read_file[cstr_addr[lp]];
    if[lb == 0] {
        return bl_fail["the shared compile left no library manifest: ", cstr_addr[lp]];
    };
    mut ver: i64 = sover;
    if[ver == 0] {
        set ver = bl_soversion[dir, name, tid];
    };
    expr link   = cat3["lib", cstr_at[name], ".so"];
    expr soname = cat3[link, ".", cstr_at[ver]];
    bl_drop_sos[dir, name];
    expr lv = vec_new[];
    vec_push[lv, drv_tool["SIGLD", "build/sigld"]];
    vec_push[lv, "-shared"];
    vec_push[lv, cat2["--soname=", soname]];
    vec_push[lv, "-o"];
    vec_push[lv, cat2[dir, soname]];
    expr d     = buf_data[lb];
    expr n     = buf_len[lb];
    mut p: i64 = 0;
    limit[p < n] {
        expr e = line_end[d, n, p];
        if[e > p && byte_at[d, p] != '#' as i64] {
            mut t1: i64 = p;
            limit[t1 < e && byte_at[d, t1] != '\t' as i64][t1 +%= 1] {};
            mut t3: i64 = e;
            limit[t3 > t1 && byte_at[d, t3 -% 1] != '\t' as i64][t3 -%= 1] {};
            expr canon  = fe_cstr_of[d +% p, t1 -% p];
            expr isroot = isdir == 1 && cstr_eq[canon, cstr_at[name]] == 1;
            if[t3 > t1 && !isroot && bl_wanted[canon, only, excl] == 1] {
                expr obj      = fe_cstr_of[d +% t3, e -% t3];
                mut seen: i64 = 0;
                mut j: i64    = 5;
                limit[j < vec_len[lv]][j +%= 1] {
                    if[cstr_eq[vec_at[lv, j], cstr_at[obj]] == 1] {
                        set seen = 1;
                    };
                };
                if[seen == 0] {
                    vec_push[lv, cstr_at[obj]];
                };
            };
        };
        set p = e +% 1;
    };
    if[bl_run[lv] != 0] {
        return bl_fail["sigld -shared failed for ", cstr_addr[cat2[dir, soname]]];
    };
    // libN.so -> libN.so.V, for -lN
    fe_syscall[SYS_SYMLINK, soname, cstr_addr[cat2[dir, link]], 0, 0, 0];
    set G_bl_soname = cstr_addr[soname];
    return 0;
}

mut G_bl_soname: i64 = 0; // the versioned file bl_link_shared wrote

export func buildlib_cli[argc: i64, argv: i64] return[i64] {
    mut src: i64    = 0;
    mut out: i64    = 0;
    mut name: i64   = 0;
    mut sbase: i64  = 0;
    mut shared: i64 = 0;
    mut sover: i64  = 0;
    mut quiet: i64  = 0; // --no-receipt, or run by the build driver (--kind-file), which reports it
    expr only       = vec_new[];
    expr excl       = vec_new[];
    expr fwd        = vec_new[];
    mut k: i64      = 3;
    limit[k < argc][k +%= 1] {
        expr a = cstr_addr[cli_argv_at[argv, k]];
        if[k +% 1 < argc && cstr_eq[a, "-o"] == 1] {
            set k +%= 1;
            set out = cstr_addr[cli_argv_at[argv, k]];
        } elif[k +% 1 < argc && cstr_eq[a, "--name"] == 1] {
            set k +%= 1;
            set name = cstr_addr[cli_argv_at[argv, k]];
        } elif[k +% 1 < argc && cstr_eq[a, "--only"] == 1] {
            set k +%= 1;
            vec_push[only, cli_argv_at[argv, k]];
        } elif[k +% 1 < argc && cstr_eq[a, "--exclude"] == 1] {
            set k +%= 1;
            vec_push[excl, cli_argv_at[argv, k]];
        } elif[k +% 1 < argc && cstr_eq[a, "--soversion"] == 1] {
            set k +%= 1;
            set sover  = cstr_addr[cli_argv_at[argv, k]];
            set shared = 1;
        } elif[cstr_eq[a, "--no-receipt"] == 1] {
            set quiet = 1;
        } elif[cstr_eq[a, "--dynamic"] == 1 || cstr_eq[a, "--shared"] == 1] {
            set shared = 1;
        } elif[k +% 1 < argc && cstr_eq[a, "--source-base"] == 1] {
            set k +%= 1;
            set sbase = cstr_addr[cli_argv_at[argv, k]];
        } elif[src == 0 && byte_of[a] != '-' as i64] {
            set src = a;
        } else {
            vec_push[fwd, cstr_at[a]];
            if[cstr_eq[a, "--kind-file"] == 1] {
                set quiet = 1;
            };
            // the flags that take a value: keep it with its flag
            if[k +% 1 < argc && (cstr_eq[a, "-t"] == 1 || cstr_eq[a, "-j"] == 1 || cstr_eq[a, "--deps"] == 1
                || cstr_eq[a, "--kind-file"] == 1 || cstr_eq[a, "--provenance"] == 1 || cstr_eq[a, "--lib"] == 1
                || cstr_eq[a, "-L"] == 1 || cstr_eq[a, "--file-cfg"] == 1 || cstr_eq[a, "--file-rule"] == 1)] {
                set k +%= 1;
                vec_push[fwd, cli_argv_at[argv, k]];
            };
        };
    };
    if[src == 0 || out == 0] {
        err_cstr["usage: sigc build --lib SRC -o DIR [--name N] [--dynamic] [--soversion V] [--no-receipt] [--only PREFIX]... [--exclude PREFIX]...\n"];
        err_cstr["                      [--source-base ABS=REL] [compile flags...]\n"];
        return 2;
    };
    expr isdir = dir_exists[src];
    if[isdir == 0 && path_exists[src] == 0] {
        return bl_fail["no such library source: ", src];
    };
    expr sabs: cstr = path_abs[cstr_at[src]];
    // the name: --name, else SRC's last component without .sig
    if[name == 0] {
        expr sn    = cstr_len[sabs];
        mut s: i64 = sn;
        limit[s > 0 && byte_at[cstr_addr[sabs], s -% 1] != '/' as i64][s -%= 1] {};
        mut e: i64 = sn;
        if[sn > 4 && mem_eq[cstr_addr[sabs] +% sn -% 4, 4, ".sig", 4] == 1] {
            set e = sn -% 4;
        };
        set name = fe_cstr_of[cstr_addr[sabs] +% s, e -% s];
    };
    expr dir: cstr  = cat2[path_abs[cstr_at[out]], "/"];
    expr work: cstr = cat2[dir, ".build/"];
    rmtree[cstr_addr[cat2[dir, ".build"]]];
    // an older package's iface/ directory (before the libN.iface bundle)
    rmtree[cstr_addr[cat2[dir, "iface"]]];
    fe_syscall[SYS_RMDIR, cat2[dir, "iface"], 0, 0, 0, 0];
    mkdir_parents[cstr_addr[cat2[work, "x"]]];
    // the root: SRC itself, or for a directory one module that uses them all
    mut root: cstr = sabs;
    if[isdir == 1] {
        expr b = buf_new[4096];
        bl_walk[cstr_addr[sabs], cstr_addr[sabs], b, 0, only, excl];
        set root = cat3[work, cstr_at[name], ".sig"];
        if[write_file[root, b] != 0] {
            return bl_fail["cannot write ", cstr_addr[root]];
        };
        vec_push[fwd, "-L"];
        vec_push[fwd, sabs];
    };
    // compile: a library build target, its manifest in work
    expr av = vec_new[];
    vec_push[av, gget_G_self[]];
    vec_push[av, "--build-target"];
    vec_push[av, "--no-receipt"]; // one line for the package, at the end
    mut i: i64 = 0;
    limit[i < vec_len[fwd]][i +%= 1] {
        vec_push[av, cstr_at[vec_at[fwd, i]]];
    };
    vec_push[av, root];
    vec_push[av, "-o"];
    vec_push[av, cat2[work, cstr_at[name]]];
    if[bl_run[av] != 0] {
        return 1;
    };
    // --shared: the modules again with the shared code model, for libN.so
    if[shared == 1] {
        expr pav    = vec_new[];
        mut pi: i64 = 0;
        limit[pi < vec_len[av]][pi +%= 1] {
            if[pi == vec_len[av] -% 1] {
                vec_push[pav, cat3[work, cstr_at[name], ".pic"]];
            } else {
                vec_push[pav, cstr_at[vec_at[av, pi]]];
            };
            if[pi == 1] {
                vec_push[pav, "--pic-shared"];
            };
        };
        if[bl_run[pav] != 0] {
            return 1;
        };
    };
    expr lp = cat3[work, cstr_at[name], ".lib"];
    expr lb = read_file[cstr_addr[lp]];
    if[lb == 0] {
        return bl_fail["the compile left no library manifest: ", cstr_addr[lp]];
    };
    // the package
    expr tid   = bl_tools_id[];
    expr aname = cat3["lib", cstr_at[name], ".a"];
    expr hdr   = buf_new[256];
    expr man   = buf_new[65536];
    expr bund  = buf_new[1 << 20];
    expr bname = cat3["lib", cstr_at[name], ".iface"];
    expr ar    = vec_new[];
    vec_push[ar, drv_tool["SIGLD", "build/sigld"]];
    vec_push[ar, "--ar"];
    vec_push[ar, "-o"];
    vec_push[ar, cat2[dir, aname]];
    mut sbabs: i64 = 0;
    mut sbrel: i64 = 0;
    if[sbase != 0] {
        mut q: i64 = 0;
        limit[byte_at[sbase, q] != 0 && byte_at[sbase, q] != '=' as i64][q +%= 1] {};
        set sbabs = cstr_addr[cat2[path_abs[cstr_at[fe_cstr_of[sbase, q]]], "/"]];
        if[byte_at[sbase, q] == '=' as i64] {
            set sbrel = sbase +% q +% 1;
        } else {
            set sbrel = cstr_addr[""];
        };
    };
    expr d      = buf_data[lb];
    expr n      = buf_len[lb];
    mut nm: i64 = 0;
    mut p: i64  = 0;
    limit[p < n] {
        expr e = line_end[d, n, p];
        if[e > p && byte_at[d, p] == '#' as i64] {
            buf_mem[hdr, d +% p, e -% p];
            buf_byte[hdr, 10];
            buf_cstr[hdr, "# tools "];
            buf_cstr[hdr, cstr_at[tid]];
            buf_byte[hdr, 10];
            buf_cstr[hdr, "# archive "];
            buf_cstr[hdr, aname];
            buf_byte[hdr, 10];
        } elif[e > p] {
            mut t1: i64 = p;
            limit[t1 < e && byte_at[d, t1] != '\t' as i64][t1 +%= 1] {};
            mut t2: i64 = t1 +% 1;
            limit[t2 < e && byte_at[d, t2] != '\t' as i64][t2 +%= 1] {};
            mut t3: i64 = t2 +% 1;
            limit[t3 < e && byte_at[d, t3] != '\t' as i64][t3 +%= 1] {};
            expr canon  = fe_cstr_of[d +% p, t1 -% p];
            expr isroot = isdir == 1 && cstr_eq[canon, cstr_at[name]] == 1;
            if[t3 < e && !isroot && bl_wanted[canon, only, excl] == 1] {
                expr srcp  = fe_cstr_of[d +% t1 +% 1, t2 -% t1 -% 1];
                expr iface = fe_cstr_of[d +% t2 +% 1, t3 -% t2 -% 1];
                expr obj   = fe_cstr_of[d +% t3 +% 1, e -% t3 -% 1];
                // into the bundle: the interface, then its inline bodies
                expr ib = read_file[iface];
                if[ib == 0] {
                    return bl_fail["cannot read the interface ", iface];
                };
                expr iln    = cstr_len[cstr_at[iface]];
                expr inl    = cstr_addr[cat2[cstr_at[fe_cstr_of[iface, iln -% 5]], ".inl"]];
                expr off    = buf_len[bund];
                mut il: i64 = 0;
                buf_mem[bund, buf_data[ib], buf_len[ib]];
                expr nb = read_file[inl];
                if[nb != 0] {
                    set il = buf_len[nb];
                    buf_mem[bund, buf_data[nb], il];
                };
                expr iref = buf_new[96];
                buf_cstr[iref, bname];
                buf_byte[iref, '#' as i64];
                buf_int[iref, off];
                buf_byte[iref, ':' as i64];
                buf_int[iref, buf_len[ib]];
                buf_byte[iref, ':' as i64];
                buf_int[iref, il];
                // a unit of several modules has one object: archive it once
                mut seen: i64 = 0;
                mut j: i64    = 4;
                limit[j < vec_len[ar]][j +%= 1] {
                    if[cstr_eq[vec_at[ar, j], cstr_at[obj]] == 1] {
                        set seen = 1;
                    };
                };
                if[seen == 0] {
                    vec_push[ar, cstr_at[obj]];
                };
                buf_cstr[man, cstr_at[canon]];
                buf_byte[man, 9];
                if[sbabs != 0 && bl_starts[srcp, sbabs] == 1] {
                    buf_cstr[man, cstr_at[sbrel]];
                    buf_cstr[man, cstr_at[srcp +% cstr_len[cstr_at[sbabs]]]];
                } else {
                    buf_cstr[man, cstr_at[srcp]];
                };
                buf_byte[man, 9];
                buf_mem[man, buf_data[iref], buf_len[iref]];
                buf_byte[man, 9];
                buf_cstr[man, aname];
                buf_byte[man, 10];
                set nm +%= 1;
            };
        };
        set p = e +% 1;
    };
    if[nm == 0] {
        return bl_fail["no modules to package from ", src];
    };
    if[write_file[cat2[dir, bname], bund] != 0] {
        return bl_fail["cannot write the interface bundle in ", cstr_addr[dir]];
    };
    if[bl_run[ar] != 0] {
        return bl_fail["sigld --ar failed for ", cstr_addr[cat2[dir, aname]]];
    };
    if[shared == 1] {
        if[bl_link_shared[dir, work, name, only, excl, isdir, sover, tid] != 0] {
            return 1;
        };
        // before the modules: unit_load_deplibs reads the lines in order
        buf_cstr[hdr, "# shared "];
        buf_cstr[hdr, cstr_at[G_bl_soname]];
        buf_byte[hdr, 10];
    } else {
        bl_drop_sos[dir, name];
    };
    expr tb = buf_new[80];
    buf_cstr[tb, cstr_at[tid]];
    buf_byte[tb, 10];
    if[write_file[cat2[dir, "tools.id"], tb] != 0 || write_file[cat3[dir, cat3["lib", cstr_at[name], ".manifest"], ""], bl_join[hdr, man]] != 0] {
        return bl_fail["cannot write the manifest in ", cstr_addr[dir]];
    };
    rmtree[cstr_addr[cat2[dir, ".build"]]];
    fe_syscall[SYS_RMDIR, cat2[dir, ".build"], 0, 0, 0, 0];
    // the one receipt line: the package, not the compiles inside it
    expr r = buf_new[256];
    buf_cstr[r, "✓ built "];
    buf_cstr[r, dir];
    buf_cstr[r, "lib"];
    buf_cstr[r, cstr_at[name]];
    buf_cstr[r, ".manifest ("];
    buf_int[r, nm];
    buf_cstr[r, " modules: "];
    buf_cstr[r, aname];
    if[shared == 1] {
        buf_cstr[r, ", "];
        buf_cstr[r, cstr_at[G_bl_soname]];
    };
    buf_cstr[r, ")\n"];
    if[quiet == 0] {
        out_buf[1, r];
    };
    return 0;
}
