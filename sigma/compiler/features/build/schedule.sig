// features/build/schedule — running a build plan (book 24.3): targets, steps, the
// content-addressed cache, parallel jobs.

use[
    PH_CODEGEN,
    PH_DRIVER,
    SYS_CHDIR,
    SYS_GETPID,
    SYS_MKDIR,
    SYS_RENAME,
    SYS_SCHED_GETAFFINITY,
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
    fe_alloc,
    fe_cstr_of,
    fe_perm_begin,
    fe_perm_end,
    fe_syscall,
    mem_eq,
    out_buf,
    path_exists,
    read_file,
    write_file,
    from rt
];
use[zork_reason, zork_what from sigma::zork::context];
use[zork_flush, zork_report, zork_target_failed from sigma::zork::zork];
use[path_abs, path_dir, proj_reset_cwd from sigma::compiler::driver::toml];
use[
    drv_avx2_flag,
    drv_cc,
    drv_dynamic_interp,
    drv_dynamic_mode,
    drv_getenv,
    drv_kind,
    drv_link_dirs,
    drv_link_kind,
    drv_objcopy,
    drv_pic_flag,
    drv_require_sigld,
    drv_rpaths,
    drv_run,
    drv_run_tool,
    drv_sigil_target,
    drv_sigld_link,
    drv_tool,
    drv_tools_id,
    drv_unlink,
    drv_wants_libc,
    gget_G_bt,
    gget_G_dbg,
    gget_G_entry,
    gget_G_free,
    gget_G_icsigils,
    gget_G_libs,
    gget_G_opt,
    gget_G_prov,
    gget_G_rtnone,
    gget_G_script,
    gget_G_secs,
    sig_has_line,
    from sigma::compiler::driver::driver
];
use[
    cat2,
    cat3,
    ends_with,
    file_sha,
    int_text,
    line_end,
    mkdir_parents,
    read_text,
    rel_path,
    sha_buf,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    write_text,
    from util
];
use[unit_small from sigma::compiler::core::hooks];

/*
 * a library dependency, its manifest and its own library dependencies':
 * its modules are read from their interfaces and linked from their
 * objects, never compiled again, and their source directories stay
 * resolvable (book 24.5)
 */
mut G_toolsid: i64 = 0;
mut G_bts: i64     = 0; // the plan's targets, dependencies first

// one line of the plan: up to three tab-separated C strings
store plan_field {
    mut key:   i64;
    mut value: i64;
    mut extra: i64;
}

// a target of the plan (book 24.5)
store build_target {
    mut name:     i64; // C string
    mut level:    i64; // its depth in the plan: dependencies are shallower
    mut fields:   i64; // vec of plan_field
    mut record:   i64; // its plan lines as text, part of its cache key
    mut deps:     i64; // vec of build_target
    mut pid:      i64; // its child compile while it runs
    mut ran:      i64; // steps started, for its summary
    mut selected: i64; // 1: part of this build
    mut steps:    i64; // vec of build_step: a command target's steps
}

// a command target's step (book 24.6.1)
store build_step {
    mut index:  i64;
    mut argv:   i64; // vec of C strings
    mut ins:    i64; // input paths
    mut outs:   i64; // output paths
    mut waits:  i64; // vec of build_step: the earlier steps writing its inputs
    mut pid:    i64;
    mut state:  i64; // 0 waiting, 1 running, 2 done, 3 failed
    mut target: ptr[build_target];
    mut key:    i64;
    mut tools:  i64; // the targets named in its command
}

// --build-target: this compile is one target of a build file (book 24.5)
export func drv_build_target[] return[i64] {
    return gget_G_bt[];
}

/*
 * unit_assemble(sigIL, its file, base, root?) -> 0 or a failure code:
 * sigil emits base.o (base.s only with SIGMA_KEEP_ASM); the root also carries the runtime,
 * internc sigIL and provenance, while raw @asm is appended before assembly.
 * avails: the imported modules' .inl files (vec of cstr, or 0); a module
 * other than the root leaves its own beside its object
 */
