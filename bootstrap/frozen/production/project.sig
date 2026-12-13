// compiler/production/project.sig — the project layer (book 18.6, 24.3-24.9, 28.2.1).
//
//   - SIGMA.toml: a reader for the TOML subset project files use, and
//     project root discovery: the nearest SIGMA.toml at or above a
//     module's directory is that module's root (nested roots, book 18.6);
//     the root module falls back to the one found from the working
//     directory (or --root).
//   - build.sig (sigc --build, book 24.3-24.8): the build file is parsed
//     like any Sigma file and evaluated here. Each `build name { ... }`
//     body runs as comptime code: properties, the compile / link / include
//     actions, functions, conditionals and loops. The result is the build
//     graph, checked (D043-D046) and kept as a plan that the driver
//     (driver.sig) executes target by target, dependencies first.
//
// Plan format (one record per line, fields separated by a tab):
//   plan 1
//   target NAME LEVEL         LEVEL = 1 + the deepest dependency's level
//   src PATH                  the target's sources, absolute
//   out PATH | arch amd64|arm64|rv64 | os linux|baremetal
//   mode debug|release|size|profile | freestanding 0|1 | runtime sigma|none
//   link 1 (link[] was called) | entry SYM | lib NAME | libc 1
//   script PATH | section NAME ADDRESS
//   incdir DIR | dep NAME | image PATH | part NAME
//   end

declare op[project_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

// build values: [kind, a, b, c]
const[int][BV_VOID] = 0;
const[int][BV_INT] = 1;       // a = value
const[int][BV_STR] = 2;       // a = data, b = length
const[int][BV_BOOL] = 3;      // a = 0 / 1
const[int][BV_SYM] = 4;       // a bare name (x86_64, linux, release): a, b
const[int][BV_LIST] = 5;      // a = items (value pointers), b = count, c = capacity
const[int][BV_TARGET] = 6;    // a = target record

// target record
const[int][TG_NAME] = 0;
const[int][TG_LEN] = 8;
const[int][TG_NODE] = 16;     // the build declaration (or the image's part property)
const[int][TG_PROPS] = 24;    // property list head
const[int][TG_SRCS] = 32;     // compile[...] sources (BV_LIST)
const[int][TG_INCS] = 40;     // include[...] directories (BV_LIST)
const[int][TG_LINKED] = 48;   // link[] was called
const[int][TG_SECS] = 56;     // link { section ... } entries (BV_LIST of nodes)
const[int][TG_STATE] = 64;    // 0 new, 1 evaluating, 2 evaluated
const[int][TG_LEVEL] = 72;
const[int][TG_VISIT] = 80;    // graph walk: 0 new, 1 on the path, 2 done
const[int][TG_DEPS] = 88;     // resolved dependencies (BV_LIST of BV_TARGET)
const[int][TG_PARTS] = 96;    // image parts (BV_LIST of BV_TARGET)
const[int][TG_IMPLICIT] = 104; // an image part made from a source path
const[int][TG_STEPS] = 112;    // run[...] steps (BV_LIST of steps), 0 for none (24.6.1)
// a step: +0 command (BV_LIST), +8 inputs, +16 outputs (BV_LIST of BV_STR), +24 node
const[int][SP_SIZE] = 32;
const[int][TG_SIZE] = 128;

// property record: [name, length, value, node, next]
const[int][PR_SIZE] = 40;

// variable record: [name, length, value, mutable, next]
const[int][VR_SIZE] = 40;

const[int][STEP_LIMIT] = 2000000;

// ── paths ───────────────────────────────────────────────────────────────

expr[G_cwd] = 0;

// after a chdir (sigc --build)
declare func[proj_reset_cwd()] return[void] {
    op set[G_cwd] = 0;
}

declare func[proj_cwd()] return[ptr] {
    if[G_cwd == 0] {
        op set[G_cwd] = fe_getcwd[];
    };
    return G_cwd;
}

// path_abs(p): p made absolute against the working directory, with "."
// and ".." components and repeated slashes removed
declare func[path_abs(p[ptr])] return[ptr] {
    expr[b] = buf_new[256];
    if[deref[p] != 47] {
        eval buf_cstr[b, proj_cwd[]];
        eval buf_byte[b, 47];
    };
    eval buf_cstr[b, p];
    return path_norm[buf_cstr_copy[b]];
}

declare func[path_norm(p[ptr])] return[ptr] {
    expr[n] = cstr_len[p];
    expr[out] = fe_alloc[n + 2];
    mut expr[o] = 0;
    mut expr[i] = 0;
    if[deref[p] == 47] {
        op set[deref[out]] = 47;
        op set[o] = 1;
    };
    limit[][i < n][] {
        limit[][i < n && deref[p + i] == 47][i += 1] { };
        if[i >= n] {
            break;
        };
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 47][j += 1] { };
        expr[len] = j - i;
        if[len == 1 && deref[p + i] == 46] {
            // "."
        } elif[len == 2 && deref[p + i] == 46 && deref[p + i + 1] == 46 && o > 1] {
            // "..": drop the last component
            op set[o] -= 1;
            limit[][o > 1 && deref[out + o - 1] != 47][o -= 1] { };
            if[o == 1 && deref[out] != 47] {
                op set[o] = 0;
            };
        } else {
            if[o > 0 && deref[out + o - 1] != 47] {
                op set[deref[out + o]] = 47;
                op set[o] += 1;
            };
            eval fe_copy[out + o, p + i, len];
            op set[o] += len;
        };
        op set[i] = j;
    };
    // drop a trailing slash (but keep "/")
    if[o > 1 && deref[out + o - 1] == 47] {
        op set[o] -= 1;
    };
    op set[deref[out + o]] = 0;
    return out;
}

// the directory of an absolute path, with its trailing slash
declare func[path_dir(p[ptr])] return[ptr] {
    mut expr[n] = cstr_len[p];
    limit[][n > 0 && deref[p + n - 1] != 47][n -= 1] { };
    return fe_cstr_of[p, n];
}

// dir + rel (rel taken as is when it is absolute)
declare func[path_join(dir[ptr], rel[ptr])] return[ptr] {
    if[deref[rel] == 47] {
        return path_norm[rel];
    };
    expr[b] = buf_new[256];
    eval buf_cstr[b, dir];
    if[buf_len[b] > 0 && deref[buf_data[b] + buf_len[b] - 1] != 47] {
        eval buf_byte[b, 47];
    };
    eval buf_cstr[b, rel];
    return path_abs[buf_cstr_copy[b]];
}

// ── SIGMA.toml ──────────────────────────────────────────────────────────
// toml record: [entries head, source id or -1, directory (with '/'), path,
//   text, length]. The file becomes a diagnostic source only when one is
//   reported: source ids double as module ids (NSRC), so registering it
//   up front would shift every module loaded after it.
// entry: [full key "table.key", kind, value data, value length, pos, next]
//   kind 1 string (decoded), 2 bool, 3 integer, 4 array, 5 inline table,
//   6 other (dates, floats: the raw text)

expr[G_tomls] = 0;      // the SIGMA.toml files read: [dir, toml or 0, next]
expr[G_tdata] = 0;      // the file being read
expr[G_tlen] = 0;
expr[G_tpos] = 0;
expr[G_trec] = 0;
expr[G_tline] = 1;
expr[G_tlstart] = 0;
expr[G_terr] = 0;

declare func[toml_error(msg[ptr])] return[void] {
    if[G_terr == 1] {
        return;
    };
    op set[G_terr] = 1;
    expr[b] = buf_new[96];
    eval buf_cstr[b, "Invalid SIGMA.toml: "];
    eval buf_cstr[b, msg];
    eval diag_report[PH_DRIVER, "D047", buf_cstr_copy[b], toml_sid[G_trec], (G_tline << 24) | (G_tpos - G_tlstart + 1)];
}

declare func[tc()] return[int] {
    if[G_tpos >= G_tlen] {
        return 0;
    };
    return deref[G_tdata + G_tpos];
}

declare func[tc_at(k[int])] return[int] {
    if[G_tpos + k >= G_tlen] {
        return 0;
    };
    return deref[G_tdata + G_tpos + k];
}

declare func[t_skip_ws()] return[void] {
    limit[][tc[] == 32 || tc[] == 9][] {
        op set[G_tpos] += 1;
    };
}

// skip whitespace, newlines and comments (inside arrays and tables)
declare func[t_skip_all()] return[void] {
    limit[][][] {
        expr[c] = tc[];
        if[c == 32 || c == 9 || c == 13] {
            op set[G_tpos] += 1;
        } elif[c == 10] {
            op set[G_tpos] += 1;
            op set[G_tline] += 1;
            op set[G_tlstart] = G_tpos;
        } elif[c == 35] {
            limit[][tc[] != 10 && tc[] != 0][] {
                op set[G_tpos] += 1;
            };
        } else {
            return;
        };
    };
}

declare func[t_bare(c[int])] return[int] {
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c == 45] {
        return 1;
    };
    return 0;
}

// a quoted string at the current position -> its decoded text in b
declare func[t_string(b[ptr])] return[int] {
    expr[q] = tc[];
    if[q == 39] {
        op set[G_tpos] += 1;
        limit[][tc[] != 39][] {
            if[tc[] == 10 || tc[] == 0] {
                eval toml_error["unterminated string"];
                return 0;
            };
            eval buf_byte[b, tc[]];
    op set[G_tpos] += 1;
        };
        op set[G_tpos] += 1;
        return 1;
    };
    op set[G_tpos] += 1;
    limit[][tc[] != 34][] {
        expr[c] = tc[];
        if[c == 10 || c == 0] {
            eval toml_error["unterminated string"];
            return 0;
        };
        if[c == 92] {
            op set[G_tpos] += 1;
            expr[e] = tc[];
            if[e == 110] {
                eval buf_byte[b, 10];
            } elif[e == 116] {
                eval buf_byte[b, 9];
            } elif[e == 114] {
                eval buf_byte[b, 13];
            } elif[e == 34 || e == 92] {
                eval buf_byte[b, e];
            } else {
                eval toml_error["unsupported escape in a string"];
                return 0;
            };
        } else {
            eval buf_byte[b, c];
        };
        op set[G_tpos] += 1;
    };
    op set[G_tpos] += 1;
    return 1;
}

// a key (bare or quoted, dotted) appended to b
declare func[t_key(b[ptr])] return[int] {
    limit[][][] {
        eval t_skip_ws[];
        expr[c] = tc[];
        if[c == 34 || c == 39] {
            if[t_string[b] == 0] {
                return 0;
            };
        } elif[t_bare[c] == 1] {
            limit[][t_bare[tc[]] == 1][] {
                eval buf_byte[b, tc[]];
    op set[G_tpos] += 1;
            };
        } else {
            eval toml_error["expected a key"];
            return 0;
        };
        eval t_skip_ws[];
        if[tc[] != 46] {
            return 1;
        };
        op set[G_tpos] += 1;
        eval buf_byte[b, 46];
    };
    return 1;
}

// skip a balanced [...] or {...} value (strings and comments respected)
declare func[t_skip_group()] return[int] {
    mut expr[depth] = 0;
    limit[][][] {
        expr[c] = tc[];
        if[c == 0] {
            eval toml_error["unclosed array or table"];
            return 0;
        };
        if[c == 34 || c == 39] {
            expr[junk] = buf_new[16];
            if[t_string[junk] == 0] {
                return 0;
            };
        } elif[c == 35 || c == 10] {
            eval t_skip_all[];
        } else {
            if[c == 91 || c == 123] {
                op set[depth] += 1;
            };
            if[c == 93 || c == 125] {
                op set[depth] -= 1;
            };
            op set[G_tpos] += 1;
            if[depth == 0] {
                return 1;
            };
        };
    };
    return 1;
}

// the toml file's diagnostic source id, registered on first use
declare func[toml_sid(t[ptr])] return[int] {
    if[qword[t + 8] < 0] {
        op set[qword[t + 8]] = diag_add_source[qword[t + 24], qword[t + 32], qword[t + 40]];
    };
    return qword[t + 8];
}

