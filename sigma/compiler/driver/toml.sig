// driver/toml — paths and the project file: SIGMA.toml discovery, parsing and the
// settings it carries (mode, target).

use[PH_DRIVER, SYS_GETPID, SYS_RENAME from defs];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_len,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    fe_copy,
    fe_cstr_of,
    fe_getcwd,
    fe_perm_begin,
    fe_perm_end,
    fe_region_set,
    fe_syscall,
    mem_eq,
    range_is,
    read_file,
    str_of,
    write_file,
    from rt
];
use[zork_add_source from sigma::zork::sources];
use[zork_actual, zork_expected, zork_reason, zork_symbol, zork_what from sigma::zork::context];
use[zork_report from sigma::zork::zork];
use[cat2, cat3, int_text, smap_get, smap_new, smap_put, vec_new, vec_push from util];

/*
 * a SIGMA.toml among a compile's inputs, noted when its settings were read. A
 * module's key takes only the settings a module compile reads (driver/unit),
 * so an edit to the others rebuilds nothing; a file embedded or named in any
 * other way counts whole
 */
export func toml_mark[] return[cstr] {
    return "!toml ";
}

mut G_nocache: i64  = 0; // a C input (use header, internc): not cached
mut G_inputs: i64   = 0; // [path, next]
mut G_proj_set: i64 = 0;
mut G_proj: i64     = 0; // the project's SIGMA.toml (--root, or found from the working directory)
mut G_terr: i64     = 0;
mut G_tlstart: i64  = 0;
mut G_tline: i64    = 1;
mut G_trec: i64     = 0;
mut G_tpos: i64     = 0;
mut G_tlen: i64     = 0;
mut G_tdata: i64    = 0; // the file being read
mut G_tomls: i64    = 0; // the SIGMA.toml files read: [dir, toml or 0, next]
mut G_cwd: i64      = 0;

// after a chdir (sigc --build)
export func proj_reset_cwd[] {
    set G_cwd = 0;
}

export func proj_cwd[] return[cstr] {
    if[G_cwd == 0] {
        // kept for the process (rt: regions)
        expr was  = fe_region_set[0];
        set G_cwd = fe_getcwd[];
        fe_region_set[was];
    };
    return cstr_at[G_cwd];
}

// path_abs(p): p made absolute against the working directory, with "."
// and ".." components and repeated slashes removed
export func path_abs[p_text: cstr] return[cstr] {
    expr p = cstr_addr[p_text];
    expr b = buf_new[256];
    if[byte_of[p] != '/' as i64] {
        buf_cstr[b, proj_cwd[]];
        buf_byte[b, 47];
    };
    buf_cstr[b, p_text];
    return cstr_at[path_norm[buf_cstr_copy[b]]];
}

export func path_norm[p: i64] return[i64] {
    @unsafe {
        expr n     = cstr_len[cstr_at[p]];
        expr out   = fe_alloc[n +% 2];
        mut o: i64 = 0;
        mut i: i64 = 0;
        if[byte_of[p] == '/' as i64] {
            set deref[bitcast[out, rawptr], u8] = (47) as u8;
            set o                               = 1;
        };
        limit[i < n] {
            limit[i < n && byte_at[p, i] == '/' as i64][i +%= 1] {};
            if[i >= n] {
                break;
            };
            mut j: i64 = i;
            limit[j < n && byte_at[p, j] != '/' as i64][j +%= 1] {};
            expr len = j -% i;
            if[len == 1 && byte_at[p, i] == '.' as i64] {
                // "."
            } elif[len == 2 && byte_at[p, i] == '.' as i64 && byte_of[p +% i +% 1] == '.' as i64 && o > 1] {
                // "..": drop the last component
                set o -= 1;
                limit[o > 1 && byte_at[out, o -% 1] != '/' as i64][o -%= 1] {};
                if[o == 1 && byte_of[out] != '/' as i64] {
                    set o = 0;
                };
            } else {
                if[o > 0 && byte_at[out, o -% 1] != '/' as i64] {
                    set deref[bitcast[out +% o, rawptr], u8] = (47) as u8;
                    set o += 1;
                };
                fe_copy[out +% o, p +% i, len];
                set o += len;
            };
            set i = j;
        };
        // drop a trailing slash (but keep "/")
        if[o > 1 && byte_at[out, o -% 1] == '/' as i64] {
            set o -= 1;
        };
        set deref[bitcast[out +% o, rawptr], u8] = (0) as u8;
        return out;
    };
}