export func unit_assemble[out: i64, sigf: i64, fbase: i64, isroot: i64, avails: i64] return[i64] {
    // the .s is written through a per-process temporary and renamed into place:
    // concurrent compiles of one module must never write it in place
    expr spid: cstr = cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]];
    expr asmf       = cat3[cat2[cstr_at[fbase], ".s."], spid, ""];
    expr extra      = buf_new[256];
    expr p          = buf_data[out];
    expr n          = buf_len[out];
    mut i: i64      = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        if[j -% i >= 13 && mem_eq[p +% i, 13, "# sigma-asm: ", 13] == 1] {
            buf_mem[extra, p +% i +% 13, j -% i -% 13];
            buf_byte[extra, 10];
        };
        set i = j +% 1;
    };
    expr sv = vec_new[];
    vec_push[sv, drv_tool["SIGIL", "build/sigil"]];
    vec_push[sv, "-t"];
    vec_push[sv, drv_sigil_target[]];
    if[cstr_addr[gget_G_opt[]] != 0] {
        vec_push[sv, gget_G_opt[]];
    };
    if[gget_G_dbg[] == 1] {
        vec_push[sv, "-g"];
    };
    if[drv_avx2_flag[] != 0] {
        vec_push[sv, cstr_at[drv_avx2_flag[]]];
    };
    if[drv_pic_flag[] != 0] {
        vec_push[sv, cstr_at[drv_pic_flag[]]];
    };
    // the built-in assembler handles -g (DWARF lines, .eh_frame) too
    vec_push[sv, "--object"];
    // the .s is kept only with SIGMA_KEEP_ASM (below); without it sigil
    // hands its statements straight to the built-in assembler
    expr keepasm = drv_getenv["SIGMA_KEEP_ASM"];
    expr keep    = keepasm != 0 && byte_of[keepasm] != 0 && byte_of[keepasm] != '0' as i64;
    if[keep] {
        vec_push[sv, "--assembly-output"];
        vec_push[sv, asmf];
    };
    if[unit_small[] == 1] {
        vec_push[sv, "--small-image"];
    };
    if[isroot == 1] {
        if[drv_wants_libc[out] == 1] {
            // the C library's startup calls main
        } elif[gget_G_free[] == 1 && gget_G_entry[] == 0] {
            // freestanding: the link names the entry
        } else {
            vec_push[sv, "-e"];
            if[gget_G_entry[] != 0] {
                vec_push[sv, cstr_at[gget_G_entry[]]];
            } else {
                vec_push[sv, "main"];
            };
        };
        if[gget_G_rtnone[] == 0] {
            vec_push[sv, drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]];
            // std's threads: the C library's when it is linked, else cloned
            if[drv_wants_libc[out] == 1] {
                vec_push[sv, drv_tool["SIGMA_RUNTIME_LIBC", "runtime/thread_libc.sigil"]];
            } else {
                vec_push[sv, drv_tool["SIGMA_RUNTIME_RAW", "runtime/thread_raw.sigil"]];
            };
        };
    };
    // cross-module inlining: the imports' small bodies come first; this
    // module's go to its .inl (through a temporary, as the object)
    if[avails != 0] {
        set i = 0;
        limit[i < vec_len[avails]][i +%= 1] {
            vec_push[sv, "--avail"];
            vec_push[sv, cstr_at[vec_at[avails, i]]];
        };
    };
    expr inlf = cat2[cstr_at[fbase], ".inl"];
    expr tmpi = cat3[inlf, ".tmp", spid];
    if[isroot == 0] {
        vec_push[sv, "--inl-out"];
        vec_push[sv, tmpi];
    };
    vec_push[sv, cstr_at[sigf]];
    if[isroot == 1] {
        set i = 0;
        limit[i < vec_len[gget_G_icsigils[]]][i +%= 1] {
            vec_push[sv, cstr_at[vec_at[gget_G_icsigils[], i]]];
        };
    };
    if[isroot == 1 && gget_G_prov[] != 0] {
        buf_cstr[extra, "\t.section .sigma.provenance,"];
        buf_byte[extra, 34];
        buf_byte[extra, 34];
        buf_cstr[extra, ",%progbits\n\t.ascii "];
        buf_byte[extra, 34];
        buf_cstr[extra, cstr_at[gget_G_prov[]]];
        buf_cstr[extra, "\\n"];
        buf_byte[extra, 34];
        buf_byte[extra, 10];
    };
    mut extraf: i64 = 0;
    if[buf_len[extra] > 0] {
        set extraf = cstr_addr[cat3[cat2[cstr_at[fbase], ".extra."], spid, ".s"]];
        if[write_file[cstr_at[extraf], extra] != 0] {
            zork_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 -% 1, 0];
            return 1;
        };
        vec_push[sv, "--append-assembly"];
        vec_push[sv, cstr_at[extraf]];
    };
    expr objf = cat2[cstr_at[fbase], ".o"];
    expr tmpo = cat3[objf, ".tmp", spid];
    vec_push[sv, "-o"];
    vec_push[sv, tmpo];
    if[drv_run_tool[sv, "/dev/null", 0, 1] != 0] {
        drv_unlink[extraf];
        if[isroot == 0] {
            drv_unlink[cstr_addr[tmpi]];
        };
        return 3;
    };
    drv_unlink[extraf];
    /*
     * the .s is not kept in the cache (a hit needs only the object, the
     * interface and the root's sigIL): SIGMA_KEEP_ASM=1 keeps it beside the
     * object for debugging, renamed so a concurrent compile of the same
     * module never sees a partial file
     */
    if[keep && fe_syscall[SYS_RENAME, asmf, cstr_addr[cat2[cstr_at[fbase], ".s"]], 0, 0, 0] != 0] {
        return 4;
    };
    if[isroot == 0 && fe_syscall[SYS_RENAME, tmpi, cstr_addr[inlf], 0, 0, 0] != 0] {
        return 4;
    };
    if[fe_syscall[SYS_RENAME, tmpo, cstr_addr[objf], 0, 0, 0] != 0] {
        return 4;
    };
    return 0;
}