declare func[toml_parse(path[ptr], src[ptr])] return[ptr] {
    expr[t] = fe_alloc[48];
    op set[qword[t + 8]] = 0 - 1;
    op set[qword[t + 24]] = path;
    op set[qword[t + 32]] = buf_data[src];
    op set[qword[t + 40]] = buf_len[src];
    op set[G_trec] = t;
    op set[G_tdata] = buf_data[src];
    op set[G_tlen] = buf_len[src];
    op set[G_tpos] = 0;
    op set[G_tline] = 1;
    op set[G_tlstart] = 0;
    op set[G_terr] = 0;
    mut expr[table] = fe_alloc[8];
    mut expr[tail] = 0;
    limit[][G_terr == 0][] {
        eval t_skip_all[];
        expr[c] = tc[];
        if[c == 0] {
            break;
        };
        if[c == 91] {
            // [table] / [[array of tables]]
            op set[G_tpos] += 1;
            mut expr[dbl] = 0;
            if[tc[] == 91] {
                op set[G_tpos] += 1;
                op set[dbl] = 1;
            };
            expr[tb] = buf_new[32];
            if[t_key[tb] == 0] {
                break;
            };
            if[tc[] != 93 || (dbl == 1 && tc_at[1] != 93)] {
                eval toml_error["expected ']' after the table name"];
                break;
            };
            op set[G_tpos] += 1 + dbl;
            op set[table] = buf_cstr_copy[tb];
        } else {
            expr[kb] = buf_new[32];
            if[deref[table] != 0] {
                eval buf_cstr[kb, table];
                eval buf_byte[kb, 46];
            };
            expr[kpos] = (G_tline << 24) | (G_tpos - G_tlstart + 1);
            if[t_key[kb] == 0] {
                break;
            };
            if[tc[] != 61] {
                eval toml_error["expected '=' after the key"];
                break;
            };
            op set[G_tpos] += 1;
            eval t_skip_ws[];
            expr[e] = fe_alloc[48];
            op set[qword[e]] = buf_cstr_copy[kb];
            op set[qword[e + 32]] = kpos;
            expr[v] = tc[];
            expr[vstart] = G_tpos;
            if[v == 34 || v == 39] {
                expr[vb] = buf_new[32];
                if[t_string[vb] == 0] {
                    break;
                };
                op set[qword[e + 8]] = 1;
                op set[qword[e + 16]] = buf_cstr_copy[vb];
                op set[qword[e + 24]] = buf_len[vb];
            } elif[v == 91 || v == 123] {
                if[t_skip_group[] == 0] {
                    break;
                };
                op set[qword[e + 8]] = 4;
                if[v == 123] {
                    op set[qword[e + 8]] = 5;
                };
                op set[qword[e + 16]] = fe_cstr_of[G_tdata + vstart, G_tpos - vstart];
                op set[qword[e + 24]] = G_tpos - vstart;
            } else {
                limit[][tc[] != 0 && tc[] != 10 && tc[] != 35 && tc[] != 32 && tc[] != 9 && tc[] != 13][] {
                    op set[G_tpos] += 1;
                };
                expr[vn] = G_tpos - vstart;
                if[vn == 0] {
                    eval toml_error["expected a value"];
                    break;
                };
                op set[qword[e + 16]] = fe_cstr_of[G_tdata + vstart, vn];
                op set[qword[e + 24]] = vn;
                if[range_is[G_tdata + vstart, vn, "true"] == 1 || range_is[G_tdata + vstart, vn, "false"] == 1] {
                    op set[qword[e + 8]] = 2;
                } else {
                    op set[qword[e + 8]] = 3;
                    mut expr[k] = 0;
                    limit[][k < vn][k += 1] {
                        expr[d] = deref[G_tdata + vstart + k];
                        if[(d < 48 || d > 57) && d != 95] {
                            if[k != 0 || (d != 43 && d != 45)] {
                                op set[qword[e + 8]] = 6;
                            };
                        };
                    };
                };
            };
            eval t_skip_ws[];
            if[tc[] == 35] {
                limit[][tc[] != 10 && tc[] != 0][] {
                    op set[G_tpos] += 1;
                };
            };
            if[tc[] == 13] {
                op set[G_tpos] += 1;
            };
            if[tc[] != 10 && tc[] != 0] {
                eval toml_error["expected the end of the line after the value"];
                break;
            };
            if[tail == 0] {
                op set[qword[t]] = e;
            } else {
                op set[qword[tail + 40]] = e;
            };
            op set[tail] = e;
        };
    };
    return t;
}

// the entry for "table.key", or 0
declare func[toml_get(t[ptr], key[ptr])] return[ptr] {
    if[t == 0] {
        return 0;
    };
    mut expr[e] = qword[t];
    limit[][e != 0][] {
        if[cstr_eq[qword[e], key] == 1] {
            return e;
        };
    op set[e] = qword[e + 40];
    };
    return 0;
}

// a string setting, or 0; D047 when the key holds another kind of value
declare func[toml_str(t[ptr], key[ptr])] return[ptr] {
    expr[e] = toml_get[t, key];
    if[e == 0] {
        return 0;
    };
    if[qword[e + 8] != 1] {
        expr[b] = buf_new[64];
        eval buf_cstr[b, "Invalid SIGMA.toml: "];
        eval buf_cstr[b, key];
        eval buf_cstr[b, " must be a string"];
        eval diag_report[PH_DRIVER, "D047", buf_cstr_copy[b], toml_sid[t], qword[e + 32]];
        return 0;
    };
    return qword[e + 16];
}

// the SIGMA.toml in dir (with its trailing '/'), read once; 0 if none
declare func[toml_in_dir(dir[ptr])] return[ptr] {
    mut expr[c] = G_tomls;
    limit[][c != 0][] {
        if[cstr_eq[qword[c], dir] == 1] {
            return qword[c + 8];
        };
    op set[c] = qword[c + 16];
    };
    expr[b] = buf_new[128];
    eval buf_cstr[b, dir];
    eval buf_cstr[b, "SIGMA.toml"];
    expr[path] = buf_cstr_copy[b];
    mut expr[t] = 0;
    expr[src] = read_file[path];
    if[src != 0] {
        op set[t] = toml_parse[path, src];
        op set[qword[t + 16]] = dir;
        op set[qword[t + 24]] = path;
        eval fe_note_input[path];
    };
    expr[cell] = fe_alloc[24];
    op set[qword[cell]] = dir;
    op set[qword[cell + 8]] = t;
    op set[qword[cell + 16]] = G_tomls;
    op set[G_tomls] = cell;
    return t;
}

// the nearest SIGMA.toml at or above the directory dir (absolute), or 0
declare func[toml_find_up(dir[ptr])] return[ptr] {
    mut expr[d] = dir;
    limit[][][] {
        expr[t] = toml_in_dir[d];
        if[t != 0] {
            return t;
        };
        expr[n] = cstr_len[d];
        if[n <= 1] {
            return 0;
        };
        // the parent: drop the last component of ".../a/"
        mut expr[k] = n - 1;
        limit[][k > 0 && deref[d + k - 1] != 47][k -= 1] { };
        if[k == 0] {
            return 0;
        };
        op set[d] = fe_cstr_of[d, k];
    };
    return 0;
}

// ── project roots ───────────────────────────────────────────────────────

expr[G_proj] = 0;        // the project's SIGMA.toml (--root, or found from the working directory)
expr[G_proj_set] = 0;

// --root DIR: the directory holding the project's SIGMA.toml (book 24.12)
declare func[project_set_root(dir[ptr])] return[void] {
    expr[b] = buf_new[128];
    eval buf_cstr[b, path_abs[dir]];
    if[deref[buf_data[b] + buf_len[b] - 1] != 47] {
        eval buf_byte[b, 47];
    };
    op set[G_proj] = toml_in_dir[buf_cstr_copy[b]];
    op set[G_proj_set] = 1;
    if[G_proj == 0] {
        expr[m] = buf_new[96];
        eval buf_cstr[m, "--root: no SIGMA.toml in "];
        eval buf_cstr[m, dir];
        eval diag_report[PH_DRIVER, "D039", buf_cstr_copy[m], 0 - 1, 0];
    };
}

declare func[project_toml()] return[ptr] {
    if[G_proj_set == 0] {
        op set[G_proj_set] = 1;
        expr[b] = buf_new[128];
        eval buf_cstr[b, proj_cwd[]];
        eval buf_byte[b, 47];
        op set[G_proj] = toml_find_up[path_norm_dir[buf_cstr_copy[b]]];
    };
    return G_proj;
}

// "/a/b/" stays "/a/b/" after normalizing ("/" for the root)
declare func[path_norm_dir(d[ptr])] return[ptr] {
    expr[p] = path_norm[d];
    expr[b] = buf_new[128];
    eval buf_cstr[b, p];
    if[buf_len[b] == 0 || deref[buf_data[b] + buf_len[b] - 1] != 47] {
        eval buf_byte[b, 47];
    };
    return buf_cstr_copy[b];
}

// the SIGMA.toml that governs the module at path: the nearest one at or
// above its directory (nested roots, book 18.6), else the project's
declare func[module_toml(path[ptr])] return[ptr] {
    expr[t] = toml_find_up[path_dir[path_abs[path]]];
    if[t != 0] {
        return t;
    };
    return project_toml[];
}

// the module's project root directory (with '/'), or 0 without a SIGMA.toml
declare func[module_root_dir(path[ptr])] return[ptr] {
    expr[t] = module_toml[path];
    if[t == 0] {
        return 0;
    };
    return qword[t + 16];
}

// the global mode (book 18.2.4): [sigma] mode, or [build] mode (24.2)
declare func[toml_mode(t[ptr])] return[ptr] {
    mut expr[m] = toml_str[t, "sigma.mode"];
    if[m == 0] {
        op set[m] = toml_str[t, "build.mode"];
    };
    if[m == 0] {
        return 0;
    };
    if[cstr_eq[m, "classic"] == 0 && cstr_eq[m, "mixed"] == 0 && cstr_eq[m, "functional"] == 0] {
        expr[e] = toml_get[t, "sigma.mode"];
        mut expr[pos] = 0;
        if[e != 0] {
            op set[pos] = qword[e + 32];
        } else {
            op set[pos] = qword[toml_get[t, "build.mode"] + 32];
        };
        eval diag_report[PH_DRIVER, "D047", "Invalid SIGMA.toml: mode is \"classic\", \"mixed\" or \"functional\"", toml_sid[t], pos];
        return 0;
    };
    return m;
}

// a module without its own mode[...] takes the global mode of its root
declare func[project_apply_mode(prog[ptr], path[ptr])] return[void] {
    expr[t] = module_toml[path];
    if[t == 0] {
        return;
    };
    expr[m] = toml_mode[t];
    if[m == 0] {
        return;
    };
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        if[qword[it] == N_MODE] {
            return;
        };
    op set[it] = qword[it + NNEXT];
    };
    expr[n] = fe_alloc[NODE_SIZE];
    op set[qword[n]] = N_MODE;
    op set[qword[n + NSRC]] = qword[prog + NSRC];
    op set[qword[n + NA]] = m;
    op set[qword[n + NB]] = cstr_len[m];
    op set[qword[n + NNEXT]] = qword[prog + NA];
    op set[qword[prog + NA]] = n;
}

// a GNU triple (book 30.2) -> amd64 / arm64 / rv64, or 0
declare func[triple_target(tr[ptr])] return[ptr] {
    expr[n] = cstr_len[tr];
    if[n >= 6 && mem_eq[tr, 6, "x86_64", 6] == 1] {
        return "amd64";
    };
    if[n >= 7 && mem_eq[tr, 7, "aarch64", 7] == 1] {
        return "arm64";
    };
    if[n >= 7 && mem_eq[tr, 7, "riscv64", 7] == 1] {
        return "rv64";
    };
    // arm32: the 32-bit ARM target (4-byte pointers); only the frontend
    // half exists so far, so it stops at sigIL (-S)
    if[n >= 4 && mem_eq[tr, 4, "arm-", 4] == 1] {
        return "arm32";
    };
    if[cstr_eq[tr, "amd64"] == 1 || cstr_eq[tr, "arm64"] == 1 || cstr_eq[tr, "rv64"] == 1 || cstr_eq[tr, "arm32"] == 1] {
        return tr;
    };
    return 0;
}

// the configured target ([sigma] target / [build] target), checked
declare func[toml_target(t[ptr])] return[ptr] {
    mut expr[key] = "sigma.target";
    mut expr[tr] = toml_str[t, key];
    if[tr == 0] {
        op set[key] = "build.target";
        op set[tr] = toml_str[t, key];
    };
    if[tr == 0] {
        return 0;
    };
    expr[tg] = triple_target[tr];
    if[tg == 0 || (cstr_len[tr] > 6 && contains[tr, "linux"] == 0)] {
        expr[m] = buf_new[96];
        eval buf_cstr[m, "Unsupported target "];
        eval buf_cstr[m, tr];
        eval buf_cstr[m, ": sigil targets x86_64-, aarch64- and riscv64-linux-gnu"];
        eval diag_report[PH_DRIVER, "D046", buf_cstr_copy[m], toml_sid[t], qword[toml_get[t, key] + 32]];
        return 0;
    };
    return tg;
}