// the directory of an absolute path, with its trailing slash
export func path_dir[p: i64] return[cstr] {
    mut n: i64 = cstr_len[cstr_at[p]];
    limit[n > 0 && byte_at[p, n -% 1] != '/' as i64][n -%= 1] {};
    return cstr_at[fe_cstr_of[p, n]];
}

// dir + rel (rel taken as is when it is absolute)
export func path_join[dir: i64, rel: i64] return[i64] {
    if[byte_of[rel] == '/' as i64] {
        return path_norm[rel];
    };
    expr b = buf_new[256];
    buf_cstr[b, cstr_at[dir]];
    if[buf_len[b] > 0 && byte_at[buf_data[b], buf_len[b] -% 1] != '/' as i64] {
        buf_byte[b, 47];
    };
    buf_cstr[b, cstr_at[rel]];
    return cstr_addr[path_abs[cstr_at[buf_cstr_copy[b]]]];
}

export func toml_error[msg_text: cstr] {
    if[G_terr == 1] {
        return;
    };
    set G_terr = 1;
    zork_what["SIGMA.toml"];
    expr b = buf_new[96];
    buf_cstr[b, "Invalid SIGMA.toml: "];
    buf_cstr[b, msg_text];
    zork_reason["toml-syntax"];
    zork_report[
        PH_DRIVER,
        "D047",
        cstr_at[buf_cstr_copy[b]],
        toml_sid[G_trec],
        (G_tline << 24) | (G_tpos -% G_tlstart +% 1),
    ];
}

export func tc[] return[i64] {
    if[G_tpos >= G_tlen] {
        return 0;
    };
    return byte_at[G_tdata, G_tpos];
}

export func tc_at[k: i64] return[i64] {
    if[G_tpos +% k >= G_tlen] {
        return 0;
    };
    return byte_of[G_tdata +% G_tpos +% k];
}

export func t_skip_ws[] {
    limit[tc[] == 32 || tc[] == 9] {
        set G_tpos += 1;
    };
}

// skip whitespace, newlines and comments (inside arrays and tables)
export func t_skip_all[] {
    limit {
        expr c = tc[];
        if[c == 32 || c == 9 || c == 13] {
            set G_tpos += 1;
        } elif[c == 10] {
            set G_tpos += 1;
            set G_tline += 1;
            set G_tlstart = G_tpos;
        } elif[c == 35] {
            limit[tc[] != 10 && tc[] != 0] {
                set G_tpos += 1;
            };
        } else {
            return;
        };
    };
}

export func t_bare[c: i64] return[i64] {
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c == 45] {
        return 1;
    };
    return 0;
}

// a quoted string at the current position -> its decoded text in b
export func t_string[b: i64] return[i64] {
    expr q = tc[];
    set G_tpos += 1;
    limit[tc[] != q] {
        expr c = tc[];
        if[c == 10 || c == 0] {
            toml_error["unterminated string"];
            return 0;
        };
        if[c == 92 && q == 34] {
            set G_tpos += 1;
            expr e = tc[];
            if[e == 110] {
                buf_byte[b, 10];
            } elif[e == 116] {
                buf_byte[b, 9];
            } elif[e == 114] {
                buf_byte[b, 13];
            } elif[e == 34 || e == 92] {
                buf_byte[b, e];
            } else {
                toml_error["unsupported escape in a string"];
                return 0;
            };
        } else {
            buf_byte[b, c];
        };
        set G_tpos += 1;
    };
    set G_tpos += 1;
    return 1;
}