// unit_link(objects, the root's sigIL, output, libc?) -> 0 or 4
export func unit_link[objs: i64, rsig: i64, outbase: i64, libc0: i64] return[i64] {
    mut libc: i64 = libc0;
    if[rsig != 0 && drv_wants_libc[rsig] == 1] {
        set libc = 1;
    };
    // without the C library, sigld links (incrementally: a rebuilt
    // module's object is the only one rewritten)
    expr sld = drv_require_sigld[outbase, libc];
    if[sld < 0] {
        return 4;
    };
    if[sld != 0] {
        expr ldv = vec_new[];
        if[libc == 0 && gget_G_free[] == 1 && gget_G_entry[] == 0] {
            if[rsig != 0 && sig_has_line[rsig, "pub func ", "@main("] == 1] {
                vec_push[ldv, "-Wl,-e,main"];
            } else {
                vec_push[ldv, "-Wl,-e,0"];
            };
        };
        if[drv_sigld_link[sld, objs, outbase, ldv, libc, unit_small[]] != 0] {
            return 4;
        };
        drv_kind[drv_link_kind[]];
        return 0;
    };
    expr cv = vec_new[];
    vec_push[cv, drv_cc[]];
    if[drv_dynamic_mode[] == 0] {
        vec_push[cv, "-static"];
        vec_push[cv, "-no-pie"]; // Alpine's gcc makes -static static-pie
    };
    if[libc == 0] {
        vec_push[cv, "-nostdlib"];
    };
    mut i: i64 = 0;
    limit[i < vec_len[objs]][i +%= 1] {
        vec_push[cv, cstr_at[vec_at[objs, i]]];
    };
    set i = 0;
    limit[i < vec_len[drv_link_dirs[]]][i +%= 1] {
        vec_push[cv, "-L"];
        vec_push[cv, cstr_at[vec_at[drv_link_dirs[], i]]];
    };
    // linked beside the output, then renamed over it: a failed link
    // leaves the last good output in place
    expr otmp = cat3[cstr_at[outbase], ".tmp", cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]]];
    vec_push[cv, "-o"];
    vec_push[cv, otmp];
    if[gget_G_script[] != 0] {
        vec_push[cv, cat2["-Wl,-T,", cstr_at[gget_G_script[]]]];
    };
    set i = 0;
    limit[i < vec_len[gget_G_secs[]]][i +%= 1] {
        vec_push[cv, cat2["-Wl,--section-start=", cstr_at[vec_at[gget_G_secs[], i]]]];
    };
    if[libc == 0 && gget_G_free[] == 1 && gget_G_entry[] == 0] {
        if[rsig != 0 && sig_has_line[rsig, "pub func ", "@main("] == 1] {
            vec_push[cv, "-Wl,-e,main"];
        } else {
            vec_push[cv, "-Wl,-e,0"];
        };
    };
    set i = 0;
    limit[i < vec_len[gget_G_libs[]]][i +%= 1] {
        vec_push[cv, cat2["-l", cstr_at[vec_at[gget_G_libs[], i]]]];
    };
    if[libc == 1] {
        vec_push[cv, "-lm"];
    };
    if[drv_dynamic_mode[] == 1] {
        set i = 0;
        limit[i < vec_len[drv_rpaths[]]][i +%= 1] {
            vec_push[cv, cat2["-Wl,-rpath,", cstr_at[vec_at[drv_rpaths[], i]]]];
        };
        if[drv_dynamic_interp[] != 0] {
            vec_push[cv, cat2["-Wl,--dynamic-linker=", cstr_at[drv_dynamic_interp[]]]];
        };
    };
    if[drv_run[cv, cstr_at[0], 0] != 0] {
        drv_unlink[cstr_addr[otmp]];
        return 4;
    };
    if[fe_syscall[SYS_RENAME, otmp, outbase, 0, 0, 0] != 0] {
        drv_unlink[cstr_addr[otmp]];
        return 4;
    };
    drv_kind["exe"];
    return 0;
}

// records live in vecs as i64 handles; these are the typed views
func as_target[h: i64] return[ptr[build_target]] {
    @unsafe {
        return bitcast[h, ptr[build_target]];
    };
}

func as_step[h: i64] return[ptr[build_step]] {
    @unsafe {
        return bitcast[h, ptr[build_step]];
    };
}

func as_field[h: i64] return[ptr[plan_field]] {
    @unsafe {
        return bitcast[h, ptr[plan_field]];
    };
}

func target_handle[t: ptr[build_target]] return[i64] {
    @unsafe {
        return bitcast[t, i64];
    };
}

func step_handle[s: ptr[build_step]] return[i64] {
    @unsafe {
        return bitcast[s, i64];
    };
}

export func bt_find[name: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < vec_len[G_bts]][i +%= 1] {
        expr h = vec_at[G_bts, i];
        if[cstr_eq[as_target[h].name, cstr_at[name]] == 1] {
            return h;
        };
    };
    return 0;
}

export func bt_field[t: ptr[build_target], key: i64] return[i64] {
    expr fs    = t.fields;
    mut i: i64 = 0;
    limit[i < vec_len[fs]][i +%= 1] {
        expr f = as_field[vec_at[fs, i]];
        if[cstr_eq[f.key, cstr_at[key]] == 1] {
            return f.value;
        };
    };
    return 0;
}

// the plan text -> G_bts
export func plan_load[b: i64] {
    set G_bts    = vec_new[];
    expr p       = buf_data[b];
    expr n       = buf_len[b];
    mut cur: i64 = 0;
    mut rec: i64 = 0;
    mut i: i64   = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        // up to three tab-separated fields
        expr fh: cstr = cstr_at[fe_alloc[sizeof[plan_field] as i64]];
        expr f        = as_field[cstr_addr[fh]];
        mut s: i64    = i;
        mut fi: i64   = 0;
        mut k: i64    = i;
        limit[k <= j][k +%= 1] {
            if[k == j || (byte_at[p, k] == '\t' as i64 && fi < 2)] {
                expr v = fe_cstr_of[p +% s, k -% s];
                if[fi == 0] {
                    set f.key = v;
                } elif[fi == 1] {
                    set f.value = v;
                } else {
                    set f.extra = v;
                };
                set fi += 1;
                set s = k +% 1;
            };
        };
        expr key = f.key;
        if[cstr_eq[key, "target"] == 1] {
            set cur     = fe_alloc[sizeof[build_target] as i64];
            expr t      = as_target[cur];
            set t.name  = f.value;
            mut lv: i64 = 0;
            expr ls     = f.extra;
            mut q: i64  = 0;
            limit[byte_at[ls, q] != 0][q +%= 1] {
                set lv = lv *% 10 +% byte_at[ls, q] -% 48;
            };
            set t.level  = lv;
            set t.fields = vec_new[];
            set t.deps   = vec_new[];
            set rec      = buf_new[256];
            vec_push[G_bts, cstr_at[cur]];
        } elif[cstr_eq[key, "end"] == 1 && cur != 0] {
            set as_target[cur].record = buf_cstr_copy[rec];
        } elif[cur != 0 && cstr_eq[key, "plan"] == 0] {
            vec_push[as_target[cur].fields, fh];
            buf_mem[rec, p +% i, j -% i];
            buf_byte[rec, 10];
        };
        set i = j +% 1;
    };
    // dependencies by name -> records (they precede their dependents)
    set i = 0;
    limit[i < vec_len[G_bts]][i +%= 1] {
        expr t     = as_target[vec_at[G_bts, i]];
        expr fs    = t.fields;
        mut m: i64 = 0;
        limit[m < vec_len[fs]][m +%= 1] {
            expr fd = as_field[vec_at[fs, m]];
            if[cstr_eq[fd.key, "dep"] == 1] {
                vec_push[t.deps, cstr_at[bt_find[fd.value]]];
            };
        };
        bt_steps_load[t];
    };
}