declare func[contains(s[ptr], w[ptr])] return[int] {
    expr[n] = cstr_len[s];
    expr[m] = cstr_len[w];
    mut expr[i] = 0;
    limit[][i + m <= n][i += 1] {
        if[mem_eq[s + i, m, w, m] == 1] {
            return 1;
        };
    };
    return 0;
}

// "O2" / "-O2" -> the sigil flag (-Os: sigil has no size level, -O1)
declare func[opt_flag(o[ptr])] return[ptr] {
    mut expr[p] = o;
    if[deref[p] == 45] {
        op set[p] = p + 1;
    };
    if[cstr_eq[p, "O0"] == 1] { return "-O0"; };
    if[cstr_eq[p, "O1"] == 1] { return "-O1"; };
    if[cstr_eq[p, "O2"] == 1] { return "-O2"; };
    if[cstr_eq[p, "O3"] == 1] { return "-O2"; };
    if[cstr_eq[p, "Os"] == 1] { return "-O1"; };
    return 0;
}

// ── input files (sigc --deps) ──────────────────────────────────

expr[G_inputs] = 0;      // [path, next]
expr[G_nocache] = 0;     // a C input (use header, internc): not cached

declare func[fe_note_input(path[ptr])] return[void] {
    expr[c] = fe_alloc[16];
    op set[qword[c]] = path;
    op set[qword[c + 8]] = G_inputs;
    op set[G_inputs] = c;
}

declare func[fe_note_nocache()] return[void] {
    op set[G_nocache] = 1;
}

// every file the compilation read, one absolute path per line; a header
// or internc block makes the line "!nocache" (their C includes are not tracked)
declare func[write_deps(outp[ptr])] return[int] {
    expr[b] = buf_new[1024];
    if[G_nocache == 1] {
        eval buf_cstr[b, "!nocache\n"];
    };
    mut expr[c] = G_inputs;
    limit[][c != 0][] {
        eval buf_cstr[b, path_abs[qword[c]]];
        eval buf_byte[b, 10];
    op set[c] = qword[c + 8];
    };
    return write_file[outp, b];
}

// ── build values ────────────────────────────────────────────────────────

expr[G_void] = 0;

declare func[bv_new(k[int], a[int], b[int])] return[ptr] {
    expr[v] = fe_alloc[32];
    op set[qword[v]] = k;
    op set[qword[v + 8]] = a;
    op set[qword[v + 16]] = b;
    return v;
}

declare func[bv_void()] return[ptr] {
    if[G_void == 0] {
        op set[G_void] = bv_new[BV_VOID, 0, 0];
    };
    return G_void;
}

declare func[bv_bool(c[int])] return[ptr] {
    if[c != 0] {
        return bv_new[BV_BOOL, 1, 0];
    };
    return bv_new[BV_BOOL, 0, 0];
}

declare func[bv_cstr(s[ptr])] return[ptr] {
    return bv_new[BV_STR, s, cstr_len[s]];
}

declare func[bv_list()] return[ptr] {
    expr[l] = bv_new[BV_LIST, fe_alloc[64], 0];
    op set[qword[l + 24]] = 8;
    return l;
}

declare func[bv_push(l[ptr], x[ptr])] return[void] {
    expr[n] = qword[l + 16];
    if[n == qword[l + 24]] {
        op set[qword[l + 8]] = fe_grow[qword[l + 8], n * 8];
        op set[qword[l + 24]] = n * 2;
    };
    op set[qword[qword[l + 8] + n * 8]] = x;
    op set[qword[l + 16]] = n + 1;
}

declare func[bv_at(l[ptr], i[int])] return[ptr] {
    return qword[qword[l + 8] + i * 8];
}

// a value as a C string (strings and names)
declare func[bv_text(v[ptr])] return[ptr] {
    return fe_cstr_of[qword[v + 8], qword[v + 16]];
}

declare func[bv_is(v[ptr], w[ptr])] return[int] {
    if[qword[v] != BV_SYM && qword[v] != BV_STR] {
        return 0;
    };
    return range_is[qword[v + 8], qword[v + 16], w];
}

declare func[bv_kind_name(v[ptr])] return[ptr] {
    expr[k] = qword[v];
    if[k == BV_INT] { return "an integer"; };
    if[k == BV_STR] { return "a string"; };
    if[k == BV_BOOL] { return "a bool"; };
    if[k == BV_SYM] { return "a name"; };
    if[k == BV_LIST] { return "a list"; };
    if[k == BV_TARGET] { return "a build target"; };
    return "nothing";
}

declare func[bv_equal(x[ptr], y[ptr])] return[int] {
    expr[kx] = qword[x];
    expr[ky] = qword[y];
    if[(kx == BV_STR || kx == BV_SYM) && (ky == BV_STR || ky == BV_SYM)] {
        return mem_eq[qword[x + 8], qword[x + 16], qword[y + 8], qword[y + 16]];
    };
    if[kx != ky] {
        return 0;
    };
    if[kx == BV_INT || kx == BV_BOOL || kx == BV_TARGET] {
        if[qword[x + 8] == qword[y + 8]] {
            return 1;
        };
        return 0;
    };
    if[kx == BV_LIST] {
        expr[n] = qword[x + 16];
        if[n != qword[y + 16]] {
            return 0;
        };
        mut expr[i] = 0;
        limit[][i < n][i += 1] {
            if[bv_equal[bv_at[x, i], bv_at[y, i]] == 0] {
                return 0;
            };
        };
        return 1;
    };
    return 1;
}

// ── the evaluator ───────────────────────────────────────────────────────

expr[G_bdir] = 0;        // the build file's directory (absolute, with '/')
expr[G_host] = 0;        // --host-arch (x86_64 / aarch64 / riscv64)
expr[G_targets] = 0;     // BV_LIST of BV_TARGET, in declaration order
expr[G_funcs] = 0;       // the file's functions (N_FUNC list)
expr[G_globals] = 0;     // top-level bindings
expr[G_env] = 0;         // the innermost scope's variables
expr[G_cur] = 0;         // the target whose body is running
expr[G_ret] = 0;         // a return is unwinding
expr[G_retv] = 0;
expr[G_brk] = 0;         // a break is unwinding
expr[G_steps] = 0;
expr[G_abort] = 0;       // the step limit was hit
expr[G_glink] = 0;       // top-level link { } sections (BV_LIST of nodes)
expr[G_depth] = 0;       // call depth

declare func[b_err(code[ptr], n[ptr], msg[ptr])] return[ptr] {
    if[G_abort == 1] {
        // the step limit already stopped the evaluation
        return bv_void[];
    };
    mut expr[src] = 0 - 1;
    mut expr[pos] = 0;
    if[n != 0] {
        op set[src] = qword[n + NSRC];
        op set[pos] = qword[n + NPOS];
    };
    eval diag_report[PH_DRIVER, code, msg, src, pos];
    return bv_void[];
}

// msg + name + tail
declare func[b_msg(a[ptr], p[ptr], n[int], z[ptr])] return[ptr] {
    expr[b] = buf_new[128];
    eval buf_cstr[b, a];
    eval buf_mem[b, p, n];
    eval buf_cstr[b, z];
    return buf_cstr_copy[b];
}

declare func[env_find(p[ptr], n[int])] return[ptr] {
    mut expr[v] = G_env;
    limit[][v != 0][] {
        if[mem_eq[qword[v], qword[v + 8], p, n] == 1] {
            return v;
        };
    op set[v] = qword[v + 32];
    };
    op set[v] = G_globals;
    limit[][v != 0][] {
        if[mem_eq[qword[v], qword[v + 8], p, n] == 1] {
            return v;
        };
    op set[v] = qword[v + 32];
    };
    return 0;
}

declare func[env_bind(p[ptr], n[int], val[ptr], m[int])] return[void] {
    expr[v] = fe_alloc[VR_SIZE];
    op set[qword[v]] = p;
    op set[qword[v + 8]] = n;
    op set[qword[v + 16]] = val;
    op set[qword[v + 24]] = m;
    if[G_cur == 0 && G_depth == 0] {
        op set[qword[v + 32]] = G_globals;
        op set[G_globals] = v;
    } else {
        op set[qword[v + 32]] = G_env;
        op set[G_env] = v;
    };
}

declare func[target_find(p[ptr], n[int])] return[ptr] {
    mut expr[i] = 0;
    limit[][i < qword[G_targets + 16]][i += 1] {
        expr[t] = qword[bv_at[G_targets, i] + 8];
        if[mem_eq[qword[t + TG_NAME], qword[t + TG_LEN], p, n] == 1] {
            return t;
        };
    };
    return 0;
}

declare func[func_find(p[ptr], n[int])] return[ptr] {
    mut expr[f] = G_funcs;
    limit[][f != 0][] {
        expr[fn] = qword[f];
        if[mem_eq[qword[fn + NA], qword[fn + NB], p, n] == 1] {
            return fn;
        };
    op set[f] = qword[f + 40];
    };
    return 0;
}

// a string literal token's text (with its quotes) decoded
declare func[b_string(n[ptr])] return[ptr] {
    expr[p] = qword[n + NA];
    expr[len] = qword[n + NB];
    mut expr[s] = 1;
    mut expr[e] = len - 1;
    mut expr[israw] = 0;
    if[(qword[n + NFLAGS] & F_RAW) != 0] {
        op set[israw] = 1;
        op set[s] = 2;
    };
    if[len >= 6 && deref[p + s] == 34 && deref[p + s + 1] == 34] {
        op set[s] += 2;
        op set[e] = len - 3;
    };
    expr[b] = buf_new[len + 1];
    mut expr[i] = s;
    limit[][i < e][i += 1] {
        expr[c] = deref[p + i];
        if[c == 92 && israw == 0 && i + 1 < e] {
            op set[i] += 1;
            expr[d] = deref[p + i];
            if[d == 110] {
                eval buf_byte[b, 10];
            } elif[d == 116] {
                eval buf_byte[b, 9];
            } elif[d == 114] {
                eval buf_byte[b, 13];
            } elif[d == 48] {
                eval buf_byte[b, 0];
            } else {
                eval buf_byte[b, d];
            };
        } else {
            eval buf_byte[b, c];
        };
    };
    return bv_new[BV_STR, buf_cstr_copy[b], buf_len[b]];
}

// an integer literal: decimal, 0x, 0b, with '_' separators
declare func[b_int(p[ptr], n[int])] return[int] {
    mut expr[v] = 0;
    mut expr[radix] = 10;
    mut expr[i] = 0;
    if[n > 2 && deref[p] == 48 && (deref[p + 1] == 120 || deref[p + 1] == 88)] {
        op set[radix] = 16;
        op set[i] = 2;
    } elif[n > 2 && deref[p] == 48 && (deref[p + 1] == 98 || deref[p + 1] == 66)] {
        op set[radix] = 2;
        op set[i] = 2;
    };
    limit[][i < n][i += 1] {
        expr[c] = deref[p + i];
        mut expr[d] = 0 - 1;
        if[c >= 48 && c <= 57] {
            op set[d] = c - 48;
        } elif[c >= 97 && c <= 102] {
            op set[d] = c - 87;
        } elif[c >= 65 && c <= 70] {
            op set[d] = c - 55;
        };
        if[d >= 0] {
            op set[v] = v * radix + d;
        };
    };
    return v;
}

declare func[b_tick(n[ptr])] return[int] {
    op set[G_steps] += 1;
    if[G_steps > STEP_LIMIT && G_abort == 0] {
        eval b_err["D043", n, "The build file did not finish evaluating (step limit reached: an endless loop?)"];
        op set[G_abort] = 1;
    };
    return G_abort;
}

declare func[b_expr(n[ptr])] return[ptr] {
    if[b_tick[n] != 0] {
        return bv_void[];
    };
    expr[k] = qword[n];
    if[k == N_INT] {
        return bv_new[BV_INT, b_int[qword[n + NA], qword[n + NB]], 0];
    };
    if[k == N_STR] {
        return b_string[n];
    };
    if[k == N_BOOL] {
        return bv_bool[qword[n + NA]];
    };
    if[k == N_IDENT] {
        return b_ident[n];
    };
    if[k == N_MEMBER] {
        expr[o] = b_expr[qword[n + NA]];
        return b_member[n, o, qword[n + NB], qword[n + NC]];
    };
    if[k == N_ARRAYLIT] {
        expr[l] = bv_list[];
        mut expr[a] = qword[n + NA];
        limit[][a != 0][] {
            eval bv_push[l, b_expr[a]];
    op set[a] = qword[a + NNEXT];
        };
        return l;
    };
    if[k == N_EVALEXPR] {
        return b_expr[qword[n + NA]];
    };
    if[k == N_UNARY] {
        expr[x] = b_expr[qword[n + NB]];
        expr[uo] = qword[n + NA];
        if[uo == T_BANG && qword[x] == BV_BOOL] {
            return bv_bool[1 - qword[x + 8]];
        };
        if[uo == T_MINUS && qword[x] == BV_INT] {
            return bv_new[BV_INT, 0 - qword[x + 8], 0];
        };
        return b_err["D043", n, "This operator does not apply to the value in a build file"];
    };
    if[k == N_BINARY] {
        return b_binary[n];
    };
    if[k == N_APPLY] {
        return b_apply[n];
    };
    if[k == N_NAMEDARG] {
        return b_err["D043", n, "Named arguments are not supported in a build file"];
    };
    return b_err["D043", n, "This expression is not supported in a build file (book 24.6)"];
}

