/*
 * features/build/handoff — sigc's side of the plan executor (B2a).
 *
 * The executor is std::build's driver (std/build/driver.sig): it schedules
 * the targets and steps, prints the progress block, runs the children and
 * keeps the cache state. sigc does the rest, in two parts:
 *
 *   handoff_dump   writes the selected plan as a text dump for the driver:
 *                  the targets and steps, with the facts only sigc knows
 *                  (argv, cache paths, the command's resolved program).
 *                  One record per line, fields tab-separated; a variable
 *                  field is a count followed by its items.
 *   handoff_query  answers the questions that need sigc's own state, one
 *                  process per question: a target's cache key, a boot
 *                  image, a finished target's result (its log, errors and
 *                  record), a Zork error report, and the closing summary.
 *
 * Query processes load the plan the dump came from (.sigma-cache/plan), so
 * keys and results are the in-process executor's.
 */

use[PH_DRIVER from defs];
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
    cstr_addr,
    cstr_at,
    cstr_eq,
    err_cstr,
    fe_cstr_of,
    out_buf,
    read_file,
    write_file,
    from rt
];
use[
    as_field,
    as_step,
    as_target,
    bt_all,
    bt_done,
    bt_failed_count,
    bt_failed_load,
    bt_field,
    bt_find,
    bt_image,
    bt_key,
    bt_output_whole,
    bt_query_init,
    bt_select,
    build_target,
    cache_path,
    plan_load,
    st_cache,
    st_line,
    st_short,
    triple_of,
    from sigma::compiler::features::build::schedule
];
use[
    zork_error_count,
    zork_flush,
    zork_report,
    zork_set_no_summary,
    zork_summary,
    zork_total,
    zork_total_add,
    from sigma::zork::zork
];
use[project_toml from sigma::compiler::driver::toml];
use[profile_debug, profile_opt from sigma::compiler::driver::settings];
use[drv_mem_room_mb, drv_tools_id, drv_which from sigma::compiler::driver::driver];
use[cat3, rel_path, vec_at, vec_len, vec_new, vec_push from util];
use[cli_argv_at from sigma::compiler::cli::args];
use[build_env_init from sigma::compiler::features::build::project];
use[drv_host from sigma::compiler::features::build::schedule];

// field k (0 = the tag, 1 = the version, 2 = the build file, 3 = the host) of the dump's
// header line, as a C string address; 0 when there is no such field
func header_field[p: i64, n: i64, k: i64] return[i64] {
    mut field: i64 = 0;
    mut start: i64 = 0;
    mut i: i64     = 0;
    limit[i <= n] {
        if[i == n || byte_at[p, i] == 9 || byte_at[p, i] == 10] {
            if[field == k] {
                return fe_cstr_of[p +% start, i -% start];
            };
            if[i == n || byte_at[p, i] == 10] {
                return 0;
            };
            set field += 1;
            set start = i +% 1;
        };
        set i += 1;
    };
    return 0;
}

// the plan the query processes load, and the driver's record files
const DUMP_FILE: cstr = ".sigma-cache/build/dump";
const PLAN_FILE: cstr = ".sigma-cache/plan";

// a C string, or "-" for an absent one (so every dump field is present)
func or_dash[p: i64] return[cstr] {
    if[p == 0] {
        return "-";
    };
    return cstr_at[p];
}

// a number's decimal digits as text, into b
func put_int[b: i64, v: i64] {
    buf_int[b, v];
}

// the value of the decimal text s (a C string), or 0
func parse_int[s: cstr] return[i64] {
    mut v: i64 = 0;
    mut i: i64 = 0;
    limit[i < cstr_len_of[s]][i +%= 1] {
        expr c = byte_of_str[s, i];
        if[c < 48 || c > 57] {
            break;
        };
        set v = v *% 10 +% c -% 48;
    };
    return v;
}