// a command target's step records from its plan fields, each waiting for
// the earlier steps that write its inputs
export func bt_steps_load[t: ptr[build_target]] {
    expr steps   = vec_new[];
    set t.steps  = steps;
    expr fs      = t.fields;
    mut cur: i64 = 0;
    mut i: i64   = 0;
    limit[i < vec_len[fs]][i +%= 1] {
        expr f         = as_field[vec_at[fs, i]];
        expr key       = f.key;
        expr val: cstr = cstr_at[f.value];
        if[cstr_eq[key, "step"] == 1] {
            set cur       = fe_alloc[sizeof[build_step] as i64];
            expr st       = as_step[cur];
            set st.index  = vec_len[steps];
            set st.argv   = vec_new[];
            set st.ins    = vec_new[];
            set st.outs   = vec_new[];
            set st.waits  = vec_new[];
            set st.tools  = vec_new[];
            set st.target = t;
            vec_push[steps, cstr_at[cur]];
        } elif[cur != 0 && cstr_eq[key, "arg"] == 1] {
            vec_push[as_step[cur].argv, val];
        } elif[cur != 0 && cstr_eq[key, "input"] == 1] {
            vec_push[as_step[cur].ins, val];
        } elif[cur != 0 && cstr_eq[key, "output"] == 1] {
            vec_push[as_step[cur].outs, val];
        } elif[cur != 0 && cstr_eq[key, "tool"] == 1] {
            vec_push[as_step[cur].tools, val];
        };
    };
    set i = 0;
    limit[i < vec_len[steps]][i +%= 1] {
        expr s     = as_step[vec_at[steps, i]];
        expr ins   = s.ins;
        mut k: i64 = 0;
        limit[k < vec_len[ins]][k +%= 1] {
            mut j: i64 = 0;
            limit[j < i][j +%= 1] {
                expr e: cstr = cstr_at[vec_at[steps, j]];
                if[vec_has_str[as_step[cstr_addr[e]].outs, vec_at[ins, k]] == 1] {
                    vec_push[s.waits, e];
                };
            };
        };
    };
}

export func vec_has_str[v: i64, s: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < vec_len[v]][i +%= 1] {
        if[cstr_eq[vec_at[v, i], cstr_at[s]] == 1] {
            return 1;
        };
    };
    return 0;
}

export func bt_select[t: ptr[build_target]] {
    if[t.selected == 1] {
        return;
    };
    set t.selected = 1;
    mut i: i64     = 0;
    limit[i < vec_len[t.deps]][i +%= 1] {
        bt_select[as_target[vec_at[t.deps, i]]];
    };
}

/*
 * A target's and a step's records (key, kind, deps, log) describe outputs
 * under build/, so they live there too (build/.steps/), not in .sigma-cache:
 * `sigc cache clean` empties the reusable caches without making every
 * up-to-date output look unknown, and removing the outputs is what makes
 * them build again.
 */
export func rec_dir[] return[cstr] {
    return "build/.steps/";
}

export func cache_path[t: ptr[build_target], ext: i64] return[i64] {
    return cstr_addr[cat3[rec_dir[], cstr_at[t.name], cstr_at[ext]]];
}

// the target's cache key, or 0 when it cannot be cached (book 24.5)
export func bt_key[t: ptr[build_target]] return[i64] {
    expr b = buf_new[1024];
    buf_cstr[b, cstr_at[t.record]];
    buf_cstr[b, "tools "];
    buf_cstr[b, cstr_at[G_toolsid]];
    buf_byte[b, 10];
    expr ds    = t.deps;
    mut i: i64 = 0;
    limit[i < vec_len[ds]][i +%= 1] {
        expr d        = as_target[vec_at[ds, i]];
        expr dk: cstr = cstr_at[read_text[cache_path[d, cstr_addr[".key"]]]];
        buf_cstr[b, "dep "];
        buf_cstr[b, cstr_at[d.name]];
        buf_byte[b, 32];
        if[dk == null] {
            return 0;
        };
        buf_cstr[b, dk];
        buf_byte[b, 10];
    };
    // the files in name order, each once: the compile writes them as its
    // modules finish, so their order changes from build to build
    expr df = read_file[cache_path[t, cstr_addr[".deps"]]];
    if[df != 0] {
        expr p     = buf_data[df];
        expr n     = buf_len[df];
        expr files = vec_new[];
        set i      = 0;
        limit[i < n] {
            mut j: i64 = line_end[p, n, i];
            expr fp    = fe_cstr_of[p +% i, j -% i];
            if[cstr_eq[fp, "!nocache"] == 1] {
                return 0;
            };
            if[j > i] {
                vec_push[files, cstr_at[fp]];
            };
            set i = j +% 1;
        };
        expr arr = bt_sorted[files];
        set i    = 0;
        limit[i < vec_len[files]][i +%= 1] {
            expr fp = cstr_addr[bt_at[arr, i]];
            if[i == 0 || cstr_eq[fp, bt_at[arr, i -% 1]] == 0] {
                buf_cstr[b, "file "];
                buf_cstr[b, cstr_at[fp]];
                buf_byte[b, 32];
                expr fh: cstr = cstr_at[file_sha[fp]];
                if[fh == null] {
                    buf_cstr[b, "missing"];
                } else {
                    buf_cstr[b, fh];
                };
                buf_byte[b, 10];
            };
        };
    };
    return sha_buf[b];
}