declare func[b_ident(n[ptr])] return[ptr] {
    expr[p] = qword[n + NA];
    expr[len] = qword[n + NB];
    expr[v] = env_find[p, len];
    if[v != 0] {
        return qword[v + 16];
    };
    if[range_is[p, len, "target"] == 1 && G_cur != 0] {
        return bv_new[BV_TARGET, G_cur, 0];
    };
    expr[t] = target_find[p, len];
    if[t != 0] {
        return bv_new[BV_TARGET, t, 0];
    };
    // any other name is a symbol: x86_64, linux, release, none (24.4)
    return bv_new[BV_SYM, p, len];
}

declare func[b_member(n[ptr], o[ptr], p[ptr], len[int])] return[ptr] {
    if[qword[o] == BV_TARGET] {
        return target_get[qword[o + 8], p, len, n];
    };
    if[(qword[o] == BV_LIST || qword[o] == BV_STR) && (range_is[p, len, "len"] == 1 || range_is[p, len, "length"] == 1)] {
        return bv_new[BV_INT, qword[o + 16], 0];
    };
    return b_err["D043", n, b_msg["No member '", p, len, "' on this build value"]];
}

declare func[b_binary(n[ptr])] return[ptr] {
    expr[bo] = qword[n + NA];
    expr[x] = b_expr[qword[n + NB]];
    if[bo == T_ANDAND || bo == T_OROR] {
        if[qword[x] != BV_BOOL] {
            return b_err["D043", n, "&& and || take bools"];
        };
        if[bo == T_ANDAND && qword[x + 8] == 0] {
            return x;
        };
        if[bo == T_OROR && qword[x + 8] == 1] {
            return x;
        };
        expr[y0] = b_expr[qword[n + NC]];
        if[qword[y0] != BV_BOOL] {
            return b_err["D043", n, "&& and || take bools"];
        };
        return y0;
    };
    expr[y] = b_expr[qword[n + NC]];
    if[bo == T_EQEQ] {
        return bv_bool[bv_equal[x, y]];
    };
    if[bo == T_NE] {
        return bv_bool[1 - bv_equal[x, y]];
    };
    expr[kx] = qword[x];
    expr[ky] = qword[y];
    // strings concatenate, and a name (riscv64) reads as its text
    if[(bo == T_PLUS || bo == T_PLUSPLUS) && (kx == BV_STR || kx == BV_SYM) && (ky == BV_STR || ky == BV_SYM) && (kx == BV_STR || ky == BV_STR)] {
        expr[b] = buf_new[64];
        eval buf_mem[b, qword[x + 8], qword[x + 16]];
        eval buf_mem[b, qword[y + 8], qword[y + 16]];
        return bv_new[BV_STR, buf_cstr_copy[b], buf_len[b]];
    };
    if[(bo == T_PLUS || bo == T_PLUSPLUS) && kx == BV_LIST && ky == BV_LIST] {
        expr[l] = bv_list[];
        mut expr[i] = 0;
        limit[][i < qword[x + 16]][i += 1] {
            eval bv_push[l, bv_at[x, i]];
        };
        op set[i] = 0;
        limit[][i < qword[y + 16]][i += 1] {
            eval bv_push[l, bv_at[y, i]];
        };
        return l;
    };
    if[kx == BV_INT && ky == BV_INT] {
        expr[a] = qword[x + 8];
        expr[c] = qword[y + 8];
        if[bo == T_PLUS] { return bv_new[BV_INT, a + c, 0]; };
        if[bo == T_MINUS] { return bv_new[BV_INT, a - c, 0]; };
        if[bo == T_STAR] { return bv_new[BV_INT, a * c, 0]; };
        if[(bo == T_SLASH || bo == T_PERCENT) && c == 0] {
            return b_err["D043", n, "Division by zero in the build file"];
        };
        if[bo == T_SLASH] { return bv_new[BV_INT, a / c, 0]; };
        if[bo == T_PERCENT] { return bv_new[BV_INT, a % c, 0]; };
        if[bo == T_LT] { if[a < c] { return bv_bool[1]; }; return bv_bool[0]; };
        if[bo == T_GT] { if[a > c] { return bv_bool[1]; }; return bv_bool[0]; };
        if[bo == T_LE] { if[a <= c] { return bv_bool[1]; }; return bv_bool[0]; };
        if[bo == T_GE] { if[a >= c] { return bv_bool[1]; }; return bv_bool[0]; };
    };
    expr[m] = buf_new[96];
    eval buf_cstr[m, "This operator does not apply to "];
    eval buf_cstr[m, bv_kind_name[x]];
    eval buf_cstr[m, " and "];
    eval buf_cstr[m, bv_kind_name[y]];
    return b_err["D043", n, buf_cstr_copy[m]];
}

declare func[b_need_target(n[ptr], what[ptr])] return[int] {
    if[G_cur == 0] {
        expr[m] = buf_new[96];
        eval buf_cstr[m, what];
        eval buf_cstr[m, " is a build action: it runs inside a build target (book 24.6)"];
        eval b_err["D043", n, buf_cstr_copy[m]];
        return 0;
    };
    return 1;
}

// strings (or lists of strings) appended to the list l
declare func[b_add_paths(l[ptr], v[ptr], n[ptr], what[ptr])] return[void] {
    if[qword[v] == BV_STR] {
        eval bv_push[l, v];
        return;
    };
    if[qword[v] == BV_LIST] {
        mut expr[i] = 0;
        limit[][i < qword[v + 16]][i += 1] {
            eval b_add_paths[l, bv_at[v, i], n, what];
        };
        return;
    };
    expr[m] = buf_new[96];
    eval buf_cstr[m, what];
    eval buf_cstr[m, " takes file paths (strings), not "];
    eval buf_cstr[m, bv_kind_name[v]];
    eval b_err["D043", n, buf_cstr_copy[m]];
}

declare func[b_apply(n[ptr])] return[ptr] {
    expr[callee] = qword[n + NA];
    if[qword[callee] != N_IDENT] {
        expr[c] = b_expr[callee];
        if[qword[c] == BV_LIST && qword[n + NB] != 0 && qword[qword[n + NB] + NNEXT] == 0] {
            expr[ix] = b_expr[qword[n + NB]];
            if[qword[ix] != BV_INT || qword[ix + 8] < 0 || qword[ix + 8] >= qword[c + 16]] {
                return b_err["D043", n, "List index out of range in the build file"];
            };
            return bv_at[c, qword[ix + 8]];
        };
        return b_err["D043", n, "Only functions and build actions can be called in a build file"];
    };
    expr[p] = qword[callee + NA];
    expr[len] = qword[callee + NB];
    // a local list indexed: xs[i]
    expr[lv] = env_find[p, len];
    if[lv != 0 && qword[qword[lv + 16]] == BV_LIST] {
        expr[l] = qword[lv + 16];
        expr[ix2] = b_expr[qword[n + NB]];
        if[qword[ix2] != BV_INT || qword[ix2 + 8] < 0 || qword[ix2 + 8] >= qword[l + 16]] {
            return b_err["D043", n, "List index out of range in the build file"];
        };
        return bv_at[l, qword[ix2 + 8]];
    };
    // run[...] takes named arguments, so it evaluates its own (24.6.1)
    if[range_is[p, len, "run"] == 1] {
        return b_run[n];
    };
    expr[args] = bv_list[];
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        eval bv_push[args, b_expr[a]];
    op set[a] = qword[a + NNEXT];
    };
    if[range_is[p, len, "glob"] == 1] {
        return b_glob[n, args];
    };
    if[range_is[p, len, "lines"] == 1] {
        return b_lines[n, args];
    };
    if[range_is[p, len, "compile"] == 1] {
        if[b_need_target[n, "compile[...]"] == 1] {
            eval b_add_paths[qword[G_cur + TG_SRCS], args, n, "compile[...]"];
        };
        return bv_void[];
    };
    if[range_is[p, len, "include"] == 1] {
        if[b_need_target[n, "include[...]"] == 1] {
            eval b_add_paths[qword[G_cur + TG_INCS], args, n, "include[...]"];
        };
        return bv_void[];
    };
    if[range_is[p, len, "link"] == 1] {
        if[b_need_target[n, "link[]"] == 1] {
            if[qword[args + 16] != 0] {
                return b_err["D043", n, "link[] takes no arguments (layout goes in link { ... })"];
            };
            op set[qword[G_cur + TG_LINKED]] = 1;
        };
        return bv_void[];
    };
    expr[fn] = func_find[p, len];
    if[fn == 0] {
        return b_err["D043", n, b_msg["Unknown build action or function '", p, len, "' (the actions are compile, link, include and run)"]];
    };
    return b_call[fn, args, n];
}

declare func[b_call(fn[ptr], args[ptr], n[ptr])] return[ptr] {
    mut expr[np] = 0;
    mut expr[pp] = qword[fn + NC];
    limit[][pp != 0][] {
        op set[np] += 1;
    op set[pp] = qword[pp + NNEXT];
    };
    if[np != qword[args + 16]] {
        return b_err["D043", n, b_msg["Wrong number of arguments to '", qword[fn + NA], qword[fn + NB], "'"]];
    };
    if[G_depth > 200] {
        return b_err["D043", n, "Build functions nest too deeply (recursion?)"];
    };
    expr[save_env] = G_env;
    op set[G_depth] += 1;
    op set[G_env] = 0;
    mut expr[i] = 0;
    op set[pp] = qword[fn + NC];
    limit[][pp != 0][] {
        eval env_bind[qword[pp + NA], qword[pp + NB], bv_at[args, i], 0];
        op set[i] += 1;
    op set[pp] = qword[pp + NNEXT];
    };
    op set[G_retv] = bv_void[];
    expr[body] = qword[fn + NE];
    if[body != 0] {
        eval b_stmts[qword[body + NA]];
    };
    expr[r] = G_retv;
    op set[G_ret] = 0;
    op set[G_brk] = 0;
    op set[G_retv] = bv_void[];
    op set[G_env] = save_env;
    op set[G_depth] -= 1;
    return r;
}

// ── commands and file lists (book 24.6.1) ───────────────────────────────

// a command element appended to the command l: strings, names and targets
// as they are, integers as their text, lists flattened
declare func[b_cmd_add(l[ptr], v[ptr], n[ptr])] return[void] {
    expr[k] = qword[v];
    if[k == BV_LIST] {
        mut expr[i] = 0;
        limit[][i < qword[v + 16]][i += 1] {
            eval b_cmd_add[l, bv_at[v, i], n];
        };
        return;
    };
    if[k == BV_STR || k == BV_SYM || k == BV_TARGET] {
        eval bv_push[l, v];
        return;
    };
    if[k == BV_INT] {
        expr[b] = buf_new[24];
        eval buf_int[b, qword[v + 8]];
        eval bv_push[l, bv_new[BV_STR, buf_cstr_copy[b], buf_len[b]]];
        return;
    };
    expr[m] = buf_new[96];
    eval buf_cstr[m, "A command takes strings, names, integers and build targets, not "];
    eval buf_cstr[m, bv_kind_name[v]];
    eval b_err["D043", n, buf_cstr_copy[m]];
}