// a key (bare or quoted, dotted) appended to b
export func t_key[b: i64] return[i64] {
    limit {
        t_skip_ws[];
        expr c = tc[];
        if[c == 34 || c == 39] {
            if[t_string[b] == 0] {
                return 0;
            };
        } elif[t_bare[c] == 1] {
            limit[t_bare[tc[]] == 1] {
                buf_byte[b, tc[]];
                set G_tpos += 1;
            };
        } else {
            toml_error["expected a key"];
            return 0;
        };
        t_skip_ws[];
        if[tc[] != 46] {
            return 1;
        };
        set G_tpos += 1;
        buf_byte[b, 46];
    };
    return 1;
}

// skip a balanced [...] or {...} value (strings and comments respected)
export func t_skip_group[] return[i64] {
    mut depth: i64 = 0;
    limit {
        expr c = tc[];
        if[c == 0] {
            toml_error["unclosed array or table"];
            return 0;
        };
        if[c == 34 || c == 39] {
            expr junk = buf_new[16];
            if[t_string[junk] == 0] {
                return 0;
            };
        } elif[c == 35 || c == 10] {
            t_skip_all[];
        } else {
            if[c == 91 || c == 123] {
                set depth += 1;
            };
            if[c == 93 || c == 125] {
                set depth -= 1;
            };
            set G_tpos += 1;
            if[depth == 0] {
                return 1;
            };
        };
    };
    return 1;
}

// the toml file's diagnostic source id, registered on first use
export func toml_sid[t: i64] return[i64] {
    @unsafe {
        if[deref[bitcast[t +% 8, rawptr], i64] < 0] {
            set deref[bitcast[t +% 8, rawptr], i64] = zork_add_source[
                cstr_at[deref[bitcast[t +% 24, rawptr], i64]],
                deref[bitcast[t +% 32, rawptr], i64],
                deref[bitcast[t +% 40, rawptr], i64],
            ];
        };
        return deref[bitcast[t +% 8, rawptr], i64];
    };
}

// parse one value at the current position into an entry's kind and payload
func toml_parse_value[e: i64] return[i64] {
    @unsafe {
        expr v      = tc[];
        expr vstart = G_tpos;
        if[v == 34 || v == 39] {
            expr vb = buf_new[32];
            if[t_string[vb] == 0] {
                return 0;
            };
            set deref[bitcast[e +% 8, rawptr], i64]  = 1;
            set deref[bitcast[e +% 16, rawptr], i64] = buf_cstr_copy[vb];
            set deref[bitcast[e +% 24, rawptr], i64] = buf_len[vb];
            return 1;
        };
        if[v == 91 || v == 123] {
            if[t_skip_group[] == 0] {
                return 0;
            };
            set deref[bitcast[e +% 8, rawptr], i64] = 4;
            if[v == 123] {
                set deref[bitcast[e +% 8, rawptr], i64] = 5;
            };
            set deref[bitcast[e +% 16, rawptr], i64] = fe_cstr_of[G_tdata +% vstart, G_tpos -% vstart];
            set deref[bitcast[e +% 24, rawptr], i64] = G_tpos -% vstart;
            return 1;
        };
        limit[tc[] != 0 && tc[] != 10 && tc[] != 35 && tc[] != 32 && tc[] != 9 && tc[] != 13] {
            set G_tpos += 1;
        };
        expr vn = G_tpos -% vstart;
        if[vn == 0] {
            toml_error["expected a value"];
            return 0;
        };
        set deref[bitcast[e +% 16, rawptr], i64] = fe_cstr_of[G_tdata +% vstart, vn];
        set deref[bitcast[e +% 24, rawptr], i64] = vn;
        if[range_is[G_tdata +% vstart, vn, "true"] == 1 || range_is[G_tdata +% vstart, vn, "false"] == 1] {
            set deref[bitcast[e +% 8, rawptr], i64] = 2;
        } else {
            set deref[bitcast[e +% 8, rawptr], i64] = 3;
            mut k: i64                              = 0;
            limit[k < vn][k +%= 1] {
                expr d = byte_of[G_tdata +% vstart +% k];
                if[(d < 48 || d > 57) && d != 95 && (k != 0 || (d != 43 && d != 45))] {
                    set deref[bitcast[e +% 8, rawptr], i64] = 6;
                };
            };
        };
        return 1;
    };
}