// -1, 0 or 1: C strings a and b in byte order
func bt_strcmp[a: i64, b: i64] return[i64] {
    mut i: i64 = 0;
    limit[][i +%= 1] {
        expr x = byte_at[a, i];
        expr y = byte_at[b, i];
        if[x != y] {
            if[x < y] {
                return 0 -% 1;
            };
            return 1;
        };
        if[x == 0] {
            return 0;
        };
    };
    return 0;
}

// word i of array arr
func bt_at[arr: i64, i: i64] return[cstr] {
    @unsafe {
        return cstr_at[deref[bitcast[arr +% i *% 8, rawptr], i64]];
    };
}

// the C strings of v in an array, sorted (insertion sort: a target's files)
func bt_sorted[v: i64] return[i64] {
    @unsafe {
        expr n     = vec_len[v];
        expr arr   = fe_alloc[(n +% 1) *% 8];
        mut a: i64 = 0;
        limit[a < n][a +%= 1] {
            expr x     = vec_at[v, a];
            mut j: i64 = a;
            limit[j > 0 && bt_strcmp[x, deref[bitcast[arr +% (j -% 1) *% 8, rawptr], i64]] < 0][j -= 1] {
                set deref[bitcast[arr +% j *% 8, rawptr], i64] = deref[bitcast[arr +% (j -% 1) *% 8, rawptr], i64];
            };
            set deref[bitcast[arr +% j *% 8, rawptr], i64] = x;
        };
        return arr;
    };
}

export func triple_of[a: i64] return[cstr] {
    if[cstr_eq[a, "arm64"] == 1] { return "aarch64-linux-gnu"; };
    if[cstr_eq[a, "rv64"] == 1] { return "riscv64-linux-gnu"; };
    return "x86_64-linux-gnu";
}

export func say[s: i64] {
    expr b = buf_new[128];
    buf_cstr[b, cstr_at[s]];
    out_buf[1, b];
}

// progress: the footer is drawn by driver/progress (std's build driver sends
// it events)

// a boot image (book 24.7): each part's loadable bytes, padded to a
// 512-byte sector, in order
export func bt_image[t: ptr[build_target]] return[i64] {
    expr img     = bt_field[t, cstr_addr["image"]];
    expr arch    = bt_field[t, cstr_addr["arch"]];
    expr objcopy = cstr_addr[drv_objcopy[arch]];
    expr all     = buf_new[4096];
    expr fs      = t.fields;
    mut i: i64   = 0;
    limit[i < vec_len[fs]][i +%= 1] {
        expr f = as_field[vec_at[fs, i]];
        if[cstr_eq[f.key, "part"] == 1] {
            expr pt = as_target[bt_find[f.value]];
            expr pk = read_text[cache_path[pt, cstr_addr[".kind"]]];
            if[pk == 0 || cstr_eq[pk, "exe"] == 0] {
                err_cstr["sigc: image part "];
                err_cstr[cstr_at[pt.name]];
                err_cstr[" is not a linked program\n"];
                return 4;
            };
            expr po: cstr = cstr_at[bt_field[pt, cstr_addr["out"]]];
            expr pb       = cstr_addr[cat2[po, ".bin"]];
            expr av       = vec_new[];
            vec_push[av, cstr_at[objcopy]];
            vec_push[av, "-O"];
            vec_push[av, "binary"];
            vec_push[av, po];
            vec_push[av, cstr_at[pb]];
            if[drv_run[av, cstr_at[0], 0] != 0] {
                return 4;
            };
            expr bin = read_file[pb];
            drv_unlink[pb];
            if[bin == 0] {
                return 4;
            };
            buf_mem[all, buf_data[bin], buf_len[bin]];
            limit[buf_len[all] % 512 != 0] {
                buf_byte[all, 0];
            };
        };
    };
    mkdir_parents[img];
    if[write_file[cstr_at[img], all] != 0] {
        return 4;
    };
    write_text[cache_path[t, cstr_addr[".kind"]], "image"];
    say[cstr_addr[cat3["  ", cstr_at[t.name], cat3[": image ", rel_path[img], "\n"]]]];
    return 0;
}

// the logs of failed targets already printed, and their targets: a target
// that failed with the same log (std for two architectures, say) names the
// first instead of printing every error again
const BT_MAX_FAILED: i64  = 64;
mut G_bt_failed_log: i64  = 0;
mut G_bt_failed_name: i64 = 0;
mut G_bt_nfailed: i64     = 0;

// the target whose failed log was the same as log, or 0
func bt_same_failure[log: i64] return[i64] {
    @unsafe {
        if[log == 0 || buf_len[log] == 0] {
            return 0;
        };
        mut i: i64 = 0;
        limit[i < G_bt_nfailed][i +%= 1] {
            expr old = deref[bitcast[G_bt_failed_log +% i *% 8, rawptr], i64];
            if[mem_eq[buf_data[old], buf_len[old], cstr_at[buf_data[log]], buf_len[log]] == 1] {
                return deref[bitcast[G_bt_failed_name +% i *% 8, rawptr], i64];
            };
        };
        if[G_bt_failed_log == 0] {
            fe_perm_begin[];
            set G_bt_failed_log = fe_alloc[BT_MAX_FAILED *% 8];
            fe_perm_end[];
            set G_bt_failed_name = fe_alloc[BT_MAX_FAILED *% 8];
        };
        if[G_bt_nfailed < BT_MAX_FAILED] {
            set deref[bitcast[G_bt_failed_log +% G_bt_nfailed *% 8, rawptr], i64]  = log;
            set deref[bitcast[G_bt_failed_name +% G_bt_nfailed *% 8, rawptr], i64] = 0;
            set G_bt_nfailed += 1;
        };
        return 0;
    };
}

// the decimal number at p, or 0
func bt_num[p: i64] return[i64] {
    mut v: i64 = 0;
    mut q: i64 = p;
    limit[byte_of[q] >= '0' as i64 && byte_of[q] <= '9' as i64][q +%= 1] {
        set v = v *% 10 +% byte_of[q] -% 48;
    };
    return v;
}

