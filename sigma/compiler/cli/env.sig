/*
 * compiler/cli/env.sig — `sig env`, `sig targets` and `sig version`.
 *
 *   sig env [--json]       the toolchain's version, paths and host target;
 *                          --json is one object for editors (editors/)
 *   sig targets [--json]   the architectures -t accepts
 *   sig version            the version number alone
 *   sig init [--lib] [NAME] a new package from sigma/templates/init/
 */

use[drv_getenv, drv_libdir, drv_root, drv_run, drv_self, drv_tool, drv_which from sigma::compiler::driver::driver];
use[host_target from sigma::compiler::core::hooks];
use[DT_DIR, SYS_MKDIR from defs];
use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_len,
    buf_new,
    byte_at,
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
use[cat2, cat3, dir_entries, dirent_kind, dirent_name, vec_at, vec_len, vec_new, vec_push from util];
use[path_abs from sigma::compiler::driver::toml];

const VERSION: cstr = "0.1";

// a JSON string: quotes, backslashes and control bytes escaped
func json_str[b: i64, s: cstr] {
    buf_byte[b, 34];
    expr p     = cstr_addr[s];
    mut i: i64 = 0;
    limit[byte_at[p, i] != 0][i +%= 1] {
        expr c = byte_at[p, i];
        if[c == 34 || c == 92] {
            buf_byte[b, 92];
            buf_byte[b, c];
        } elif[c < 32] {
            buf_cstr[b, "\\u00"];
            buf_byte[b, byte_at[cstr_addr["0123456789abcdef"], c >> 4]];
            buf_byte[b, byte_at[cstr_addr["0123456789abcdef"], c & 15]];
        } else {
            buf_byte[b, c];
        };
    };
    buf_byte[b, 34];
}

// one `key value` line, or one `"key": "value"` member
func field[b: i64, json: i64, first: i64, key: cstr, val: cstr] {
    if[json == 1] {
        if[first == 0] {
            buf_cstr[b, ",\n"];
        };
        buf_cstr[b, "  "];
        json_str[b, key];
        buf_cstr[b, ": "];
        json_str[b, val];
        return;
    };
    buf_cstr[b, key];
    mut n: i64 = cstr_len[key];
    limit[n < 11][n +%= 1] {
        buf_byte[b, 32];
    };
    buf_cstr[b, val];
    buf_byte[b, 10];
}

// an environment variable's value, else the default
func env_or[name: cstr, dflt: cstr] return[cstr] {
    expr v = drv_getenv[name];
    if[v != 0 && byte_at[v, 0] != 0] {
        return cstr_at[v];
    };
    return dflt;
}

func want_json[argc: i64, argv: i64, cmd: cstr] return[i64] {
    mut json: i64 = 0;
    mut k: i64    = 2;
    limit[k < argc][k +%= 1] {
        @unsafe {
            expr a = cstr_at[deref[bitcast[argv + k * 8, ptr[i64]]]];
            if[cstr_eq[cstr_addr[a], "--json"] != 1] {
                err_cstr[cat3["sig ", cmd, ": unknown argument: "]];
                err_cstr[a];
                err_cstr["\n"];
                return 2;
            };
            set json = 1;
        };
    };
    return json;
}

export func env_cli[argc: i64, argv: i64] return[i64] {
    expr json = want_json[argc, argv, "env"];
    if[json == 2] {
        return 2;
    };
    expr root = drv_root[];
    expr b    = buf_new[1024];
    if[json == 1] {
        buf_cstr[b, "{\n"];
    };
    field[b, json, 1, "version", VERSION];
    field[b, json, 0, "exe", drv_self[]];
    field[b, json, 0, "root", root];
    field[b, json, 0, "lib_dir", drv_libdir[]];
    field[b, json, 0, "runtime", drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]];
    field[b, json, 0, "std_cache", drv_tool["SIGMA_STD_CACHE", ".sigma-cache/std/"]];
    field[b, json, 0, "cache", env_or["SIGMA_CACHE", ".sigma-cache"]];
    field[b, json, 0, "target", host_target[]];
    field[b, json, 0, "targets", "amd64 arm64 rv64 arm32"];
    if[json == 1] {
        buf_cstr[b, "\n}\n"];
    };
    out_buf[1, b];
    return 0;
}