export func toml_parse[path: i64, src: i64] return[i64] {
    @unsafe {
        expr t                                   = fe_alloc[48];
        set deref[bitcast[t +% 8, rawptr], i64]  = 0 -% 1;
        set deref[bitcast[t +% 24, rawptr], i64] = path;
        set deref[bitcast[t +% 32, rawptr], i64] = buf_data[src];
        set deref[bitcast[t +% 40, rawptr], i64] = buf_len[src];
        set G_trec                               = t;
        set G_tdata                              = buf_data[src];
        set G_tlen                               = buf_len[src];
        set G_tpos                               = 0;
        set G_tline                              = 1;
        set G_tlstart                            = 0;
        set G_terr                               = 0;
        mut table: i64                           = fe_alloc[8];
        mut tail: i64                            = 0;
        limit[G_terr == 0] {
            t_skip_all[];
            expr c = tc[];
            if[c == 0] {
                break;
            };
            if[c == 91] {
                // [table] / [[array of tables]]
                set G_tpos += 1;
                mut dbl: i64 = 0;
                if[tc[] == 91] {
                    set G_tpos += 1;
                    set dbl = 1;
                };
                expr tb = buf_new[32];
                if[t_key[tb] == 0] {
                    break;
                };
                if[tc[] != 93 || (dbl == 1 && tc_at[1] != 93)] {
                    toml_error["expected ']' after the table name"];
                    break;
                };
                set G_tpos += 1 +% dbl;
                set table = buf_cstr_copy[tb];
            } else {
                expr kb = buf_new[32];
                if[byte_of[table] != 0] {
                    buf_cstr[kb, cstr_at[table]];
                    buf_byte[kb, 46];
                };
                expr kpos = (G_tline << 24) | (G_tpos -% G_tlstart +% 1);
                if[t_key[kb] == 0] {
                    break;
                };
                if[tc[] != 61] {
                    toml_error["expected '=' after the key"];
                    break;
                };
                set G_tpos += 1;
                t_skip_ws[];
                expr e                                   = fe_alloc[48];
                set deref[bitcast[e, rawptr], i64]       = buf_cstr_copy[kb];
                set deref[bitcast[e +% 32, rawptr], i64] = kpos;
                if[toml_parse_value[e] == 0] {
                    break;
                };
                t_skip_ws[];
                if[tc[] == 35] {
                    limit[tc[] != 10 && tc[] != 0] {
                        set G_tpos += 1;
                    };
                };
                if[tc[] == 13] {
                    set G_tpos += 1;
                };
                if[tc[] != 10 && tc[] != 0] {
                    toml_error["expected the end of the line after the value"];
                    break;
                };
                if[tail == 0] {
                    set deref[bitcast[t, rawptr], i64] = e;
                } else {
                    set deref[bitcast[tail +% 40, rawptr], i64] = e;
                };
                set tail = e;
            };
        };
        return t;
    };
}

// the entry for "table.key", or 0
export func toml_get[t: i64, key_text: cstr] return[i64] {
    @unsafe {
        if[t == 0] {
            return 0;
        };
        mut e: i64 = deref[bitcast[t, rawptr], i64];
        limit[e != 0] {
            if[cstr_eq[deref[bitcast[e, rawptr], i64], key_text] == 1] {
                return e;
            };
            set e = deref[bitcast[e +% 40, rawptr], i64];
        };
        return 0;
    };
}

// ── an entry's fields ──

export func toml_first[t: i64] return[i64] {
    @unsafe {
        return deref[bitcast[t, rawptr], i64];
    };
}

export func toml_entry_key[e: i64] return[i64] {
    @unsafe {
        return deref[bitcast[e, rawptr], i64];
    };
}