// a failed child's errors, for the summary: the first line of its summary
// box (`│ U unique errors across P locations`) when it printed one, else one
// per error banner in the log
func bt_count_log[log: i64] {
    if[log == 0] {
        zork_target_failed[0, 0];
        return;
    };
    expr d            = buf_data[log];
    expr n            = buf_len[log];
    expr key: cstr    = " unique error";
    expr across: cstr = " across ";
    mut banners: i64  = 0;
    mut i: i64        = 0;
    limit[i < n][i +%= 1] {
        if[i > 0 && i +% 13 <= n && mem_eq[d +% i, 13, key, 13] == 1] {
            // the number before it
            mut j: i64 = i;
            limit[j > 0 && byte_at[d, j -% 1] >= '0' as i64 && byte_at[d, j -% 1] <= '9' as i64][j -%= 1] {};
            expr u     = bt_num[d +% j];
            mut k: i64 = i +% 13;
            limit[k +% 8 <= n && mem_eq[
                d +% k,
                8,
                across,
                8,
            ] == 0 && byte_at[d, k] != '\n' as i64][k +%= 1] {};
            mut pl: i64 = u;
            if[k +% 8 <= n && mem_eq[d +% k, 8, across, 8] == 1] {
                set pl = bt_num[d +% k +% 8];
            };
            zork_target_failed[u, pl];
            return;
        };
        if[i +% 8 <= n && mem_eq[d +% i, 8, "] error[", 8] == 1] {
            set banners += 1;
        };
    };
    zork_target_failed[banners, banners];
}

/*
 * a child's log without its Zork summary box: the parent's own box counts
 * the child's errors (bt_count_log reads them from the box first), so one
 * box closes the build. The box runs from a line starting `╭─ Zork ` (or
 * `+- Zork ` in ASCII) through the next line starting `╰` (or `+`).
 */
func bt_without_summary[log: i64] return[i64] {
    @unsafe {
        expr d               = buf_data[log];
        expr n               = buf_len[log];
        expr out             = buf_new[n +% 1];
        expr top: cstr       = "╭─ Zork ";
        expr top_ascii: cstr = "+- Zork ";
        expr tn              = cstr_len[top];
        mut inbox: i64       = 0;
        mut i: i64           = 0;
        limit[i < n] {
            mut e: i64 = line_end[d, n, i];
            if[e < n] {
                set e +%= 1;
            };
            expr len = e -% i;
            if[inbox == 0 && ((len >= tn && mem_eq[d +% i, tn, top, tn] == 1) || (len >= 8 && mem_eq[d +% i, 8, top_ascii, 8] == 1))] {
                set inbox = 1;
            } elif[inbox == 1] {
                expr c = deref[bitcast[d +% i, rawptr], u8] as i64;
                if[c == 43 || (len >= 3 && mem_eq[d +% i, 3, "╰", 3] == 1)] {
                    set inbox = 0;
                };
            } else {
                buf_mem[out, d +% i, len];
            };
            set i = e;
        };
        return out;
    };
}

// a finished child: its log, then its result
export func bt_done[t: ptr[build_target], status: i64] return[i64] {
    @unsafe {
        expr name: cstr = cstr_at[t.name];
        expr log        = read_file[cache_path[t, cstr_addr[".log"]]];
        mut same: i64   = 0;
        if[status != 0] {
            set same = bt_same_failure[log];
            if[same == 0 && G_bt_nfailed > 0
                && deref[bitcast[G_bt_failed_name +% (G_bt_nfailed -% 1) *% 8, rawptr], i64] == 0] {
                set deref[bitcast[G_bt_failed_name +% (G_bt_nfailed -% 1) *% 8, rawptr], i64] = cstr_addr[name];
            };
        };
        // what this process holds came first
        zork_flush[];
        if[log != 0 && same == 0] {
            out_buf[1, bt_without_summary[log]];
        };
        if[status != 0] {
            expr m = buf_new[96];
            buf_cstr[m, "Build target '"];
            buf_cstr[m, name];
            buf_cstr[m, "' failed (exit "];
            buf_int[m, status];
            buf_cstr[m, ")"];
            if[same == 0] {
                bt_count_log[log];
            } else {
                zork_target_failed[0, 0];
            };
            if[same != 0] {
                buf_cstr[m, " with the same errors as '"];
                buf_cstr[m, cstr_at[same]];
                buf_cstr[m, "'"];
            };
            zork_report[PH_DRIVER, "D048", cstr_at[buf_cstr_copy[m]], 0 -% 1, 0];
            zork_flush[];
            return 1;
        };
        fe_syscall[
            SYS_RENAME,
            cstr_at[cache_path[t, cstr_addr[".deps.new"]]],
            cache_path[t, cstr_addr[".deps"]],
            0,
            0,
            0,
        ];
        expr kind = read_text[cache_path[t, cstr_addr[".kind"]]];
        expr b    = buf_new[128];
        buf_cstr[b, "  "];
        buf_cstr[b, cstr_at[t.name]];
        expr out = bt_field[t, cstr_addr["out"]];
        if[kind != 0 && cstr_eq[kind, "lib"] == 1] {
            // a library's artifact is its manifest (book 24.5)
            buf_cstr[b, ": library "];
            mut art: i64 = cstr_addr[cat2[cstr_at[out], ".lib"]];
            // a package's (sigc build --lib) is libN.manifest
            if[ends_with[out, ".lib"] == 1 || ends_with[out, ".manifest"] == 1] {
                set art = out;
            };
            buf_cstr[b, rel_path[art]];
        } else {
            buf_cstr[b, ": program "];
            buf_cstr[b, rel_path[out]];
        };
        buf_cstr[b, " ("];
        buf_cstr[b, triple_of[bt_field[t, cstr_addr["arch"]]]];
        buf_cstr[b, ", "];
        buf_cstr[b, cstr_at[bt_field[t, cstr_addr["mode"]]]];
        buf_cstr[b, ")\n"];
        out_buf[1, b];
        expr k: cstr = cstr_at[bt_key[t]];
        if[k != null] {
            write_text[cache_path[t, cstr_addr[".key"]], k];
        };
        return 0;
    };
}