// the C cross compiler sig cc links with for a target, or "-"
func cross_cc[gnu: cstr, musl: cstr] return[cstr] {
    if[drv_which[gnu] != 0] {
        return gnu;
    };
    if[drv_which[musl] != 0] {
        return musl;
    };
    return "-";
}

func target_row[b: i64, json: i64, first: i64, host: cstr, arch: cstr, bits: cstr, abi: cstr, cc: cstr] {
    if[json == 1] {
        if[first == 0] {
            buf_cstr[b, ",\n"];
        };
        buf_cstr[b, "  {\"arch\": "];
        json_str[b, arch];
        buf_cstr[b, ", \"ptr_bits\": "];
        buf_cstr[b, bits];
        buf_cstr[b, ", \"abi\": "];
        json_str[b, abi];
        buf_cstr[b, ", \"cc\": "];
        json_str[b, cc];
        buf_cstr[b, ", \"host\": "];
        if[cstr_eq[cstr_addr[arch], host] == 1] {
            buf_cstr[b, "true}"];
        } else {
            buf_cstr[b, "false}"];
        };
        return;
    };
    expr cells = [arch, bits, abi, cc];
    expr width = [8, 6, 12, 0];
    mut c: i64 = 0;
    limit[c < 4][c +%= 1] {
        buf_cstr[b, cells[c]];
        mut n: i64 = cstr_len[cells[c]];
        limit[n < width[c]][n +%= 1] {
            buf_byte[b, 32];
        };
    };
    if[cstr_eq[cstr_addr[arch], host] == 1] {
        buf_cstr[b, "  (host)"];
    };
    buf_byte[b, 10];
}

export func targets_cli[argc: i64, argv: i64] return[i64] {
    expr json = want_json[argc, argv, "targets"];
    if[json == 2] {
        return 2;
    };
    expr host = host_target[];
    expr b    = buf_new[1024];
    if[json == 1] {
        buf_cstr[b, "[\n"];
    } else {
        buf_cstr[b, "ARCH    PTR   ABI         C CROSS COMPILER\n"];
    };
    target_row[b, json, 1, host, "amd64", "64", "sysv", cross_cc["x86_64-linux-gnu-gcc", "x86_64-linux-musl-gcc"]];
    target_row[b, json, 0, host, "arm64", "64", "aapcs64", cross_cc["aarch64-linux-gnu-gcc", "aarch64-linux-musl-gcc"]];
    target_row[b, json, 0, host, "rv64", "64", "lp64d", cross_cc["riscv64-linux-gnu-gcc", "riscv64-linux-musl-gcc"]];
    target_row[
        b,
        json,
        0,
        host,
        "arm32",
        "32",
        "aapcs-vfp",
        cross_cc["arm-linux-gnueabihf-gcc", "arm-linux-musleabihf-gcc"],
    ];
    if[json == 1] {
        buf_cstr[b, "\n]\n"];
    };
    out_buf[1, b];
    return 0;
}

export func version_cli[] return[i64] {
    expr b = buf_new[16];
    buf_cstr[b, VERSION];
    buf_byte[b, 10];
    out_buf[1, b];
    return 0;
}

/*
 * sig init [--lib] [--no-git] [NAME | .]: a new package from
 * <root>/sigma/templates/init/bin/ (or lib/), folders that look like what
 * they make; every {{name}} becomes the package's name. With no NAME (or .)
 * the working directory is the package and its name; with NAME, the
 * directory NAME is made. Files that already exist are left alone. Outside
 * a git work tree, git init runs too (unless --no-git); inside one, no
 * nested repository is made.
 */