// 1 string, 2 true/false, 3 whole number, 4 array, 5 inline table, 6 other
export func toml_entry_kind[e: i64] return[i64] {
    @unsafe {
        return deref[bitcast[e +% 8, rawptr], i64];
    };
}

// a string's decoded text, any other value's source text
export func toml_entry_text[e: i64] return[i64] {
    @unsafe {
        return deref[bitcast[e +% 16, rawptr], i64];
    };
}

export func toml_entry_pos[e: i64] return[i64] {
    @unsafe {
        return deref[bitcast[e +% 32, rawptr], i64];
    };
}

export func toml_entry_next[e: i64] return[i64] {
    @unsafe {
        return deref[bitcast[e +% 40, rawptr], i64];
    };
}

// the directory of a SIGMA.toml, with its trailing '/'
export func toml_dir[t: i64] return[i64] {
    @unsafe {
        return deref[bitcast[t +% 16, rawptr], i64];
    };
}

// D047: entry e of t is not of the kind the setting has
export func toml_kind_error[t: i64, e: i64, kind_text: cstr] {
    expr key: cstr = cstr_at[toml_entry_key[e]];
    zork_what["SIGMA.toml"];
    zork_reason["toml-kind"];
    zork_symbol[key, cstr_len[key]];
    zork_expected[kind_text];
    zork_report[
        PH_DRIVER,
        "D047",
        cat2["Invalid SIGMA.toml: ", cat3[key, " must be ", kind_text]],
        toml_sid[t],
        toml_entry_pos[e],
    ];
}

// D047: entry e of t is a string, but not one of the setting's values
export func toml_value_error[t: i64, e: i64, allowed: cstr] {
    expr key: cstr = cstr_at[toml_entry_key[e]];
    zork_reason["toml-value"];
    zork_what["SIGMA.toml"];
    zork_symbol[key, cstr_len[key]];
    zork_expected[allowed];
    zork_actual[cat3["\"", cstr_at[toml_entry_text[e]], "\""]];
    zork_report[
        PH_DRIVER,
        "D047",
        cat2["Invalid SIGMA.toml: ", cat3[key, " is ", allowed]],
        toml_sid[t],
        toml_entry_pos[e],
    ];
}

// a string setting, or 0; D047 when the key holds another kind of value
export func toml_str[t: i64, key_text: cstr] return[i64] {
    expr e = toml_get[t, key_text];
    if[e == 0] {
        return 0;
    };
    if[toml_entry_kind[e] != 1] {
        toml_kind_error[t, e, "a string"];
        return 0;
    };
    return toml_entry_text[e];
}

// a true/false setting: 1 or 0 (0 when unset); D047 for another kind of value
export func toml_flag[t: i64, key_text: cstr] return[i64] {
    expr e = toml_get[t, key_text];
    if[e == 0] {
        return 0;
    };
    if[toml_entry_kind[e] != 2] {
        toml_kind_error[t, e, "true or false"];
        return 0;
    };
    return cstr_eq[toml_entry_text[e], "true"];
}

// an array-of-strings setting as a vector (empty when unset); D047 for
// another kind of value or element
export func toml_list[t: i64, key_text: cstr] return[i64] {
    expr out = vec_new[];
    expr e   = toml_get[t, key_text];
    if[e == 0] {
        return out;
    };
    if[toml_entry_kind[e] != 4] {
        toml_kind_error[t, e, "an array of strings"];
        return out;
    };
    // the array's own text, read again with the parser's scanner
    expr text   = toml_entry_text[e];
    set G_tdata = text;
    set G_tlen  = cstr_len[cstr_at[text]];
    set G_tpos  = 1;
    limit {
        t_skip_all[];
        expr c = tc[];
        if[c == 93] {
            return out;
        };
        expr b      = buf_new[32];
        mut ok: i64 = 0;
        if[c == 34 || c == 39] {
            set ok = t_string[b];
            t_skip_all[];
        };
        if[ok == 0 || (tc[] != 44 && tc[] != 93)] {
            toml_kind_error[t, e, "an array of strings"];
            return vec_new[];
        };
        vec_push[out, cstr_at[buf_cstr_copy[b]]];
        if[tc[] == 44] {
            set G_tpos += 1;
        };
    };
    return out;
}