export func st_cache[s: ptr[build_step], ext: i64] return[i64] {
    expr b = buf_new[96];
    buf_cstr[b, rec_dir[]];
    buf_cstr[b, "step/"];
    buf_cstr[b, cstr_at[s.target.name]];
    buf_byte[b, 47];
    buf_int[b, s.index];
    buf_cstr[b, cstr_at[ext]];
    return buf_cstr_copy[b];
}

// the command line, for messages
export func st_line[s: ptr[build_step]] return[i64] {
    expr b     = buf_new[256];
    expr av    = s.argv;
    mut i: i64 = 0;
    limit[i < vec_len[av]][i +%= 1] {
        if[i > 0] {
            buf_byte[b, 32];
        };
        buf_cstr[b, rel_path[vec_at[av, i]]];
    };
    return buf_cstr_copy[b];
}

// the command for an error message: in full when short, else the program,
// its first two arguments, how many were left out, and the trailing options
// (`-o out` and the like), which say the most about what it was doing
export func st_short[s: ptr[build_step]] return[i64] {
    @unsafe {
        expr av = s.argv;
        expr n  = vec_len[av];
        if[n <= 10] {
            return st_line[s];
        };
        // the tail: from the first option among the last ten arguments
        mut tail: i64 = n -% 3;
        mut k: i64    = n -% 10;
        limit[k < n][k +%= 1] {
            if[k > 3 && deref[bitcast[vec_at[av, k], rawptr], u8] as i64 == 45] {
                set tail = k;
                break;
            };
        };
        expr b     = buf_new[256];
        mut i: i64 = 0;
        limit[i < 3][i +%= 1] {
            if[i > 0] {
                buf_byte[b, 32];
            };
            buf_cstr[b, rel_path[vec_at[av, i]]];
        };
        buf_cstr[b, " ... ("];
        buf_int[b, tail -% 3];
        buf_cstr[b, " more arguments) ..."];
        set i = tail;
        limit[i < n][i +%= 1] {
            buf_byte[b, 32];
            buf_cstr[b, rel_path[vec_at[av, i]]];
        };
        return buf_cstr_copy[b];
    };
}

mut G_hostarch: i64 = 0; // host_arch, once asked

/*
 * the host's architecture: a child `uname -m` (under qemu-user this
 * process would see the emulated one). Its output goes to a file of this
 * process's own: processes that ask at once (sigc test jobs) once shared
 * one, and a reader that caught it half-written took the host for x86_64
 */
export func host_arch[] return[cstr] {
    if[G_hostarch != 0] {
        return cstr_at[G_hostarch];
    };
    set G_hostarch = cstr_addr["x86_64"];
    expr av        = vec_new[];
    vec_push[av, "uname"];
    vec_push[av, "-m"];
    fe_syscall[SYS_MKDIR, cat2[".sigma-cache", ""], 493, 0, 0, 0];
    expr f: cstr = cat2[".sigma-cache/host.", cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]]];
    if[drv_run[av, f, 0] == 0] {
        expr h = read_text[cstr_addr[f]];
        if[h != 0] {
            if[cstr_eq[h, "arm64"] == 1] {
                set G_hostarch = cstr_addr["aarch64"];
            } elif[cstr_eq[h, "x86_64"] == 1 || cstr_eq[h, "aarch64"] == 1 || cstr_eq[h, "riscv64"] == 1] {
                set G_hostarch = h;
            };
        };
    };
    drv_unlink[cstr_addr[f]];
    return cstr_at[G_hostarch];
}

// the sigc target name for this machine (amd64, arm64 or rv64)
export func host_target[] return[cstr] {
    expr h = cstr_addr[host_arch[]];
    if[cstr_eq[h, "aarch64"] == 1] {
        return "arm64";
    };
    if[cstr_eq[h, "riscv64"] == 1] {
        return "rv64";
    };
    return "amd64";
}

export func cpu_count[] return[i64] {
    // SIGMA_JOBS caps the default -j: a parent runner (gates.sh, sigc
    // test -j) already fans out, so its child compiles must not each take
    // every CPU again
    expr ev = drv_getenv["SIGMA_JOBS"];
    if[ev != 0] {
        mut v: i64 = 0;
        mut k: i64 = 0;
        limit[k < 6][k +%= 1] {
            expr c = byte_at[ev, k];
            if[c < 48 || c > 57] {
                set k = 6;
            } else {
                set v = v * 10 + (c - 48);
            };
        };
        if[v > 0] {
            return v;
        };
    };
    expr mask = fe_alloc[128];
    expr r    = fe_syscall[SYS_SCHED_GETAFFINITY, cstr_at[0], 128, mask, 0, 0];
    if[r <= 0] {
        return 4;
    };
    mut n: i64 = 0;
    mut i: i64 = 0;
    limit[i < r][i +%= 1] {
        mut x: i64 = byte_at[mask, i];
        limit[x != 0] {
            set n += x & 1;
            set x = x >> 1;
        };
    };
    if[n < 1] {
        return 1;
    };
    return n;
}

/*
 * the default -j for one program's modules: on a CPU with fast and slow
 * cores (big.LITTLE, sysfs cpu_capacity), the fast ones only. A module
 * compile on a little core takes ~4x as long, and the chain of modules a
 * build waits on (std.crypto.x509 -> tls -> http) landed there: a cold
 * build of a large example project on 4+4 cores took 7.3 s with -j 8, 6.4 s with
 * -j 4, on 25% less CPU. Elsewhere, or with SIGMA_JOBS set, cpu_count
 */