// run[command, inputs = paths, outputs = paths]: a step of the target
declare func[b_run(n[ptr])] return[ptr] {
    if[b_need_target[n, "run[...]"] == 0] {
        return bv_void[];
    };
    expr[st] = fe_alloc[SP_SIZE];
    op set[qword[st]] = bv_list[];
    op set[qword[st + 8]] = bv_list[];
    op set[qword[st + 16]] = bv_list[];
    op set[qword[st + 24]] = n;
    mut expr[npos] = 0;
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        if[qword[a] == N_NAMEDARG] {
            expr[v] = b_expr[qword[a + NC]];
            if[range_is[qword[a + NA], qword[a + NB], "inputs"] == 1] {
                eval b_add_paths[qword[st + 8], v, a, "inputs"];
            } elif[range_is[qword[a + NA], qword[a + NB], "outputs"] == 1] {
                eval b_add_paths[qword[st + 16], v, a, "outputs"];
            } else {
                eval b_err["D043", a, b_msg["run[...] names its files with inputs = and outputs =, not '", qword[a + NA], qword[a + NB], "'"]];
            };
        } elif[npos == 0] {
            expr[cv] = b_expr[a];
            if[qword[cv] != BV_LIST] {
                eval b_err["D043", a, "The command of run[...] is a list: the program, then its arguments"];
            } else {
                eval b_cmd_add[qword[st], cv, a];
            };
            op set[npos] = 1;
        } else {
            eval b_err["D043", a, "run[...] takes one command; name its files with inputs = and outputs ="];
        };
    op set[a] = qword[a + NNEXT];
    };
    if[qword[qword[st] + 16] == 0] {
        if[npos == 0] {
            return b_err["D043", n, "run[...] needs a command: a list with the program first"];
        };
        return bv_void[];
    };
    if[qword[G_cur + TG_STEPS] == 0] {
        op set[qword[G_cur + TG_STEPS]] = bv_list[];
    };
    eval bv_push[qword[G_cur + TG_STEPS], st];
    return bv_void[];
}

// the one string argument of glob[...] / lines[...], or 0 (reported)
declare func[b_one_str(n[ptr], args[ptr], what[ptr])] return[ptr] {
    if[qword[args + 16] != 1 || qword[bv_at[args, 0]] != BV_STR] {
        expr[m] = buf_new[64];
        eval buf_cstr[m, what];
        eval buf_cstr[m, " takes one string"];
        eval b_err["D043", n, buf_cstr_copy[m]];
        return 0;
    };
    return bv_text[bv_at[args, 0]];
}

// pattern p (with * wildcards) matches all of s
declare func[wild_match(p[ptr], s[ptr])] return[int] {
    if[deref[p] == 0] {
        if[deref[s] == 0] {
            return 1;
        };
        return 0;
    };
    if[deref[p] == 42] {
        mut expr[k] = 0;
        limit[][][k += 1] {
            if[wild_match[p + 1, s + k] == 1] {
                return 1;
            };
            if[deref[s + k] == 0] {
                return 0;
            };
        };
    };
    if[deref[s] == 0 || deref[s] != deref[p]] {
        return 0;
    };
    return wild_match[p + 1, s + 1];
}