mut G_tomlmap: i64 = 0; // toml_in_dir's memo: directory -> its G_tomls cell

// the SIGMA.toml in dir (with its trailing '/'), read once; 0 if none
export func toml_in_dir[dir: i64] return[i64] {
    @unsafe {
        if[G_tomlmap == 0] {
            fe_perm_begin[];
            set G_tomlmap = smap_new[];
            fe_perm_end[];
        };
        expr hit = smap_get[G_tomlmap, dir];
        if[hit != 0] {
            return deref[bitcast[hit +% 8, rawptr], i64];
        };
        expr b = buf_new[128];
        buf_cstr[b, cstr_at[dir]];
        buf_cstr[b, "SIGMA.toml"];
        expr path  = buf_cstr_copy[b];
        mut t: i64 = 0;
        expr src   = read_file[path];
        if[src != 0] {
            set t                                    = toml_parse[path, src];
            set deref[bitcast[t +% 16, rawptr], i64] = dir;
            set deref[bitcast[t +% 24, rawptr], i64] = path;
            fe_note_input[cstr_addr[cat2[toml_mark[], cstr_at[path]]]];
        };
        expr cell                                   = fe_alloc[24];
        set deref[bitcast[cell, rawptr], i64]       = dir;
        set deref[bitcast[cell +% 8, rawptr], i64]  = t;
        set deref[bitcast[cell +% 16, rawptr], i64] = G_tomls;
        set G_tomls                                 = cell;
        smap_put[G_tomlmap, dir, cell];
        return t;
    };
}

// the nearest SIGMA.toml at or above the directory dir (absolute), or 0
export func toml_find_up[dir: i64] return[i64] {
    mut d: i64 = dir;
    limit {
        expr t = toml_in_dir[d];
        if[t != 0] {
            return t;
        };
        expr n = cstr_len[cstr_at[d]];
        if[n <= 1] {
            return 0;
        };
        // the parent: drop the last component of ".../a/"
        mut k: i64 = n -% 1;
        limit[k > 0 && byte_at[d, k -% 1] != '/' as i64][k -%= 1] {};
        if[k == 0] {
            return 0;
        };
        set d = fe_cstr_of[d, k];
    };
    return 0;
}

// --root DIR: the directory holding the project's SIGMA.toml (book 24.12)
export func project_set_root[dir: i64] {
    expr b = buf_new[128];
    buf_cstr[b, path_abs[cstr_at[dir]]];
    if[byte_at[buf_data[b], buf_len[b] -% 1] != '/' as i64] {
        buf_byte[b, 47];
    };
    set G_proj     = toml_in_dir[buf_cstr_copy[b]];
    set G_proj_set = 1;
    if[G_proj == 0] {
        expr m = buf_new[96];
        buf_cstr[m, "--root: no SIGMA.toml in "];
        buf_cstr[m, cstr_at[dir]];
        zork_what["SIGMA.toml"];
        zork_reason["root-no-toml"];
        zork_report[PH_DRIVER, "D039", cstr_at[buf_cstr_copy[m]], 0 -% 1, 0];
    };
}

export func project_toml[] return[i64] {
    if[G_proj_set == 0] {
        set G_proj_set = 1;
        expr b         = buf_new[128];
        buf_cstr[b, proj_cwd[]];
        buf_byte[b, 47];
        set G_proj = toml_find_up[path_norm_dir[buf_cstr_copy[b]]];
    };
    return G_proj;
}

// the explicit or cwd-discovered project's root directory, with a trailing '/'
export func project_root_dir[] return[i64] {
    expr t = project_toml[];
    if[t == 0] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[t +% 16, rawptr], i64];
    };
}