export func unit_default_jobs[] return[i64] {
    expr all = cpu_count[];
    if[drv_getenv["SIGMA_JOBS"] != 0] {
        return all;
    };
    expr mask = fe_alloc[128];
    expr r    = fe_syscall[SYS_SCHED_GETAFFINITY, cstr_at[0], 128, mask, 0, 0];
    if[r <= 0] {
        return all;
    };
    expr caps   = fe_alloc[r *% 64 +% 8];
    mut hi: i64 = 0;
    mut i: i64  = 0;
    limit[i < r *% 8][i +%= 1] {
        mut c: i64 = 0 -% 1;
        if[((byte_at[mask, i >> 3] >> (i & 7)) & 1) == 1] {
            expr t = read_text[cstr_addr[cat3["/sys/devices/system/cpu/cpu", cstr_at[int_text[i]], "/cpu_capacity"]]];
            if[t == 0] {
                return all;
            };
            set c      = 0;
            mut k: i64 = 0;
            limit[byte_at[t, k] >= 48 && byte_at[t, k] <= 57][k +%= 1] {
                set c = c * 10 + (byte_at[t, k] - 48);
            };
            if[c > hi] {
                set hi = c;
            };
        };
        @unsafe {
            set deref[bitcast[caps +% i *% 8, rawptr], i64] = c;
        };
    };
    mut fast: i64 = 0;
    set i         = 0;
    limit[i < r *% 8][i +%= 1] {
        @unsafe {
            if[deref[bitcast[caps +% i *% 8, rawptr], i64] *% 2 >= hi] {
                set fast +%= 1;
            };
        };
    };
    if[fast < 1 || fast >= all] {
        return all;
    };
    return fast;
}

// sigc --build [file | dir]: change to the build file's directory -> the
// file's name there, or 0 (reported)
export func drv_build_file[arg: i64] return[i64] {
    mut bf: cstr = cstr_at[arg];
    if[bf == null] {
        set bf = "build.sig";
    } elif[dir_exists[cstr_addr[bf]] == 1] {
        set bf = cat2[bf, "/build.sig"];
    };
    expr full = cstr_addr[path_abs[bf]];
    if[path_exists[full] == 0] {
        zork_reason["build-file-missing"];
        zork_what[bf];
        zork_report[PH_DRIVER, "D041", cat2["No build file ", bf], 0 -% 1, 0];
        return 0;
    };
    expr dir = path_dir[full];
    fe_syscall[SYS_CHDIR, dir, 0, 0, 0, 0];
    proj_reset_cwd[];
    fe_syscall[SYS_MKDIR, cat2[".sigma-cache", ""], 493, 0, 0, 0];
    mkdir_parents[cstr_addr[rec_dir[]]];
    return full +% cstr_len[dir];
}

export func drv_host[] return[i64] {
    return cstr_addr[host_arch[]];
}

// a manifest's path field: as it is, or below dir when relative
func bt_rel_path[dir: cstr, p: i64, n: i64] return[i64] {
    if[cstr_len[dir] == 0 || byte_of[p] == '/' as i64] {
        return fe_cstr_of[p, n];
    };
    return cstr_addr[cat2[dir, cstr_at[fe_cstr_of[p, n]]]];
}

// a library target's output is a manifest of module interfaces and objects
// in the module cache (lines of name, source, .sigi, .o, tab-separated): it
// is whole only while those files are there. 1 for any other kind.
export func bt_output_whole[t: ptr[build_target]] return[i64] {
    expr kind = read_text[cache_path[t, cstr_addr[".kind"]]];
    if[kind == 0 || cstr_eq[kind, "lib"] == 0] {
        return 1;
    };
    expr out = bt_field[t, cstr_addr["out"]];
    if[out == 0] {
        return 1;
    };
    // the manifest is out.lib unless out already ends so (bt_done)
    mut art: i64 = cstr_addr[cat2[cstr_at[out], ".lib"]];
    // a package's manifest (sigc build --lib): its paths are relative to it
    mut rel: cstr = "";
    if[ends_with[out, ".lib"] == 1] {
        set art = out;
    } elif[ends_with[out, ".manifest"] == 1] {
        set art = out;
        set rel = path_dir[out];
    };
    expr f = read_file[art];
    if[f == 0] {
        return 0;
    };
    expr p     = buf_data[f];
    expr n     = buf_len[f];
    mut i: i64 = 0;
    limit[i < n] {
        expr j = line_end[p, n, i];
        if[j > i && byte_at[p, i] != '#' as i64] {
            // the fields after the second tab are paths
            mut k: i64    = i;
            mut tabs: i64 = 0;
            mut st: i64   = i;
            limit[k <= j][k +%= 1] {
                if[k == j || byte_at[p, k] == 9] {
                    if[tabs >= 2 && k > st && path_exists[bt_rel_path[rel, p +% st, k -% st]] == 0] {
                        return 0;
                    };
                    set tabs += 1;
                    set st = k +% 1;
                };
            };
        };
        set i = j +% 1;
    };
    return 1;
}

/*
 * execute the plan G_plan for the targets named in want (all when empty)
 * B2a (handoff): the query processes' state. The plan's targets; the tools'
 * identity for keys; the failed-log registry, which bt_done consults for the
 * "same errors as" note, loaded from and recorded to the driver's file.
 */
export func bt_all[] return[i64] {
    return G_bts;
}

export func bt_query_init[] {
    set G_toolsid = cstr_addr[drv_tools_id[]];
}

export func bt_failed_count[] return[i64] {
    return G_bt_nfailed;
}

// name and log path (both C strings) of each failed log the driver recorded
export func bt_failed_load[name: cstr, logp: cstr] {
    expr log = read_file[cstr_addr[logp]];
    if[log == 0] {
        return;
    };
    expr idx = G_bt_nfailed;
    if[bt_same_failure[log] == 0 && G_bt_nfailed > idx] {
        @unsafe {
            set deref[bitcast[G_bt_failed_name +% idx *% 8, rawptr], i64] = cstr_addr[name];
        };
    };
}