func init_copy[src: cstr, dst: cstr, name: cstr] return[i64] {
    expr es     = dir_entries[cstr_addr[src]];
    mut rc: i64 = 0;
    if[es == 0] {
        return 1;
    };
    mut i: i64 = 0;
    limit[i < vec_len[es]][i +%= 1] {
        expr e  = vec_at[es, i];
        expr nm = dirent_name[e];
        expr s  = cat3[src, "/", nm];
        expr d  = cat3[dst, "/", nm];
        if[dirent_kind[e] == DT_DIR] {
            fe_syscall[SYS_MKDIR, d, 493, 0, 0, 0];
            set rc |= init_copy[s, d, name];
        } elif[path_exists[cstr_addr[d]] == 1] {
            err_cstr[cat3["sig init: ", d, " exists, left as is\n"]];
        } else {
            expr in = read_file[cstr_addr[s]];
            if[in == 0] {
                return 1;
            };
            expr out   = buf_new[buf_len[in] +% 64];
            expr p     = buf_data[in];
            expr n     = buf_len[in];
            mut k: i64 = 0;
            limit[k < n][k +%= 1] {
                if[k +% 8 <= n && mem_eq[p +% k, 8, "{{name}}", 8] == 1] {
                    buf_cstr[out, name];
                    set k +%= 7;
                } else {
                    buf_byte[out, byte_at[p, k]];
                };
            };
            if[write_file[d, out] != 0] {
                err_cstr[cat3["sig init: cannot write ", d, "\n"]];
                return 1;
            };
        };
    };
    return rc;
}

// is abs (no trailing '/') inside a git work tree: a .git in it or above
func in_git[abs: i64] return[i64] {
    mut n: i64 = cstr_len[cstr_at[abs]];
    limit[n > 0] {
        if[path_exists[cstr_addr[cat2[cstr_at[fe_cstr_of[abs, n]], "/.git"]]] == 1] {
            return 1;
        };
        set n -%= 1;
        limit[n > 0 && byte_at[abs, n] != 47][n -%= 1] {};
    };
    return path_exists[cstr_addr["/.git"]];
}

export func init_cli[argc: i64, argv: i64] return[i64] {
    mut dir: cstr  = ".";
    mut kind: cstr = "bin";
    mut git: i64   = 1;
    mut k: i64     = 2;
    limit[k < argc][k +%= 1] {
        @unsafe {
            expr a = cstr_at[deref[bitcast[argv + k * 8, ptr[i64]]]];
            if[cstr_eq[cstr_addr[a], "--lib"] == 1] {
                set kind = "lib";
            } elif[cstr_eq[cstr_addr[a], "--bin"] == 1] {
                set kind = "bin";
            } elif[cstr_eq[cstr_addr[a], "--no-git"] == 1] {
                set git = 0;
            } elif[byte_at[cstr_addr[a], 0] == 45 || cstr_eq[cstr_addr[dir], "."] == 0] {
                err_cstr["usage: sig init [--lib] [--no-git] [NAME | .]\n"];
                return 2;
            } else {
                set dir = a;
            };
        };
    };
    fe_syscall[SYS_MKDIR, dir, 493, 0, 0, 0];
    if[dir_exists[cstr_addr[dir]] != 1] {
        err_cstr[cat3["sig init: cannot make ", dir, "\n"]];
        return 1;
    };
    // the name: the absolute directory's last part
    expr abs   = cstr_addr[path_abs[dir]];
    mut n: i64 = cstr_len[cstr_at[abs]];
    limit[n > 1 && byte_at[abs, n -% 1] == 47][n -%= 1] {};
    mut s: i64 = n;
    limit[s > 0 && byte_at[abs, s -% 1] != 47][s -%= 1] {};
    expr name = cstr_at[fe_cstr_of[abs +% s, n -% s]];
    expr tmpl = cat3[drv_root[], "sigma/templates/init/", kind];
    if[init_copy[tmpl, dir, name] != 0] {
        err_cstr[cat3["sig init: cannot read the template ", tmpl, "\n"]];
        return 1;
    };
    if[git == 1 && in_git[fe_cstr_of[abs, n]] == 0 && drv_which["git"] != 0] {
        expr av = vec_new[];
        vec_push[av, "git"];
        vec_push[av, "init"];
        vec_push[av, "-q"];
        vec_push[av, dir];
        drv_run[av, cstr_at[0], 0];
    };
    expr b = buf_new[256];
    if[cstr_eq[cstr_addr[kind], "lib"] == 1] {
        buf_cstr[b, cat3["Created library package '", name, "'\n"]];
        buf_cstr[b, "Run 'sig build' to package it or 'sig test' to test it.\n"];
    } else {
        buf_cstr[b, cat3["Created binary package '", name, "'\n"]];
        buf_cstr[b, "Run 'sig build' or 'sig run src/main.sig' to compile.\n"];
    };
    out_buf[1, b];
    return 0;
}