// "/a/b/" stays "/a/b/" after normalizing ("/" for the root)
export func path_norm_dir[d: i64] return[i64] {
    expr p: cstr = cstr_at[path_norm[d]];
    expr b       = buf_new[128];
    buf_cstr[b, p];
    if[buf_len[b] == 0 || byte_at[buf_data[b], buf_len[b] -% 1] != '/' as i64] {
        buf_byte[b, 47];
    };
    return buf_cstr_copy[b];
}

// the SIGMA.toml that governs the module at path: the nearest one at or
// above its directory (nested roots, book 18.6), else the project's
export func module_toml[path: i64] return[i64] {
    expr t = toml_find_up[cstr_addr[path_dir[cstr_addr[path_abs[cstr_at[path]]]]]];
    if[t != 0] {
        return t;
    };
    return project_toml[];
}

// the module's project root directory (with '/'), or 0 without a SIGMA.toml
export func module_root_dir[path: i64] return[i64] {
    @unsafe {
        expr t = module_toml[path];
        if[t == 0] {
            return 0;
        };
        return deref[bitcast[t +% 16, rawptr], i64];
    };
}

// the global mode (book 18.2.4): [sigma] mode, or [build] mode (24.2)
export func toml_mode[t: i64] return[i64] {
    @unsafe {
        mut m: i64 = toml_str[t, "sigma.mode"];
        if[m == 0] {
            set m = toml_str[t, "build.mode"];
        };
        if[m == 0] {
            return 0;
        };
        if[cstr_eq[m, "classic"] == 0 && cstr_eq[m, "mixed"] == 0 && cstr_eq[m, "functional"] == 0] {
            expr e       = toml_get[t, "sigma.mode"];
            mut pos: i64 = 0;
            if[e != 0] {
                set pos = deref[bitcast[e +% 32, rawptr], i64];
            } else {
                set pos = deref[bitcast[toml_get[t, "build.mode"] +% 32, rawptr], i64];
            };
            zork_what["SIGMA.toml"];
            zork_reason["toml-value"];
            zork_symbol["mode", cstr_len["mode"]];
            zork_expected["\"classic\", \"mixed\" or \"functional\""];
            zork_actual[cat3["\"", cstr_at[m], "\""]];
            zork_report[
                PH_DRIVER,
                "D047",
                "Invalid SIGMA.toml: mode is \"classic\", \"mixed\" or \"functional\"",
                toml_sid[t],
                pos,
            ];
            return 0;
        };
        return m;
    };
}

// is s a target name sigc accepts?
func is_target_name[s: str] return[i64] {
    return match s {
        "amd64" => 1,
        "arm64" => 1,
        "rv64" => 1,
        "arm32" => 1,
        _ => 0,
    };
}

// a GNU triple (book 30.2) -> amd64 / arm64 / rv64, or 0
export func triple_target[tr: i64] return[i64] {
    expr n = cstr_len[cstr_at[tr]];
    if[n >= 6 && mem_eq[tr, 6, "x86_64", 6] == 1] {
        return cstr_addr["amd64"];
    };
    if[n >= 7 && mem_eq[tr, 7, "aarch64", 7] == 1] {
        return cstr_addr["arm64"];
    };
    if[n >= 7 && mem_eq[tr, 7, "riscv64", 7] == 1] {
        return cstr_addr["rv64"];
    };
    // arm32: the 32-bit ARM target (4-byte pointers); only the frontend
    // half exists so far, so it stops at sigIL (-S)
    if[n >= 4 && mem_eq[tr, 4, "arm-", 4] == 1] {
        return cstr_addr["arm32"];
    };
    if[is_target_name[str_of[tr, cstr_len[cstr_at[tr]]]] == 1] {
        return tr;
    };
    return 0;
}