// a < b in byte order
declare func[name_lt(a[ptr], b[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][][k += 1] {
        expr[ca] = deref[a + k];
        expr[cb] = deref[b + k];
        if[ca != cb] {
            if[ca < cb] {
                return 1;
            };
            return 0;
        };
        if[ca == 0] {
            return 0;
        };
    };
    return 0;
}

// glob["dir/*.sig"]: the matching paths, sorted
declare func[b_glob(n[ptr], args[ptr])] return[ptr] {
    expr[out] = bv_list[];
    expr[pat] = b_one_str[n, args, "glob[...]"];
    if[pat == 0] {
        return out;
    };
    mut expr[sl] = 0 - 1;
    mut expr[i] = 0;
    limit[][deref[pat + i] != 0][i += 1] {
        if[deref[pat + i] == 47] {
            op set[sl] = i;
        };
    };
    op set[i] = 0;
    limit[][i < sl][i += 1] {
        if[deref[pat + i] == 42] {
            return b_err["D043", n, "Only the last component of a glob pattern may hold *"];
        };
    };
    expr[dir] = fe_cstr_of[pat, sl + 1];
    expr[npat] = pat + sl + 1;
    mut expr[full] = G_bdir;
    if[sl >= 0] {
        op set[full] = path_join[G_bdir, dir];
    };
    expr[fd] = fe_syscall[2, full, 65536, 0, 0, 0];
    if[fd < 0] {
        return b_err["D039", n, b_msg["glob directory not found: ", full, cstr_len[full], ""]];
    };
    expr[names] = bv_list[];
    expr[db] = fe_alloc[32768];
    limit[][][] {
        // getdents64: records of d_ino, d_off, d_reclen (u16), d_type, d_name
        expr[got] = fe_syscall[217, fd, db, 32768, 0, 0];
        if[got <= 0] {
            break;
        };
        mut expr[off] = 0;
        limit[][off < got][] {
            expr[rec] = db + off;
            expr[nm] = rec + 19;
            if[cstr_eq[nm, "."] == 0 && cstr_eq[nm, ".."] == 0 && (deref[nm] != 46 || deref[npat] == 46)] {
                if[wild_match[npat, nm] == 1] {
                    eval bv_push[names, fe_cstr_of[nm, cstr_len[nm]]];
                };
            };
            op set[off] += deref[rec + 16] + deref[rec + 17] * 256;
        };
    };
    eval fe_syscall[3, fd, 0, 0, 0, 0];
    // insertion sort (byte order)
    expr[d] = qword[names + 8];
    expr[cnt] = qword[names + 16];
    op set[i] = 1;
    limit[][i < cnt][i += 1] {
        expr[x] = qword[d + i * 8];
        mut expr[j] = i;
        limit[][j > 0 && name_lt[x, qword[d + (j - 1) * 8]] == 1][j -= 1] {
            op set[qword[d + j * 8]] = qword[d + (j - 1) * 8];
        };
        op set[qword[d + j * 8]] = x;
    };
    op set[i] = 0;
    limit[][i < cnt][i += 1] {
        expr[pb] = buf_new[64];
        eval buf_cstr[pb, dir];
        eval buf_cstr[pb, qword[d + i * 8]];
        eval bv_push[out, bv_new[BV_STR, buf_cstr_copy[pb], buf_len[pb]]];
    };
    return out;
}

// lines["file"]: its lines, trimmed, without empty and # lines
declare func[b_lines(n[ptr], args[ptr])] return[ptr] {
    expr[out] = bv_list[];
    expr[rel] = b_one_str[n, args, "lines[...]"];
    if[rel == 0] {
        return out;
    };
    expr[full] = path_join[G_bdir, rel];
    expr[b] = read_file[full];
    if[b == 0] {
        return b_err["D039", n, b_msg["Build file list not found: ", full, cstr_len[full], ""]];
    };
    expr[p] = buf_data[b];
    expr[len] = buf_len[b];
    mut expr[i] = 0;
    limit[][i < len][] {
        mut expr[j] = i;
        limit[][j < len && deref[p + j] != 10][j += 1] { };
        mut expr[s] = i;
        mut expr[e] = j;
        limit[][s < e && (deref[p + s] == 32 || deref[p + s] == 9 || deref[p + s] == 13)][s += 1] { };
        limit[][e > s && (deref[p + e - 1] == 32 || deref[p + e - 1] == 9 || deref[p + e - 1] == 13)][e -= 1] { };
        if[e > s && deref[p + s] != 35] {
            eval bv_push[out, bv_new[BV_STR, fe_cstr_of[p + s, e - s], e - s]];
        };
        op set[i] = j + 1;
    };
    return out;
}

declare func[b_stmts(first[ptr])] return[void] {
    mut expr[s] = first;
    limit[][s != 0 && G_ret == 0 && G_brk == 0 && G_abort == 0][] {
        eval b_stmt[s];
    op set[s] = qword[s + NNEXT];
    };
}

declare func[b_block(blk[ptr])] return[void] {
    expr[save_env] = G_env;
    if[blk != 0 && qword[blk] == N_BLOCK] {
        eval b_stmts[qword[blk + NA]];
    } elif[blk != 0] {
        eval b_stmt[blk];
    };
    op set[G_env] = save_env;
}

declare func[b_cond(n[ptr])] return[int] {
    expr[c] = b_expr[n];
    if[qword[c] != BV_BOOL] {
        eval b_err["D043", n, "A condition in the build file must be a bool"];
        return 0;
    };
    return qword[c + 8];
}

declare func[b_stmt(s[ptr])] return[void] {
    if[b_tick[s] != 0] {
        return;
    };
    expr[k] = qword[s];
    if[k == N_PROP] {
        if[G_cur == 0] {
            eval b_err["D043", s, "A build property is set inside a build target"];
            return;
        };
        eval prop_set[G_cur, qword[s + NA], qword[s + NB], b_expr[qword[s + NC]], s];
        return;
    };
    if[k == N_LINK] {
        if[G_cur == 0] {
            eval b_link_into[G_glink, s];
        } else {
            eval b_link_into[qword[G_cur + TG_SECS], s];
        };
        return;
    };
    if[k == N_EXPRSTMT || k == N_EVAL || k == N_OPSTMT] {
        expr[v] = b_expr[qword[s + NA]];
        if[k == N_EXPRSTMT && (qword[s + NFLAGS] & F_NOSEMI) != 0 && G_depth > 0] {
            op set[G_retv] = v;
            op set[G_ret] = 1;
        };
        return;
    };
    if[k == N_BLOCK] {
        eval b_block[s];
        return;
    };
    if[k == N_IF] {
        if[b_cond[qword[s + NA]] == 1] {
            eval b_block[qword[s + NB]];
        } elif[qword[s + NC] != 0] {
            eval b_block[qword[s + NC]];
        };
        return;
    };
    if[k == N_BIND || k == N_CONST] {
        mut expr[v2] = bv_void[];
        if[qword[s + ND] != 0] {
            op set[v2] = b_expr[qword[s + ND]];
        };
        mut expr[m] = 0;
        if[(qword[s + NFLAGS] & F_MUT) != 0] {
            op set[m] = 1;
        };
        eval env_bind[qword[s + NA], qword[s + NB], v2, m];
        return;
    };
    if[k == N_SET || k == N_ASSIGN] {
        eval b_assign[s];
        return;
    };
    if[k == N_RETURN] {
        mut expr[rv] = bv_void[];
        if[qword[s + NA] != 0] {
            op set[rv] = b_expr[qword[s + NA]];
        };
        if[G_depth == 0] {
            eval b_err["D043", s, "return outside a function in the build file"];
            return;
        };
        op set[G_retv] = rv;
        op set[G_ret] = 1;
        return;
    };
    if[k == N_BREAK] {
        op set[G_brk] = 1;
        return;
    };
    if[k == N_OVER] {
        eval b_over[s];
        return;
    };
    if[k == N_LIMIT] {
        eval b_limit[s];
        return;
    };
    if[k == N_BUILD] {
        eval b_err["D043", s, "A build target is declared at the top level of the build file"];
        return;
    };
    eval b_err["D043", s, "This statement is not supported in a build file (book 24.6)"];
}

// set x = v / set x += v on a mutable local
declare func[b_assign(s[ptr])] return[void] {
    expr[place] = qword[s + NA];
    if[qword[place] != N_IDENT] {
        eval b_err["D043", s, "Only local variables can be assigned in a build file"];
        return;
    };
    expr[v] = env_find[qword[place + NA], qword[place + NB]];
    if[v == 0] {
        eval b_err["D043", place, b_msg["Undefined variable '", qword[place + NA], qword[place + NB], "' in the build file"]];
        return;
    };
    if[qword[v + 24] == 0] {
        eval b_err["S009", place, b_msg["Cannot mutate the immutable binding '", qword[place + NA], qword[place + NB], "'"]];
        return;
    };
    expr[val] = b_expr[qword[s + NB]];
    expr[aop] = qword[s + NC];
    if[aop == T_EQ] {
        op set[qword[v + 16]] = val;
        return;
    };
    // compound: x op= y is x = x op y
    expr[tmp] = fe_alloc[NODE_SIZE];
    op set[qword[tmp]] = N_BINARY;
    op set[qword[tmp + NPOS]] = qword[s + NPOS];
    op set[qword[tmp + NSRC]] = qword[s + NSRC];
    op set[qword[tmp + NA]] = aop - T_ASSIGN_OFS;
    op set[qword[tmp + NB]] = place;
    op set[qword[tmp + NC]] = qword[s + NB];
    op set[qword[v + 16]] = b_expr[tmp];
}

// over[i = a to b step k reverse] { ... } (book 10.8)
declare func[b_over(s[ptr])] return[void] {
    expr[lo] = b_expr[qword[s + NC]];
    expr[hi] = b_expr[qword[s + ND]];
    mut expr[stp] = 1;
    if[qword[s + NE] != 0] {
        expr[sv] = b_expr[qword[s + NE]];
        if[qword[sv] != BV_INT || qword[sv + 8] <= 0] {
            eval b_err["D043", s, "An over loop's step is a positive integer"];
            return;
        };
        op set[stp] = qword[sv + 8];
    };
    if[qword[lo] != BV_INT || qword[hi] != BV_INT] {
        eval b_err["D043", s, "An over loop's bounds are integers"];
        return;
    };
    mut expr[a] = qword[lo + 8];
    mut expr[z] = qword[hi + 8];
    if[(qword[s + NFLAGS] & F_UNTIL) != 0] {
        op set[z] -= 1;
    };
    mut expr[rev] = 0;
    mut expr[i] = a;
    if[(qword[s + NFLAGS] & F_REVERSE) != 0] {
        op set[rev] = 1;
        op set[i] = z;
    };
    limit[][(rev == 0 && i <= z) || (rev == 1 && i >= a)][] {
        expr[save_env] = G_env;
        op set[G_depth] += 1;
        eval env_bind[qword[s + NA], qword[s + NB], bv_new[BV_INT, i, 0], 0];
        op set[G_depth] -= 1;
        eval b_block[qword[s + NF]];
        op set[G_env] = save_env;
        if[G_ret == 1 || G_abort == 1] {
            return;
        };
        if[G_brk == 1] {
            op set[G_brk] = 0;
            return;
        };
        if[rev == 1] {
            op set[i] -= stp;
        } else {
            op set[i] += stp;
        };
    };
}

// limit[init][cond][step] { ... }
declare func[b_limit(s[ptr])] return[void] {
    expr[save_env] = G_env;
    op set[G_depth] += 1;
    if[qword[s + NA] != 0] {
        eval b_stmt[qword[s + NA]];
    };
    op set[G_depth] -= 1;
    limit[][G_abort == 0][] {
        if[qword[s + NB] != 0 && b_cond[qword[s + NB]] == 0] {
            break;
        };
        eval b_block[qword[s + ND]];
        if[G_ret == 1] {
            break;
        };
        if[G_brk == 1] {
            op set[G_brk] = 0;
            break;
        };
        if[qword[s + NC] != 0] {
            eval b_stmt[qword[s + NC]];
        };
    };
    op set[G_env] = save_env;
}

declare func[b_link_into(l[ptr], s[ptr])] return[void] {
    mut expr[e] = qword[s + NA];
    limit[][e != 0][] {
        eval bv_push[l, e];
    op set[e] = qword[e + NNEXT];
    };
}

// ── targets and properties ──────────────────────────────────────────────

declare func[target_new(p[ptr], n[int], node[ptr])] return[ptr] {
    expr[t] = fe_alloc[TG_SIZE];
    op set[qword[t + TG_NAME]] = p;
    op set[qword[t + TG_LEN]] = n;
    op set[qword[t + TG_NODE]] = node;
    op set[qword[t + TG_SRCS]] = bv_list[];
    op set[qword[t + TG_INCS]] = bv_list[];
    op set[qword[t + TG_SECS]] = bv_list[];
    op set[qword[t + TG_DEPS]] = bv_list[];
    op set[qword[t + TG_PARTS]] = bv_list[];
    eval bv_push[G_targets, bv_new[BV_TARGET, t, 0]];
    return t;
}

declare func[prop_find(t[ptr], p[ptr], n[int])] return[ptr] {
    mut expr[r] = qword[t + TG_PROPS];
    limit[][r != 0][] {
        if[mem_eq[qword[r], qword[r + 8], p, n] == 1] {
            return r;
        };
    op set[r] = qword[r + 32];
    };
    return 0;
}

declare func[prop_set(t[ptr], p[ptr], n[int], v[ptr], node[ptr])] return[void] {
    expr[old] = prop_find[t, p, n];
    if[old != 0] {
        op set[qword[old + 16]] = v;
        op set[qword[old + 24]] = node;
        return;
    };
    expr[r] = fe_alloc[PR_SIZE];
    op set[qword[r]] = p;
    op set[qword[r + 8]] = n;
    op set[qword[r + 16]] = v;
    op set[qword[r + 24]] = node;
    // keep declaration order (diagnostics follow the source)
    if[qword[t + TG_PROPS] == 0] {
        op set[qword[t + TG_PROPS]] = r;
        return;
    };
    mut expr[x] = qword[t + TG_PROPS];
    limit[][qword[x + 32] != 0][] {
        op set[x] = qword[x + 32];
    };
    op set[qword[x + 32]] = r;
}

declare func[prop_known(p[ptr], n[int])] return[int] {
    if[range_is[p, n, "source"] == 1 || range_is[p, n, "output"] == 1 || range_is[p, n, "arch"] == 1 || range_is[p, n, "os"] == 1] {
        return 1;
    };
    if[range_is[p, n, "mode"] == 1 || range_is[p, n, "compiler"] == 1 || range_is[p, n, "backend"] == 1 || range_is[p, n, "linker"] == 1] {
        return 1;
    };
    if[range_is[p, n, "depends"] == 1 || range_is[p, n, "freestanding"] == 1 || range_is[p, n, "runtime"] == 1 || range_is[p, n, "linker_script"] == 1] {
        return 1;
    };
    if[range_is[p, n, "extern_c"] == 1 || range_is[p, n, "entry"] == 1 || range_is[p, n, "include"] == 1] {
        return 1;
    };
    if[range_is[p, n, "bootloader"] == 1 || range_is[p, n, "kernel"] == 1 || range_is[p, n, "image"] == 1] {
        return 1;
    };
    return 0;
}

// the default architecture: SIGMA.toml's target, else the host (24.4)
expr[G_defarch] = 0;

declare func[default_arch()] return[ptr] {
    if[G_defarch == 0] {
        op set[G_defarch] = G_host;
        expr[t] = toml_find_up[G_bdir];
        if[t != 0] {
            expr[tg] = toml_target[t];
            if[tg != 0] {
                if[cstr_eq[tg, "amd64"] == 1] {
                    op set[G_defarch] = "x86_64";
                } elif[cstr_eq[tg, "arm64"] == 1] {
                    op set[G_defarch] = "aarch64";
                } else {
                    op set[G_defarch] = "riscv64";
                };
            };
        };
    };
    return G_defarch;
}

// target.prop / name.prop: the value set, else the default (book 24.4)
declare func[target_get(t[ptr], p[ptr], n[int], node[ptr])] return[ptr] {
    if[qword[t + TG_STATE] == 0] {
        eval target_eval[t];
    } elif[qword[t + TG_STATE] == 1 && t != G_cur] {
        return b_err["D045", node, b_msg["Build targets read each other's properties in a cycle (through '", qword[t + TG_NAME], qword[t + TG_LEN], "')"]];
    };
    if[range_is[p, n, "name"] == 1] {
        return bv_new[BV_STR, qword[t + TG_NAME], qword[t + TG_LEN]];
    };
    expr[r] = prop_find[t, p, n];
    if[r != 0] {
        return qword[r + 16];
    };
    if[prop_known[p, n] == 0] {
        return b_err["D043", node, b_msg["Unknown build property '", p, n, "'"]];
    };
    if[range_is[p, n, "arch"] == 1] { return bv_cstr[default_arch[]]; };
    if[range_is[p, n, "os"] == 1] { return bv_cstr["linux"]; };
    if[range_is[p, n, "mode"] == 1] { return bv_cstr["debug"]; };
    if[range_is[p, n, "compiler"] == 1] { return bv_cstr["sigc"]; };
    if[range_is[p, n, "backend"] == 1] { return bv_cstr["sigil"]; };
    if[range_is[p, n, "linker"] == 1] { return bv_cstr["builtin"]; };
    if[range_is[p, n, "runtime"] == 1] { return bv_cstr["sigma"]; };
    if[range_is[p, n, "output"] == 1] { return bv_new[BV_STR, qword[t + TG_NAME], qword[t + TG_LEN]]; };
    if[range_is[p, n, "freestanding"] == 1] {
        expr[os] = prop_find[t, "os", 2];
        if[os != 0 && bv_is[qword[os + 16], "baremetal"] == 1] {
            return bv_bool[1];
        };
        return bv_bool[0];
    };
    if[range_is[p, n, "source"] == 1] { return qword[t + TG_SRCS]; };
    if[range_is[p, n, "include"] == 1] { return qword[t + TG_INCS]; };
    return bv_list[];
}

declare func[target_eval(t[ptr])] return[void] {
    if[qword[t + TG_STATE] != 0] {
        return;
    };
    op set[qword[t + TG_STATE]] = 1;
    expr[save_cur] = G_cur;
    expr[save_env] = G_env;
    expr[save_depth] = G_depth;
    op set[G_cur] = t;
    op set[G_env] = 0;
    op set[G_depth] = 0;
    expr[node] = qword[t + TG_NODE];
    if[qword[t + TG_IMPLICIT] == 0 && qword[node] == N_BUILD] {
        eval b_stmts[qword[node + NC]];
    };
    op set[G_ret] = 0;
    op set[G_brk] = 0;
    op set[G_cur] = save_cur;
    op set[G_env] = save_env;
    op set[G_depth] = save_depth;
    op set[qword[t + TG_STATE]] = 2;
}

// ── checking the graph and writing the plan ─────────────────────────────

expr[G_plan] = 0;

declare func[pl_line(key[ptr], val[ptr])] return[void] {
    eval buf_cstr[G_plan, key];
    eval buf_byte[G_plan, 9];
    eval buf_cstr[G_plan, val];
    eval buf_byte[G_plan, 10];
}

// a plan field: no tab or newline may travel inside it
declare func[pl_ok(v[ptr], node[ptr])] return[int] {
    mut expr[i] = 0;
    limit[][deref[v + i] != 0][i += 1] {
        if[deref[v + i] == 9 || deref[v + i] == 10] {
            eval b_err["D043", node, "A build path or name cannot contain a tab or a newline"];
            return 0;
        };
    };
    return 1;
}

declare func[b_bad_value(r[ptr], want[ptr])] return[void] {
    expr[m] = buf_new[128];
    eval buf_cstr[m, "Invalid value for build property '"];
    eval buf_mem[m, qword[r], qword[r + 8]];
    eval buf_cstr[m, "': expected "];
    eval buf_cstr[m, want];
    eval buf_cstr[m, ", found "];
    expr[v] = qword[r + 16];
    eval buf_cstr[m, bv_kind_name[v]];
    if[qword[v] == BV_SYM || qword[v] == BV_STR] {
        eval buf_cstr[m, " '"];
        eval buf_mem[m, qword[v + 8], qword[v + 16]];
        eval buf_cstr[m, "'"];
    };
    eval b_err["D043", qword[r + 24], buf_cstr_copy[m]];
}

// a name-valued property (arch = x86_64; also accepted as a string)
declare func[prop_word(t[ptr], key[ptr], dflt[ptr])] return[ptr] {
    expr[r] = prop_find[t, key, cstr_len[key]];
    if[r == 0] {
        return dflt;
    };
    expr[v] = qword[r + 16];
    if[qword[v] != BV_SYM && qword[v] != BV_STR] {
        eval b_bad_value[r, "a name"];
        return dflt;
    };
    return bv_text[v];
}

declare func[prop_node(t[ptr], key[ptr])] return[ptr] {
    expr[r] = prop_find[t, key, cstr_len[key]];
    if[r == 0] {
        return qword[t + TG_NODE];
    };
    return qword[r + 24];
}

// the source file at rel, checked (D039 when it is missing)
declare func[b_source(rel[ptr], node[ptr])] return[ptr] {
    expr[full] = path_join[G_bdir, rel];
    if[path_exists[full] == 0] {
        expr[m] = buf_new[128];
        eval buf_cstr[m, "Build source not found: "];
        eval buf_cstr[m, rel];
        eval buf_cstr[m, " (looked for "];
        eval buf_cstr[m, full];
        eval buf_cstr[m, ")"];
        eval b_err["D039", node, buf_cstr_copy[m]];
    };
    return full;
}

// depends = target | [targets] (strings name targets too) -> TG_DEPS
declare func[resolve_dep(t[ptr], v[ptr], r[ptr])] return[void] {
    if[qword[v] == BV_LIST] {
        mut expr[i] = 0;
        limit[][i < qword[v + 16]][i += 1] {
            eval resolve_dep[t, bv_at[v, i], r];
        };
        return;
    };
    mut expr[d] = 0;
    if[qword[v] == BV_TARGET] {
        op set[d] = qword[v + 8];
    } elif[qword[v] == BV_SYM || qword[v] == BV_STR] {
        op set[d] = target_find[qword[v + 8], qword[v + 16]];
        if[d == 0] {
            eval b_err["D044", qword[r + 24], b_msg["Unknown build target '", qword[v + 8], qword[v + 16], "' in depends"]];
            return;
        };
    } else {
        eval b_bad_value[r, "a build target or a list of them"];
        return;
    };
    if[d == t] {
        eval b_err["D045", qword[r + 24], b_msg["Build graph cycle: '", qword[t + TG_NAME], qword[t + TG_LEN], "' depends on itself"]];
        return;
    };
    eval bv_push[qword[t + TG_DEPS], bv_new[BV_TARGET, d, 0]];
}

// an image part (bootloader = "boot.sig" / kernel = some_target)
declare func[image_part(t[ptr], key[ptr])] return[void] {
    expr[r] = prop_find[t, key, cstr_len[key]];
    if[r == 0] {
        return;
    };
    expr[v] = qword[r + 16];
    mut expr[part] = 0;
    if[qword[v] == BV_TARGET] {
        op set[part] = qword[v + 8];
    } elif[qword[v] == BV_STR] {
        // a part given as a source: an implicit freestanding target
        expr[nb] = buf_new[64];
        eval buf_mem[nb, qword[t + TG_NAME], qword[t + TG_LEN]];
        eval buf_byte[nb, 46];
        eval buf_cstr[nb, key];
        op set[part] = target_new[buf_cstr_copy[nb], buf_len[nb], qword[r + 24]];
        op set[qword[part + TG_IMPLICIT]] = 1;
        op set[qword[part + TG_STATE]] = 2;
        eval prop_set[part, "source", 6, v, qword[r + 24]];
        eval prop_set[part, "freestanding", 12, bv_bool[1], qword[r + 24]];
        expr[inherit] = fe_alloc[32];
        op set[qword[inherit]] = "arch";
        op set[qword[inherit + 8]] = "os";
        op set[qword[inherit + 16]] = "mode";
        mut expr[i] = 0;
        limit[][i < 3][i += 1] {
            expr[key2] = qword[inherit + i * 8];
            expr[ir] = prop_find[t, key2, cstr_len[key2]];
            if[ir != 0] {
                eval prop_set[part, key2, cstr_len[key2], qword[ir + 16], qword[ir + 24]];
            };
        };
    } else {
        eval b_bad_value[r, "a source path or a build target"];
        return;
    };
    eval bv_push[qword[t + TG_PARTS], bv_new[BV_TARGET, part, 0]];
    eval bv_push[qword[t + TG_DEPS], bv_new[BV_TARGET, part, 0]];
}

// check one target's properties; image parts become targets of their own
declare func[target_check(t[ptr])] return[void] {
    mut expr[r] = qword[t + TG_PROPS];
    limit[][r != 0][] {
        if[prop_known[qword[r], qword[r + 8]] == 0] {
            eval b_err["D043", qword[r + 24], b_msg["Unknown build property '", qword[r], qword[r + 8], "' (book 24.4)"]];
        };
    op set[r] = qword[r + 32];
    };
    expr[dr] = prop_find[t, "depends", 7];
    if[dr != 0] {
        eval resolve_dep[t, qword[dr + 16], dr];
    };
    expr[img] = prop_find[t, "image", 5];
    expr[bl] = prop_find[t, "bootloader", 10];
    expr[kr] = prop_find[t, "kernel", 6];
    if[img != 0] {
        if[qword[qword[img + 16]] != BV_STR] {
            eval b_bad_value[img, "the image file's path (a string)"];
        };
        if[prop_find[t, "source", 6] != 0 || qword[qword[t + TG_SRCS] + 16] != 0] {
            eval b_err["D043", qword[img + 24], "A boot image target is made of bootloader and kernel, not source"];
        };
        if[bl == 0 && kr == 0] {
            eval b_err["D043", qword[img + 24], "A boot image needs a bootloader or a kernel"];
        };
        eval image_part[t, "bootloader"];
        eval image_part[t, "kernel"];
    } elif[bl != 0 || kr != 0] {
        mut expr[pr] = bl;
        if[pr == 0] {
            op set[pr] = kr;
        };
        eval b_err["D043", qword[pr + 24], "bootloader and kernel are the parts of a boot image: set image = \"file\" as well (book 24.7)"];
    };
    if[qword[t + TG_STEPS] != 0] {
        eval steps_check[t];
    };
}

// a command target (book 24.6.1): only depends, and the targets its
// commands name become dependencies
declare func[steps_check(t[ptr])] return[void] {
    expr[node] = qword[t + TG_NODE];
    mut expr[r] = qword[t + TG_PROPS];
    limit[][r != 0][] {
        if[range_is[qword[r], qword[r + 8], "depends"] == 0 && prop_known[qword[r], qword[r + 8]] == 1] {
            eval b_err["D043", qword[r + 24], b_msg["'", qword[r], qword[r + 8], "' does not apply to a command target (one that runs run[...] steps): it takes only depends"]];
        };
    op set[r] = qword[r + 32];
    };
    if[qword[qword[t + TG_SRCS] + 16] != 0 || qword[qword[t + TG_INCS] + 16] != 0 || qword[t + TG_LINKED] == 1] {
        eval b_err["D043", node, "A command target runs steps: compile[...], include[...] and link[] do not apply to it"];
    };
    expr[steps] = qword[t + TG_STEPS];
    mut expr[i] = 0;
    limit[][i < qword[steps + 16]][i += 1] {
        expr[st] = bv_at[steps, i];
        expr[cmd] = qword[st];
        mut expr[j] = 0;
        limit[][j < qword[cmd + 16]][j += 1] {
            expr[v] = bv_at[cmd, j];
            if[qword[v] == BV_TARGET] {
                expr[d] = qword[v + 8];
                if[d == t] {
                    eval b_err["D045", qword[st + 24], b_msg["Build graph cycle: '", qword[t + TG_NAME], qword[t + TG_LEN], "' runs itself"]];
                } elif[qword[d + TG_STEPS] != 0 || prop_find[d, "image", 5] != 0] {
                    eval b_err["D043", qword[st + 24], b_msg["'", qword[d + TG_NAME], qword[d + TG_LEN], "' is not a program: a command can run a target that compiles one"]];
                } else {
                    eval bv_push[qword[t + TG_DEPS], bv_new[BV_TARGET, d, 0]];
                };
            };
        };
    };
}

// the target's artifact path: output, else its name (absolute)
declare func[target_out(t[ptr])] return[ptr] {
    mut expr[outv] = fe_cstr_of[qword[t + TG_NAME], qword[t + TG_LEN]];
    expr[orr] = prop_find[t, "output", 6];
    if[orr != 0 && qword[qword[orr + 16]] == BV_STR] {
        op set[outv] = bv_text[qword[orr + 16]];
    };
    return path_join[G_bdir, outv];
}

// a command target's plan record: its steps, then its dependencies
declare func[steps_emit(t[ptr])] return[void] {
    expr[node] = qword[t + TG_NODE];
    eval pl_line["kind", "command"];
    expr[steps] = qword[t + TG_STEPS];
    mut expr[i] = 0;
    limit[][i < qword[steps + 16]][i += 1] {
        expr[st] = bv_at[steps, i];
        expr[sn] = qword[st + 24];
        eval buf_cstr[G_plan, "step\t"];
        eval buf_int[G_plan, i];
        eval buf_byte[G_plan, 10];
        expr[cmd] = qword[st];
        mut expr[j] = 0;
        limit[][j < qword[cmd + 16]][j += 1] {
            expr[v] = bv_at[cmd, j];
            mut expr[txt] = 0;
            if[qword[v] == BV_TARGET] {
                op set[txt] = target_out[qword[v + 8]];
                eval pl_line["tool", fe_cstr_of[qword[qword[v + 8] + TG_NAME], qword[qword[v + 8] + TG_LEN]]];
            } else {
                op set[txt] = bv_text[v];
            };
            if[pl_ok[txt, sn] == 1] {
                eval pl_line["arg", txt];
            };
        };
        mut expr[k] = 0;
        limit[][k < 2][k += 1] {
            expr[paths] = qword[st + 8 + k * 8];
            mut expr[m] = 0;
            limit[][m < qword[paths + 16]][m += 1] {
                expr[full] = path_join[G_bdir, bv_text[bv_at[paths, m]]];
                if[pl_ok[full, sn] == 1] {
                    if[k == 0] {
                        eval pl_line["input", full];
                    } else {
                        eval pl_line["output", full];
                    };
                };
            };
        };
    };
    expr[deps] = qword[t + TG_DEPS];
    op set[i] = 0;
    limit[][i < qword[deps + 16]][i += 1] {
        expr[dt] = qword[bv_at[deps, i] + 8];
        eval pl_line["dep", fe_cstr_of[qword[dt + TG_NAME], qword[dt + TG_LEN]]];
    };
    eval buf_cstr[G_plan, "end\n"];
}

declare func[arch_name(a[ptr])] return[ptr] {
    if[cstr_eq[a, "x86_64"] == 1] { return "amd64"; };
    if[cstr_eq[a, "aarch64"] == 1 || cstr_eq[a, "arm64"] == 1] { return "arm64"; };
    if[cstr_eq[a, "riscv64"] == 1] { return "rv64"; };
    return 0;
}

// the graph walk: every target after its dependencies; D045 on a cycle
declare func[target_visit(t[ptr], path[ptr])] return[int] {
    if[qword[t + TG_VISIT] == 2] {
        return qword[t + TG_LEVEL];
    };
    if[qword[t + TG_VISIT] == 1] {
        expr[m] = buf_new[128];
        eval buf_cstr[m, "Build graph cycle: "];
        mut expr[i] = 0;
        mut expr[on] = 0;
        limit[][i < qword[path + 16]][i += 1] {
            expr[pt] = qword[bv_at[path, i] + 8];
            if[pt == t] {
                op set[on] = 1;
            };
            if[on == 1] {
                eval buf_mem[m, qword[pt + TG_NAME], qword[pt + TG_LEN]];
                eval buf_cstr[m, " -> "];
            };
        };
        eval buf_mem[m, qword[t + TG_NAME], qword[t + TG_LEN]];
        eval b_err["D045", prop_node[t, "depends"], buf_cstr_copy[m]];
        return 0 - 1;
    };
    op set[qword[t + TG_VISIT]] = 1;
    eval bv_push[path, bv_new[BV_TARGET, t, 0]];
    mut expr[lvl] = 1;
    expr[deps] = qword[t + TG_DEPS];
    mut expr[i2] = 0;
    limit[][i2 < qword[deps + 16]][i2 += 1] {
        expr[dl] = target_visit[qword[bv_at[deps, i2] + 8], path];
        if[dl < 0] {
            return 0 - 1;
        };
        if[dl + 1 > lvl] {
            op set[lvl] = dl + 1;
        };
    };
    op set[qword[path + 16]] = qword[path + 16] - 1;
    op set[qword[t + TG_VISIT]] = 2;
    op set[qword[t + TG_LEVEL]] = lvl;
    eval target_emit[t];
    return lvl;
}

// one target's plan record
declare func[target_emit(t[ptr])] return[void] {
    expr[name] = fe_cstr_of[qword[t + TG_NAME], qword[t + TG_LEN]];
    eval buf_cstr[G_plan, "target\t"];
    eval buf_cstr[G_plan, name];
    eval buf_byte[G_plan, 9];
    eval buf_int[G_plan, qword[t + TG_LEVEL]];
    eval buf_byte[G_plan, 10];
    if[qword[t + TG_STEPS] != 0] {
        eval steps_emit[t];
        return;
    };
    expr[node] = qword[t + TG_NODE];
    // architecture, OS, profile, toolchain (book 24.4)
    expr[arch] = prop_word[t, "arch", default_arch[]];
    expr[an] = arch_name[arch];
    if[an == 0] {
        eval b_bad_value[prop_find[t, "arch", 4], "x86_64, aarch64 (arm64) or riscv64"];
    } else {
        eval pl_line["arch", an];
    };
    expr[os] = prop_word[t, "os", "linux"];
    if[cstr_eq[os, "darwin"] == 1 || cstr_eq[os, "windows"] == 1] {
        eval b_err["D046", prop_node[t, "os"], b_msg["os = ", os, cstr_len[os], " is not supported yet: sigil emits ELF for linux and baremetal targets (book 30.2)"]];
    } elif[cstr_eq[os, "linux"] == 0 && cstr_eq[os, "baremetal"] == 0] {
        eval b_bad_value[prop_find[t, "os", 2], "linux, darwin, windows or baremetal"];
    } else {
        eval pl_line["os", os];
    };
    expr[md] = prop_word[t, "mode", "debug"];
    if[cstr_eq[md, "debug"] == 0 && cstr_eq[md, "release"] == 0 && cstr_eq[md, "size"] == 0 && cstr_eq[md, "profile"] == 0] {
        eval b_bad_value[prop_find[t, "mode", 4], "debug, release, size or profile"];
    } else {
        eval pl_line["mode", md];
    };
    expr[cc] = prop_word[t, "compiler", "sigc"];
    if[cstr_eq[cc, "sigc"] == 0] {
        eval b_err["D046", prop_node[t, "compiler"], b_msg["compiler = ", cc, cstr_len[cc], ": the only frontend driver is sigc"]];
    };
    expr[be] = prop_word[t, "backend", "sigil"];
    if[cstr_eq[be, "sigil"] == 0] {
        eval b_err["D046", prop_node[t, "backend"], b_msg["backend = ", be, cstr_len[be], ": the only backend is sigil"]];
    };
    expr[lk] = prop_word[t, "linker", "builtin"];
    if[cstr_eq[lk, "builtin"] == 0] {
        eval b_err["D046", prop_node[t, "linker"], b_msg["linker = ", lk, cstr_len[lk], ": the only linker is builtin"]];
    };
    // freestanding and the runtime (book 24.7)
    mut expr[fs] = 0;
    if[cstr_eq[os, "baremetal"] == 1] {
        op set[fs] = 1;
    };
    expr[fr] = prop_find[t, "freestanding", 12];
    if[fr != 0] {
        if[qword[qword[fr + 16]] != BV_BOOL] {
            eval b_bad_value[fr, "true or false"];
        } else {
            op set[fs] = qword[qword[fr + 16] + 8];
        };
    };
    if[fs == 1] {
        eval pl_line["freestanding", "1"];
    } else {
        eval pl_line["freestanding", "0"];
    };
    expr[rt] = prop_word[t, "runtime", "sigma"];
    if[cstr_eq[rt, "none"] == 1] {
        eval pl_line["runtime", "none"];
    } elif[cstr_eq[rt, "sigma"] == 1 || cstr_eq[rt, "default"] == 1] {
        eval pl_line["runtime", "sigma"];
    } else {
        eval b_bad_value[prop_find[t, "runtime", 7], "none or sigma"];
    };
    if[qword[t + TG_LINKED] == 1] {
        eval pl_line["link", "1"];
    };
    expr[en] = prop_find[t, "entry", 5];
    if[en != 0] {
        expr[ew] = prop_word[t, "entry", ""];
        if[deref[ew] != 0 && pl_ok[ew, qword[en + 24]] == 1] {
            eval pl_line["entry", ew];
        };
    };
    // sources: the source property, then compile[...] (book 24.4, 24.6)
    expr[srcs] = bv_list[];
    expr[sr] = prop_find[t, "source", 6];
    if[sr != 0] {
        expr[sv] = qword[sr + 16];
        mut expr[okv] = 1;
        if[qword[sv] == BV_LIST] {
            mut expr[i] = 0;
            limit[][i < qword[sv + 16]][i += 1] {
                if[qword[bv_at[sv, i]] != BV_STR] {
                    op set[okv] = 0;
                };
            };
        } elif[qword[sv] != BV_STR] {
            op set[okv] = 0;
        };
        if[okv == 0] {
            eval b_bad_value[sr, "a source path or a list of them"];
        } else {
            eval b_add_paths[srcs, sv, qword[sr + 24], "source"];
        };
    };
    expr[cs] = qword[t + TG_SRCS];
    mut expr[j] = 0;
    limit[][j < qword[cs + 16]][j += 1] {
        eval bv_push[srcs, bv_at[cs, j]];
    };
    mut expr[srcnode] = node;
    if[sr != 0] {
        op set[srcnode] = qword[sr + 24];
    };
    expr[parts] = qword[t + TG_PARTS];
    if[qword[srcs + 16] == 0 && prop_find[t, "image", 5] == 0] {
        eval b_err["D043", node, b_msg["Build target '", qword[t + TG_NAME], qword[t + TG_LEN], "' has no source (set source = ... or call compile[...])"]];
    };
    op set[j] = 0;
    limit[][j < qword[srcs + 16]][j += 1] {
        expr[rel] = bv_text[bv_at[srcs, j]];
        expr[full] = b_source[rel, srcnode];
        if[pl_ok[full, srcnode] == 1] {
            eval pl_line["src", full];
        };
    };
    // the artifact
    mut expr[outv] = name;
    expr[orr] = prop_find[t, "output", 6];
    if[orr != 0] {
        if[qword[qword[orr + 16]] != BV_STR] {
            eval b_bad_value[orr, "a path (a string)"];
        } else {
            op set[outv] = bv_text[qword[orr + 16]];
        };
    };
    expr[outp] = path_join[G_bdir, outv];
    if[pl_ok[outp, node] == 1] {
        eval pl_line["out", outp];
    };
    expr[img] = prop_find[t, "image", 5];
    if[img != 0 && qword[qword[img + 16]] == BV_STR] {
        expr[ip] = path_join[G_bdir, bv_text[qword[img + 16]]];
        if[pl_ok[ip, node] == 1] {
            eval pl_line["image", ip];
        };
    };
    op set[j] = 0;
    limit[][j < qword[parts + 16]][j += 1] {
        expr[pt] = qword[bv_at[parts, j] + 8];
        eval pl_line["part", fe_cstr_of[qword[pt + TG_NAME], qword[pt + TG_LEN]]];
    };
    // module search directories: include = [...] and include[...]
    expr[incs] = bv_list[];
    expr[ir] = prop_find[t, "include", 7];
    if[ir != 0] {
        eval b_add_paths[incs, qword[ir + 16], qword[ir + 24], "include"];
    };
    expr[ia] = qword[t + TG_INCS];
    op set[j] = 0;
    limit[][j < qword[ia + 16]][j += 1] {
        eval bv_push[incs, bv_at[ia, j]];
    };
    op set[j] = 0;
    limit[][j < qword[incs + 16]][j += 1] {
        expr[idir] = path_join[G_bdir, bv_text[bv_at[incs, j]]];
        if[dir_exists[idir] == 0] {
            eval b_err["D039", prop_node[t, "include"], b_msg["Build include directory not found: ", idir, cstr_len[idir], ""]];
        } elif[pl_ok[idir, node] == 1] {
            eval pl_line["incdir", idir];
        };
    };
    // C libraries (book 24.8)
    expr[er] = prop_find[t, "extern_c", 8];
    if[er != 0 && fs == 1] {
        eval b_err["D046", qword[er + 24], "A freestanding target links no C library (book 24.7): drop extern_c or freestanding"];
    };
    if[er != 0] {
        expr[libs] = bv_list[];
        eval b_add_paths[libs, qword[er + 16], qword[er + 24], "extern_c"];
        op set[j] = 0;
        limit[][j < qword[libs + 16]][j += 1] {
            mut expr[ln] = bv_text[bv_at[libs, j]];
            if[cstr_eq[ln, "libc"] == 1 || cstr_eq[ln, "c"] == 1] {
                eval pl_line["libc", "1"];
            } else {
                if[cstr_len[ln] > 3 && mem_eq[ln, 3, "lib", 3] == 1] {
                    op set[ln] = ln + 3;
                };
                if[pl_ok[ln, qword[er + 24]] == 1] {
                    eval pl_line["lib", ln];
                };
            };
        };
    };
    // layout (book 24.7)
    expr[ls] = prop_find[t, "linker_script", 13];
    if[ls != 0] {
        if[qword[qword[ls + 16]] != BV_STR] {
            eval b_bad_value[ls, "a path (a string)"];
        } else {
            expr[lsp] = b_source[bv_text[qword[ls + 16]], qword[ls + 24]];
            if[pl_ok[lsp, node] == 1] {
                eval pl_line["script", lsp];
            };
        };
    };
    mut expr[secs] = qword[t + TG_SECS];
    if[qword[secs + 16] == 0 && ls == 0] {
        op set[secs] = G_glink;
    };
    op set[j] = 0;
    limit[][j < qword[secs + 16]][j += 1] {
        expr[se] = bv_at[secs, j];
        expr[save_cur] = G_cur;
        op set[G_cur] = t;
        expr[av] = b_expr[qword[se + NC]];
        op set[G_cur] = save_cur;
        if[qword[av] != BV_INT] {
            eval b_err["D043", se, "A section address is an integer"];
        } else {
            expr[sn] = b_string[se];
            expr[snc] = bv_text[sn];
            if[pl_ok[snc, se] == 1] {
                eval buf_cstr[G_plan, "section\t"];
                eval buf_cstr[G_plan, snc];
                eval buf_cstr[G_plan, "\t0x"];
                eval buf_hex[G_plan, qword[av + 8]];
                eval buf_byte[G_plan, 10];
            };
        };
    };
    expr[deps] = qword[t + TG_DEPS];
    op set[j] = 0;
    limit[][j < qword[deps + 16]][j += 1] {
        expr[dt] = qword[bv_at[deps, j] + 8];
        eval pl_line["dep", fe_cstr_of[qword[dt + TG_NAME], qword[dt + TG_LEN]]];
    };
    eval buf_cstr[G_plan, "end\n"];
}

declare func[buf_hex(b[ptr], v[int])] return[void] {
    expr[tmp] = fe_alloc[24];
    mut expr[n] = 0;
    mut expr[x] = v;
    limit[][][] {
        expr[dg] = x & 15;
        if[dg < 10] {
            op set[deref[tmp + n]] = 48 + dg;
        } else {
            op set[deref[tmp + n]] = 87 + dg;
        };
        op set[n] += 1;
        op set[x] = (x >> 4) & 1152921504606846975;
        if[x == 0] {
            break;
        };
    };
    limit[][n > 0][] {
        op set[n] -= 1;
        eval buf_byte[b, deref[tmp + n]];
    };
}

// sigc --build: evaluate the build file (book 24.3) into the plan
// (build_plan[]); 1 on any diagnostic
declare func[build_main(path[ptr], prog[ptr], host[ptr])] return[int] {
    // a string initializer does not survive in a seed global: set here
    op set[G_host] = "x86_64";
    if[host != 0] {
        op set[G_host] = host;
    };
    op set[G_bdir] = path_dir[path_abs[path]];
    op set[G_targets] = bv_list[];
    op set[G_glink] = bv_list[];
    // functions and targets first, so a body may name any of them
    mut expr[ftail] = 0;
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        expr[k] = qword[it];
        if[k == N_FUNC] {
            if[func_find[qword[it + NA], qword[it + NB]] != 0] {
                eval b_err["D024", it, b_msg["Duplicate function '", qword[it + NA], qword[it + NB], "' in the build file"]];
            };
            expr[cell] = fe_alloc[48];
            op set[qword[cell]] = it;
            if[ftail == 0] {
                op set[G_funcs] = cell;
            } else {
                op set[qword[ftail + 40]] = cell;
            };
            op set[ftail] = cell;
        } elif[k == N_BUILD] {
            if[target_find[qword[it + NA], qword[it + NB]] != 0] {
                eval b_err["D044", it, b_msg["Duplicate build target '", qword[it + NA], qword[it + NB], "'"]];
            } else {
                eval target_new[qword[it + NA], qword[it + NB], it];
            };
        } elif[k == N_LINK || k == N_BIND || k == N_CONST || k == N_MODE] {
            // evaluated below, in order
        } elif[k == N_USE] {
            eval b_err["D043", it, "use[...] is not supported in a build file: build files are self-contained"];
        } else {
            eval b_err["D043", it, "A build file holds build targets, link layouts, functions and bindings (book 24.3)"];
        };
    op set[it] = qword[it + NNEXT];
    };
    if[diag_error_count[] > 0] {
        return 1;
    };
    // top-level bindings and link layouts, in order; then every body
    op set[it] = qword[prog + NA];
    limit[][it != 0 && G_abort == 0][] {
        expr[k2] = qword[it];
        if[k2 == N_LINK || k2 == N_BIND || k2 == N_CONST] {
            eval b_stmt[it];
        };
    op set[it] = qword[it + NNEXT];
    };
    expr[nt0] = qword[G_targets + 16];
    if[nt0 == 0] {
        eval b_err["D043", prog, "The build file declares no build target"];
        return 1;
    };
    mut expr[i] = 0;
    limit[][i < nt0 && G_abort == 0][i += 1] {
        eval target_eval[qword[bv_at[G_targets, i] + 8]];
    };
    if[diag_error_count[] > 0] {
        return 1;
    };
    // properties checked; image parts join the target list
    op set[i] = 0;
    limit[][i < nt0][i += 1] {
        eval target_check[qword[bv_at[G_targets, i] + 8]];
    };
    if[diag_error_count[] > 0] {
        return 1;
    };
    op set[G_plan] = buf_new[4096];
    eval buf_cstr[G_plan, "plan\t1\n"];
    expr[path_stack] = bv_list[];
    op set[i] = 0;
    limit[][i < qword[G_targets + 16]][i += 1] {
        if[target_visit[qword[bv_at[G_targets, i] + 8], path_stack] < 0] {
            return 1;
        };
    };
    if[diag_error_count[] > 0] {
        return 1;
    };
    return 0;
}

declare func[build_plan()] return[ptr] {
    return G_plan;
}