// the steps of the plan in dump order (targets in plan order, steps in theirs)
func all_steps[] return[i64] {
    expr out   = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[bt_all[]]][i +%= 1] {
        expr t     = as_target[vec_at[bt_all[], i]];
        mut j: i64 = 0;
        limit[j < vec_len[t.steps]][j +%= 1] {
            vec_push[out, cstr_at[vec_at[t.steps, j]]];
        };
    };
    return out;
}

// the number of the step with handle h in steps, or -1
func step_number[steps: i64, h: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < vec_len[steps]][i +%= 1] {
        if[vec_at[steps, i] == h] {
            return i;
        };
    };
    return 0 -% 1;
}

// a list, as one field: its count, then each item after a unit separator (0x1f),
// which no argument or path holds (a tab can be inside one: a per-file option)
func put_list[b: i64, xs: i64] {
    buf_int[b, vec_len[xs]];
    mut k: i64 = 0;
    limit[k < vec_len[xs]][k +%= 1] {
        buf_byte[b, 31];
        buf_cstr[b, cstr_at[vec_at[xs, k]]];
    };
}

// a number as C text, for a list of numbers (the waits)
func num_text[v: i64] return[cstr] {
    expr b = buf_new[24];
    buf_int[b, v];
    return cstr_at[buf_cstr_copy[b]];
}

// a target's dependencies, by name, as one list (the driver computes the library
// arguments from them: the manifests are the plan's own paths)
func put_deps[b: i64, t: ptr[build_target]] {
    expr ns    = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[t.deps]][i +%= 1] {
        vec_push[ns, cstr_at[as_target[vec_at[t.deps, i]].name]];
    };
    put_list[b, ns];
}

// a target's plan fields as one list: key, value and extra for each, in order
func put_fields[b: i64, t: ptr[build_target]] {
    expr fl    = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[t.fields]][i +%= 1] {
        expr f = as_field[vec_at[t.fields, i]];
        vec_push[fl, cstr_at[f.key]];
        if[f.value == 0] {
            vec_push[fl, ""];
        } else {
            vec_push[fl, cstr_at[f.value]];
        };
        if[f.extra == 0] {
            vec_push[fl, ""];
        } else {
            vec_push[fl, cstr_at[f.extra]];
        };
    };
    put_list[b, fl];
}

/*
 * the dump of the selected plan, written to dumpf. Selection is as the
 * executor made it: every target when want is empty, else those named and
 * their dependencies. A target that is not in the plan is the executor's
 * error (exit 2). Returns 0 when the dump is written.
 */