// the configured target ([sigma] target / [build] target), checked
export func toml_target[t: i64] return[i64] {
    @unsafe {
        mut key: cstr = "sigma.target";
        mut tr: i64   = toml_str[t, key];
        if[tr == 0] {
            set key = "build.target";
            set tr  = toml_str[t, key];
        };
        if[tr == 0] {
            return 0;
        };
        expr tg = triple_target[tr];
        if[tg == 0 || (cstr_len[cstr_at[tr]] > 6 && contains[tr, "linux"] == 0)] {
            expr m = buf_new[96];
            buf_cstr[m, "Unsupported target "];
            buf_cstr[m, cstr_at[tr]];
            buf_cstr[m, ": sigil targets x86_64-, aarch64- and riscv64-linux-gnu"];
            zork_what["build.target"];
            zork_reason["target"];
            zork_actual[cstr_at[tr]];
            zork_expected["x86_64-linux-gnu, aarch64-linux-gnu or riscv64-linux-gnu"];
            zork_report[
                PH_DRIVER,
                "D046",
                cstr_at[buf_cstr_copy[m]],
                toml_sid[t],
                deref[bitcast[toml_get[t, key] +% 32, rawptr], i64],
            ];
            return 0;
        };
        return tg;
    };
}

export func contains[s: i64, w_text: cstr] return[i64] {
    expr w: cstr = w_text;
    expr n       = cstr_len[cstr_at[s]];
    expr m       = cstr_len[w];
    mut i: i64   = 0;
    limit[i +% m <= n][i +%= 1] {
        if[mem_eq[s +% i, m, w, m] == 1] {
            return 1;
        };
    };
    return 0;
}

// "O2" / "-O2" -> the sigil flag (-Os: sigil has no size level, -O1)
export func opt_flag[o: i64] return[i64] {
    mut p: i64 = o;
    if[byte_of[p] == '-' as i64] {
        set p = p +% 1;
    };
    if[cstr_eq[p, "O0"] == 1] { return cstr_addr["-O0"]; };
    if[cstr_eq[p, "O1"] == 1 || cstr_eq[p, "Os"] == 1] { return cstr_addr["-O1"]; };
    if[cstr_eq[p, "O2"] == 1 || cstr_eq[p, "O3"] == 1] { return cstr_addr["-O2"]; };
    return 0;
}

export func fe_note_input[path: i64] {
    @unsafe {
        expr c                                  = fe_alloc[16];
        set deref[bitcast[c, rawptr], i64]      = path;
        set deref[bitcast[c +% 8, rawptr], i64] = G_inputs;
        set G_inputs                            = c;
    };
}

export func fe_note_nocache[] {
    set G_nocache = 1;
}

// the path of a SIGMA.toml input, or 0 for any other input
export func toml_input[path: i64] return[i64] {
    expr n = cstr_len[toml_mark[]];
    if[cstr_len[cstr_at[path]] > n && mem_eq[path, n, toml_mark[], n] == 1] {
        return path +% n;
    };
    return 0;
}

// every file the compilation read, one absolute path per line; a header
// or internc block makes the line "!nocache" (their C includes are not
// tracked). marks: 1 keeps the SIGMA.toml mark, for a module's inputs file
export func write_deps[outp: i64, marks: i64] return[i64] {
    @unsafe {
        expr b = buf_new[1024];
        if[G_nocache == 1] {
            buf_cstr[b, "!nocache\n"];
        };
        mut c: i64 = G_inputs;
        limit[c != 0] {
            mut f: i64 = deref[bitcast[c, rawptr], i64];
            expr tp    = toml_input[f];
            if[tp != 0] {
                set f = tp;
                if[marks == 1] {
                    buf_cstr[b, toml_mark[]];
                };
            };
            buf_cstr[b, path_abs[cstr_at[f]]];
            buf_byte[b, 10];
            set c = deref[bitcast[c +% 8, rawptr], i64];
        };
        // atomic: two concurrent --unit compiles of one module may write it
        expr tmp = cat3[cstr_at[outp], ".tmp", cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]]];
        if[write_file[tmp, b] != 0] {
            return 0 -% 1;
        };
        if[fe_syscall[SYS_RENAME, tmp, outp, 0, 0, 0] != 0] {
            return 0 -% 1;
        };
        return 0;
    };
}