export func handoff_dump[dumpf: cstr, want: i64, bname: i64] return[i64] {
    mut i: i64 = 0;
    if[vec_len[want] == 0] {
        limit[i < vec_len[bt_all[]]][i +%= 1] {
            set as_target[vec_at[bt_all[], i]].selected = 1;
        };
    } else {
        limit[i < vec_len[want]][i +%= 1] {
            expr t = bt_find[vec_at[want, i]];
            if[t == 0] {
                err_cstr["sigc --build: no target "];
                err_cstr[cstr_at[vec_at[want, i]]];
                err_cstr[" in "];
                err_cstr[cstr_at[bname]];
                err_cstr["\n"];
                return 2;
            };
            bt_select[as_target[t]];
        };
    };
    expr steps = all_steps[];
    expr b     = buf_new[65536];
    // the header: the build file as given and the host, which the query processes
    // need to set up their build state as the runner did (build_env_init)
    buf_cstr[b, "sigc-build-dump\t1\t"];
    buf_cstr[b, cstr_at[bname]];
    buf_byte[b, 9];
    buf_cstr[b, cstr_at[drv_host[]]];
    buf_byte[b, 10];
    set i = 0;
    limit[i < vec_len[bt_all[]]][i +%= 1] {
        expr t   = as_target[vec_at[bt_all[], i]];
        expr img = bt_field[t, cstr_addr["image"]];
        buf_cstr[b, "T\t"];
        buf_cstr[b, cstr_at[t.name]];
        buf_byte[b, 9];
        put_int[b, t.level];
        buf_byte[b, 9];
        put_int[b, t.selected];
        buf_byte[b, 9];
        put_int[b, vec_len[t.steps]];
        buf_byte[b, 9];
        if[img == 0] {
            buf_byte[b, 48];
        } else {
            buf_byte[b, 49];
        };
        buf_byte[b, 9];
        buf_cstr[b, or_dash[bt_field[t, cstr_addr["out"]]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[cache_path[t, cstr_addr[".log"]]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[cache_path[t, cstr_addr[".key"]]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[cache_path[t, cstr_addr[".kind"]]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[cache_path[t, cstr_addr[".deps"]]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[cache_path[t, cstr_addr[".deps.new"]]]];
        buf_byte[b, 9];
        // arch, triple and mode belong to compile targets (an image or a command
        // target has none), and so does the argv: the executor reads them only there
        expr arch = bt_field[t, cstr_addr["arch"]];
        // arch, triple and mode belong to compile targets (an image or a command
        // target has none); the plan fields come last, as one list, for the driver
        // to map onto the compiler's flags (a compile's argv is the driver's)
        expr arch = bt_field[t, cstr_addr["arch"]];
        if[arch == 0] {
            buf_cstr[b, "-\t-\t-\t0\t0"];
        } else {
            buf_cstr[b, cstr_at[arch]];
            buf_byte[b, 9];
            buf_cstr[b, triple_of[arch]];
            buf_byte[b, 9];
            buf_cstr[b, or_dash[bt_field[t, cstr_addr["mode"]]]];
            buf_byte[b, 9];
            put_fields[b, t];
            buf_byte[b, 9];
            put_deps[b, t];
        };
        buf_byte[b, 10];
    };
    set i = 0;
    limit[i < vec_len[steps]][i +%= 1] {
        expr s = as_step[vec_at[steps, i]];
        buf_cstr[b, "S\t"];
        put_int[b, i];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[s.target.name]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[st_line[s]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[st_short[s]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[st_cache[s, cstr_addr[".log"]]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[st_cache[s, cstr_addr[".key"]]]];
        buf_byte[b, 9];
        buf_cstr[b, or_dash[drv_which[cstr_at[vec_at[s.argv, 0]]]]];
        buf_byte[b, 9];
        put_list[b, s.argv];
        buf_byte[b, 9];
        put_list[b, s.ins];
        buf_byte[b, 9];
        put_list[b, s.outs];
        buf_byte[b, 9];
        // waits (the step numbers) and tools (name, then kind file): lists too
        mut waits  = vec_new[];
        mut k: i64 = 0;
        limit[k < vec_len[s.waits]][k +%= 1] {
            vec_push[waits, num_text[step_number[steps, vec_at[s.waits, k]]]];
        };
        put_list[b, waits];
        buf_byte[b, 9];
        mut tools = vec_new[];
        set k     = 0;
        limit[k < vec_len[s.tools]][k +%= 1] {
            expr tt = as_target[bt_find[vec_at[s.tools, k]]];
            vec_push[tools, cstr_at[vec_at[s.tools, k]]];
            vec_push[tools, cstr_at[cache_path[tt, cstr_addr[".kind"]]]];
        };
        put_list[b, tools];
        buf_byte[b, 10];
    };
    if[write_file[dumpf, b] != 0] {
        err_cstr["sigc --build: cannot write the build dump\n"];
        return 1;
    };
    return 0;
}

// print a number on stdout, then a newline
func say_text_int[v: i64] {
    expr b = buf_new[32];
    buf_int[b, v];
    buf_byte[b, 10];
    out_buf[1, b];
}

// print a C string on stdout, as the executor's own lines are
func say_text[s: cstr] {
    expr b = buf_new[256];
    buf_cstr[b, s];
    out_buf[1, b];
}

// read a file of C-string lines into buf -> its text, or 0 when missing
func read_text_of[path: cstr] return[i64] {
    return read_file[cstr_addr[path]];
}

// the failed-log registry the driver keeps: lines "name<TAB>log path", one
// per failed log, in the order they were recorded
func load_failed[path: cstr] {
    expr f = read_text_of[path];
    if[f == 0] {
        return;
    };
    expr p     = buf_data[f];
    expr n     = buf_len[f];
    mut i: i64 = 0;
    limit[i < n] {
        mut e: i64   = i;
        mut tab: i64 = 0 -% 1;
        limit[e < n && deref_c[p +% e] != 10][e +%= 1] {
            if[tab < 0 && deref_c[p +% e] == 9] {
                set tab = e;
            };
        };
        if[tab > i] {
            expr name = cstr_at[fe_cstr_of[p +% i, tab -% i]];
            expr lp   = cstr_at[fe_cstr_of[p +% tab +% 1, e -% tab -% 1]];
            bt_failed_load[name, lp];
        };
        set i = e +% 1;
    };
}

// one byte of a C string
func deref_c[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], u8] as i64;
    };
}

// one byte of a C string at index i
func byte_of_str[s: cstr, i: i64] return[i64] {
    return deref_c[cstr_addr[s] +% i];
}

// the length of a C string
func cstr_len_of[s: cstr] return[i64] {
    mut i: i64 = 0;
    limit[byte_of_str[s, i] != 0][i +%= 1] {};
    return i;
}

// append text to the file at path (created when missing)
func append_file[path: cstr, text: cstr] {
    expr old = read_text_of[path];
    expr b   = buf_new[512];
    if[old != 0] {
        buf_mem[b, buf_data[old], buf_len[old]];
    };
    buf_cstr[b, text];
    write_file[path, b];
}

// the Zork totals this process made, as one line of five numbers, to the
// driver's counts file
func record_counts[path: cstr] {
    expr b     = buf_new[128];
    mut k: i64 = 0;
    limit[k < 5][k +%= 1] {
        if[k > 0] {
            buf_byte[b, 32];
        };
        put_int[b, zork_total[k]];
    };
    buf_byte[b, 10];
    append_file[path, cstr_at[buf_cstr_copy[b]]];
}

// the driver's counts file: each line's five numbers added into the totals
func load_totals[path: cstr] {
    expr f = read_text_of[path];
    if[f == 0] {
        return;
    };
    expr p     = buf_data[f];
    expr n     = buf_len[f];
    mut i: i64 = 0;
    mut k: i64 = 0;
    limit[i < n] {
        mut e: i64 = i;
        limit[e < n && deref_c[p +% e] != 32 && deref_c[p +% e] != 10][e +%= 1] {};
        if[e > i] {
            zork_total_add[k, parse_int[cstr_at[fe_cstr_of[p +% i, e -% i]]]];
        };
        set k += 1;
        if[deref_c[p +% e] == 10 || e >= n] {
            set k = 0;
        };
        set i = e +% 1;
    };
}

// the plan the query processes work on, with the tools' identity -> 1, or
// 0 when there is no plan
func load_query_plan[] return[i64] {
    expr pb = read_text_of[PLAN_FILE];
    if[pb == 0] {
        err_cstr["sigc build-query: no plan at .sigma-cache/plan\n"];
        return 0;
    };
    // the build state the runner set up: the build file and the host, from the dump's header
    expr dh = read_text_of[DUMP_FILE];
    if[dh != 0] {
        build_env_init[header_field[buf_data[dh], buf_len[dh], 2], header_field[buf_data[dh], buf_len[dh], 3]];
    };
    plan_load[pb];
    bt_query_init[];
    return 1;
}

/*
 * sigc build-query OP ARG... (the driver's questions; see the module comment):
 *   key T                  the target's cache key (nothing when uncacheable)
 *   whole T                1 when all of a library's outputs are there
 *   image T                build the boot image of T; its exit status
 *   done T STATUS FAILED COUNTS
 *                          a finished child (bt_done's output and result);
 *                          FAILED gets the failed log, COUNTS the totals
 *   report CODE MSG COUNTS a Zork error for a step, shown now; totals to COUNTS
 *   summary COUNTS         the closing Zork summary from every totals line
 */
export func handoff_query[argc: i64, argv: i64] return[i64] {
    expr verb = cstr_addr[cli_argv_at[argv, 2]];
    // only the summary query prints the closing summary; the others leave it to the driver
    if[cstr_eq[verb, "summary"] == 0] {
        zork_set_no_summary[1];
    };
    if[cstr_eq[verb, "summary"] == 1] {
        load_totals[cli_argv_at[argv, 3]];
        zork_flush[];
        zork_summary[0];
        // this process's exit would print the same summary again
        zork_set_no_summary[1];
        return 0;
    };
    if[cstr_eq[verb, "report"] == 1] {
        zork_report[PH_DRIVER, cli_argv_at[argv, 3], cli_argv_at[argv, 4], 0 -% 1, 0];
        zork_flush[];
        record_counts[cli_argv_at[argv, 5]];
        return 0;
    };
    if[cstr_eq[verb, "check"] == 1] {
        // the key and the whole check in one process: "KEY TAB WHOLE"
        if[load_query_plan[] == 0] {
            return 2;
        };
        expr ct = bt_find[cstr_addr[cli_argv_at[argv, 3]]];
        if[ct == 0] {
            return 2;
        };
        expr cb = buf_new[256];
        expr ck = bt_key[as_target[ct]];
        if[ck != 0] {
            buf_cstr[cb, cstr_at[ck]];
        };
        buf_byte[cb, 9];
        if[bt_output_whole[as_target[ct]] == 1] {
            buf_byte[cb, 49];
        } else {
            buf_byte[cb, 48];
        };
        buf_byte[cb, 10];
        out_buf[1, cb];
        return 0;
    };
    if[cstr_eq[verb, "tools"] == 1] {
        // the tools identity: the provenance of a compile names it, and the keys hash it
        say_text[drv_tools_id[]];
        say_text["\n"];
        return 0;
    };
    if[cstr_eq[verb, "profile"] == 1] {
        // a build mode's options, "-O2 -g" (book 24.2, [profile.NAME])
        expr t  = project_toml[];
        expr md = cstr_addr[cli_argv_at[argv, 3]];
        say_text[cstr_at[profile_opt[t, md]]];
        if[profile_debug[t, md] == 1] {
            say_text[" -g"];
        };
        say_text["\n"];
        return (zork_error_count[] > 0) as i64;
    };
    if[cstr_eq[verb, "room"] == 1] {
        say_text_int[drv_mem_room_mb[]];
        return 0;
    };
    if[cstr_eq[verb, "rel"] == 1] {
        say_text[rel_path[cstr_addr[cli_argv_at[argv, 3]]]];
        say_text["\n"];
        return 0;
    };
    if[load_query_plan[] == 0] {
        return 2;
    };
    expr tname: cstr = cli_argv_at[argv, 3];
    expr t           = bt_find[cstr_addr[tname]];
    if[t == 0] {
        err_cstr["sigc build-query: no target "];
        err_cstr[tname];
        err_cstr["\n"];
        return 2;
    };
    expr tt = as_target[t];
    if[cstr_eq[verb, "key"] == 1] {
        expr k = bt_key[tt];
        if[k != 0] {
            say_text[cstr_at[k]];
            say_text["\n"];
        };
        return 0;
    };
    if[cstr_eq[verb, "whole"] == 1] {
        if[bt_output_whole[tt] == 1] {
            say_text["1\n"];
        } else {
            say_text["0\n"];
        };
        return 0;
    };
    if[cstr_eq[verb, "image"] == 1] {
        return bt_image[tt];
    };
    if[cstr_eq[verb, "done"] == 1] {
        expr status = parse_int[cli_argv_at[argv, 4]];
        expr failed = cli_argv_at[argv, 5];
        load_failed[failed];
        expr before = bt_failed_count[];
        expr r      = bt_done[tt, status];
        if[r != 0 && bt_failed_count[] > before] {
            append_file[failed, cat3[tname, "\t", cstr_at[cache_path[tt, cstr_addr[".log"]]]]];
            append_file[failed, "\n"];
        };
        record_counts[cli_argv_at[argv, 6]];
        return r;
    };
    return 2;
}
