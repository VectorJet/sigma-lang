// sigc/main.sig — the sigc driver, written in Sigma.
//
// Replaces seed/main.sig and must behave identically: argument handling,
// lexing the input, splicing every use[...] module (recursively), the
// tokens.bin / ast.bin dumps, and running parser -> semantic -> codegen,
// with the same diagnostics and exit codes.
//
// ── Interface ───────────────────────────────────────────────────────────
//   _start         process entry (argc/argv on the stack).
//
// ── Layout ──────────────────────────────────────────────────────────────
// The @asm block is the ABI shim: the entry point, the syscall, mmap and
// memcpy primitives, and the buffers. Sigma reaches the buffers and the
// other modules' data through the main_data address table:
// qword[G_md + MD_*]. The other modules' entry points are plain Sigma
// functions, called directly. build.sh keeps only sigc/main.exports
// global.

declare op[main_abi] = @asm {
extern lex_overflow
extern lex_err_kind
extern parse_error_occurred
extern out_path_ptr
extern object_mode
extern g_zork_name1
extern g_zork_name2

global _start

section .data
align 8
main_data:
    dq object_mode              // +0   qword (codegen)
    dq out_path_ptr             // +8   qword (codegen)
    dq lex_overflow             // +16  byte  (lexer)
    dq lex_err_kind             // +24  qword (lexer)
    dq parse_error_occurred     // +32  byte  (parser)
    dq g_zork_name1             // +40  qword (semantic)
    dq g_zork_name2             // +48  qword (semantic)
    dq user_tokens_save         // +56
    dq combined_tokens          // +64
    dq spliced_mods             // +72
    dq path_only_buf            // +80
    dq module_path_buf          // +88
    dq importer_dir_buf         // +96
    dq mod_missing_buf          // +104
    dq mod_missing_tried_buf    // +112
    dq scan_ns_table            // +120
    dq toml_root_prefix         // +128
    dq stat_buf                 // +136
    dq dir_pool                 // +144

section .bss
alignb 8
ffi_align_slot        resq 1    // scratch for Sigma's extern-call alignment
stat_buf              resb 144
user_tokens_save      resb 3145728    // lexer MAX_TOKENS x 24
combined_tokens       resb 6291456    // COMBINED_TOKEN_CAP x 24
spliced_mods          resb 64 * 68    // 4-byte length + 64 name bytes
importer_dir_buf      resb 256
path_only_buf         resb 512
module_path_buf       resb 512
mod_missing_buf       resb 128
mod_missing_tried_buf resb 4096
scan_ns_table         resb 96 * 16    // [name_ptr, alias_ptr]
toml_root_prefix      resb 1024
dir_pool              resb 4096 * 256 // one dir buffer per splice depth

section .text
_start:
    mov rdi, [rsp]
    lea rsi, [rsp + 8]
    call main_run
    mov rdi, rax
    mov eax, 60
    syscall

// m_base() -> main_data
m_base:
    lea rax, [main_data]
    ret

// m_sys3(n, a, b, c) -> raw syscall result
m_sys3:
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    syscall
    ret

// m_mmap(len, fd) -> mmap(0, len, PROT_READ, MAP_PRIVATE, fd, 0)
m_mmap:
    mov r8, rsi
    mov rsi, rdi
    xor edi, edi
    mov edx, 1
    mov r10d, 2
    xor r9d, r9d
    mov eax, 9
    syscall
    ret

// m_memcpy(dst, src, n)
m_memcpy:
    mov rcx, rdx
    cld
    rep movsb
    ret
};

extern func[m_base()] return[ptr];
extern func[m_sys3(n[int], a[int], b[int], c[int])] return[int];
extern func[m_mmap(len[int], fd[int])] return[int];
extern func[m_memcpy(dst[ptr], src[ptr], n[int])] return[void];
extern func[lex_file(src[ptr], len[int])] return[int];
extern func[lex_tokens()] return[ptr];
extern func[is_word_token(tok[ptr])] return[int];
extern func[parser_init()] return[void];
extern func[parse_tokens(toks[ptr], cnt[int])] return[ptr];
extern func[ast_pool_base()] return[ptr];
extern func[ast_pool_used()] return[int];
extern func[semantic_run(ast[ptr])] return[int];
extern func[codegen_run(ast[ptr])] return[int];
extern func[ident_equal(a[ptr], b[ptr])] return[int];
extern func[zork_set_source(src[ptr], len[int], path[ptr])] return[void];
extern func[zork_register_source(src[ptr], len[int], path[ptr])] return[int];
extern func[zork_emit(phase[int], kind[int], ctx[int])] return[void];
extern func[zork_use_source(id[int])] return[void];
extern func[sigma_toml_root(out[ptr], cap[int])] return[int];
extern func[sigc_test_run(argc[int], argv[ptr])] return[int];

// main_data offsets (see the shim)
const[int][MD_OBJECT_MODE] = 0;
const[int][MD_OUT_PATH] = 8;
const[int][MD_LEX_OVERFLOW] = 16;
const[int][MD_LEX_ERR_KIND] = 24;
const[int][MD_PARSE_ERR] = 32;
const[int][MD_ZNAME1] = 40;
const[int][MD_ZNAME2] = 48;
const[int][MD_USER_TOKS] = 56;
const[int][MD_COMB_TOKS] = 64;
const[int][MD_SPLICED] = 72;
const[int][MD_PATH_ONLY] = 80;
const[int][MD_MODULE_PATH] = 88;
const[int][MD_IMPORTER_DIR] = 96;
const[int][MD_MISSING] = 104;
const[int][MD_TRIED] = 112;
const[int][MD_SCAN_NS] = 120;
const[int][MD_TOML_ROOT] = 128;
const[int][MD_STAT] = 136;
const[int][MD_DIR_POOL] = 144;

// Combined token budget across the user file and every spliced module.
const[int][COMBINED_CAP] = 262144;
// Zork phases and kinds (sigc/zork_error_handlers.h)
const[int][ZK_PHASE_DRIVER] = 3;
const[int][ZK_PHASE_LEXER] = 4;
const[int][ZK_D001] = 1;
const[int][ZK_D024] = 24;
const[int][ZK_D039] = 39;
const[int][ZK_D041] = 41;
const[int][ZK_D042] = 42;
const[int][ZK_L001] = 1;

// Driver state (zero at load).
expr[G_md] = 0;             // main_data
expr[G_comb_cnt] = 0;       // tokens in combined_tokens
expr[G_user_cnt] = 0;       // tokens in user_tokens_save
expr[G_spliced_cnt] = 0;    // modules recorded (the registry holds 64)
expr[G_scan_ns_cnt] = 0;    // use clauses registered for the D024 check
expr[G_toml_found] = 0;     // sigma_toml_root result
expr[G_importer_len] = 0;   // length of argv[1]'s directory part
expr[G_lex_err_src] = 0;    // source id of the module whose lex failed
expr[G_depth] = 0;          // splice recursion depth (dir_pool slot)
expr[G_comps] = 0;          // component count of the last use clause

// ── small helpers ───────────────────────────────────────────────────────

declare func[exit_with(code[int])] return[void] {
    eval m_sys3[60, code, 0, 0];
}

declare func[driver_fail(kind[int])] return[void] {
    eval zork_emit[ZK_PHASE_DRIVER, kind, 0];
    eval exit_with[1];
}

// main_print_cstr: write a C string to stdout.
declare func[main_print_cstr(s[ptr])] return[void] {
    mut expr[n] = 0;
    limit[][deref[s + n] != 0][n += 1] { };
    eval m_sys3[1, 1, s, n];
}

declare func[cstr_eq(a[ptr], b[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][][k += 1] {
        expr[ca] = deref[a + k];
        if[ca != deref[b + k]] {
            return 0;
        };
        if[ca == 0] {
            return 1;
        };
    };
    return 0;
}



// A lexer error (or a token-buffer overflow): report L### for the source
// that failed, then exit 1.
declare func[lexer_fail()] return[void] {
    if[G_lex_err_src != 0] {
        eval zork_use_source[G_lex_err_src];
    };
    mut expr[kind] = qword[qword[G_md + MD_LEX_ERR_KIND]];
    if[kind == 0] {
        op set[kind] = ZK_L001;
    };
    eval zork_emit[ZK_PHASE_LEXER, kind, 0];
    eval exit_with[1];
}

declare func[lex_failed()] return[int] {
    if[deref[qword[G_md + MD_LEX_OVERFLOW]] != 0] {
        return 1;
    };
    if[qword[qword[G_md + MD_LEX_ERR_KIND]] != 0] {
        return 1;
    };
    return 0;
}

// Append a TT_MODULE (200) marker token to combined_tokens.
declare func[emit_module_marker(src_id[int], ns_len[int], ns_ptr[ptr])] return[void] {
    if[G_comb_cnt >= COMBINED_CAP] {
        eval lexer_fail[];
    };
    expr[t] = qword[G_md + MD_COMB_TOKS] + G_comb_cnt * 24;
    op set[qword[t]] = 200 | ((src_id & 4294967295) << 32);
    op set[qword[t + 8]] = (ns_len & 4294967295) << 32;
    op set[qword[t + 16]] = ns_ptr;
    op set[G_comb_cnt] += 1;
}

// ── use[...] clauses ────────────────────────────────────────────────────

// use_clause: recognize `use [ word ('.' word)* (as word)? ]` at token i of
// bt (end = token count bound). Returns the relative index of the ']'
// and sets G_comps to the component count, or returns 0 if no clause.
declare func[use_clause(bt[ptr], i[int], end[int])] return[int] {
    expr[t] = bt + i * 24;
    if[(qword[t] & 4294967295) != 19] {
        return 0;
    };
    if[(qword[t + 24] & 4294967295) != 50] {
        return 0;
    };
    if[is_word_token[t + 48] == 0] {
        return 0;
    };
    mut expr[comps] = 0;
    mut expr[r] = 2;
    limit[][][] {
        if[i + r >= end] {
            return 0;
        };
        if[is_word_token[bt + (i + r) * 24] == 0] {
            return 0;
        };
        op set[comps] += 1;
        op set[r] += 1;
        if[i + r >= end] {
            break;
        };
        if[(qword[bt + (i + r) * 24] & 4294967295) != 57] {
            break;
        };
        op set[r] += 1;
    };
    if[i + r >= end] {
        return 0;
    };
    if[(qword[bt + (i + r) * 24] & 4294967295) == 31] {
        op set[r] += 1;
        if[i + r >= end] {
            return 0;
        };
        if[is_word_token[bt + (i + r) * 24] == 0] {
            return 0;
        };
        op set[r] += 1;
    };
    if[i + r >= end] {
        return 0;
    };
    if[(qword[bt + (i + r) * 24] & 4294967295) != 51] {
        return 0;
    };
    op set[G_comps] = comps;
    return r;
}

// build_path: "<comp0>/<comp1>/....sig" into path_only_buf from the clause
// at token i of bt (component k is token i + 2 + 2k).
declare func[build_path(bt[ptr], i[int], comps[int])] return[void] {
    mut expr[o] = qword[G_md + MD_PATH_ONLY];
    limit[c = 0][c < comps][c += 1] {
        expr[t] = bt + (i + 2 + 2 * c) * 24;
        expr[s] = qword[t + 16];
        expr[n] = ((qword[t + 8] >> 32) & 4294967295);
        if[c != 0] {
            op set[deref[o]] = 47;
            op set[o] += 1;
        };
        limit[k = 0][k < n][k += 1] {
            op set[deref[o + k]] = deref[s + k];
        };
        op set[o] += n;
    };
    op set[deref[o]] = 46;
    op set[deref[o + 1]] = 115;
    op set[deref[o + 2]] = 105;
    op set[deref[o + 3]] = 103;
    op set[deref[o + 4]] = 0;
}

// compose: <prefix><path_only_buf> into module_path_buf (prefix is a C
// string, or 0 for none). Returns module_path_buf.
declare func[compose(prefix[ptr])] return[ptr] {
    expr[dst] = qword[G_md + MD_MODULE_PATH];
    mut expr[o] = dst;
    if[prefix != 0] {
        limit[k = 0][deref[prefix + k] != 0][k += 1] {
            op set[deref[o]] = deref[prefix + k];
            op set[o] += 1;
        };
    };
    expr[p] = qword[G_md + MD_PATH_ONLY];
    limit[k = 0][deref[p + k] != 0][k += 1] {
        op set[deref[o]] = deref[p + k];
        op set[o] += 1;
    };
    op set[deref[o]] = 0;
    return dst;
}

// D024: register a use clause's namespace (alias 0 = unaliased), exiting if
// an earlier clause in this file already declared it — unless both are
// aliased with different aliases — or bound the same alias elsewhere.
declare func[scan_ns_register(ns[ptr], alias[ptr])] return[void] {
    expr[tbl] = qword[G_md + MD_SCAN_NS];
    expr[cnt] = G_scan_ns_cnt;
    limit[e = 0][e < cnt][e += 1] {
        expr[old_ns] = qword[tbl + e * 16];
        expr[old_alias] = qword[tbl + e * 16 + 8];
        if[ident_equal[old_ns, ns] == 1] {
            if[old_alias == 0] {
                eval driver_fail[ZK_D024];
            };
            if[alias == 0] {
                eval driver_fail[ZK_D024];
            };
            if[ident_equal[old_alias, alias] == 1] {
                eval driver_fail[ZK_D024];
            };
        } elif[alias != 0] {
            if[old_alias != 0] {
                if[ident_equal[old_alias, alias] == 1] {
                    eval driver_fail[ZK_D024];
                };
            };
        };
    };
    if[cnt < 96] {
        op set[qword[tbl + cnt * 16]] = ns;
        op set[qword[tbl + cnt * 16 + 8]] = alias;
        op set[G_scan_ns_cnt] += 1;
    };
}

// The user file declares store[<ns>]: the use is a same-file forward
// namespace declaration, not an import.
declare func[shadowed(ns[ptr], ns_len[int])] return[int] {
    expr[ut] = qword[G_md + MD_USER_TOKS];
    limit[b = 0][b <= G_user_cnt - 3][b += 1] {
        expr[t] = ut + b * 24;
        if[(qword[t] & 4294967295) == 12 && (qword[t + 24] & 4294967295) == 50 && (qword[t + 48] & 4294967295) == 4] {
            if[((qword[t + 48 + 8] >> 32) & 4294967295) == ns_len] {
                expr[s] = qword[t + 64];
                mut expr[same] = 1;
                limit[k = 0][k < ns_len][k += 1] {
                    if[deref[s + k] != deref[ns + k]] {
                        op set[same] = 0;
                        break;
                    };
                };
                if[same == 1] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

// D039: report a module that no search path found, with every candidate
// tried, then exit 1. dir is the importer's directory (a C string).
declare func[report_missing(ns[ptr], ns_len[int], dir[ptr])] return[void] {
    expr[nb] = qword[G_md + MD_MISSING];
    mut expr[n] = ns_len;
    if[n > 127] {
        op set[n] = 127;
    };
    limit[k = 0][k < n][k += 1] {
        op set[deref[nb + k]] = deref[ns + k];
    };
    op set[deref[nb + n]] = 0;

    expr[tb] = qword[G_md + MD_TRIED];
    mut expr[o] = tb;
    op set[deref[o]] = 0;
    mut expr[cands] = 0;
    // <root>/<path>.sig (SIGMA.toml), <dir><path>.sig, <path>.sig,
    // std/<path>.sig
    limit[c = 0][c < 4][c += 1] {
        mut expr[use_it] = 1;
        mut expr[prefix] = 0;
        if[c == 0] {
            op set[prefix] = qword[G_md + MD_TOML_ROOT];
            if[G_toml_found == 0] {
                op set[use_it] = 0;
            };
        } elif[c == 1] {
            op set[prefix] = dir;
        } elif[c == 3] {
            op set[prefix] = "std/";
        };
        if[use_it == 1] {
            expr[p] = compose[prefix];
            if[cands != 0] {
                op set[deref[o]] = 44;
                op set[deref[o + 1]] = 32;
                op set[o] += 2;
            };
            op set[cands] += 1;
            limit[k = 0][deref[p + k] != 0][k += 1] {
                op set[deref[o]] = deref[p + k];
                op set[o] += 1;
            };
            op set[deref[o]] = 0;
        };
    };
    op set[qword[qword[G_md + MD_ZNAME1]]] = nb;
    op set[qword[qword[G_md + MD_ZNAME2]]] = tb;
    eval driver_fail[ZK_D039];
}

// try_open: open composed candidate, returning the fd (negative = failed).
declare func[try_open(prefix[ptr])] return[int] {
    return m_sys3[2, compose[prefix], 0, 0];
}

// ── the module splicer ──────────────────────────────────────────────────

// splice_module_file: find the module file for use clause ns (path in
// path_only_buf), skip it if already spliced, else emit its TT_MODULE
// marker, lex it, append its tokens, and splice its own use clauses
// (resolved against its directory). Returns 1 if spliced, 0 if skipped.
declare func[splice_module_file(ns[ptr], ns_len[int], dir[ptr], dir_len[int])] return[int] {
    mut expr[fd] = 0 - 1;
    if[G_toml_found != 0] {
        op set[fd] = try_open[qword[G_md + MD_TOML_ROOT]];
    };
    if[fd < 0] {
        if[(dir_len & 4294967295) != 0] {
            op set[fd] = try_open[dir];
        };
    };
    if[fd < 0] {
        op set[fd] = try_open[0];
    };
    if[fd < 0] {
        op set[fd] = try_open["std/"];
    };
    if[fd < 0] {
        eval report_missing[ns, ns_len, dir];
    };

    // Dedup on the namespace name (first 64 bytes). The name is recorded
    // BEFORE the nested scan below: that is what terminates import cycles.
    mut expr[n] = ns_len & 4294967295;
    if[n > 64] {
        op set[n] = 64;
    };
    expr[reg] = qword[G_md + MD_SPLICED];
    limit[e = 0][e < G_spliced_cnt][e += 1] {
        expr[ent] = reg + e * 68;
        if[(qword[ent] & 4294967295) == n] {
            mut expr[same] = 1;
            limit[k = 0][k < n][k += 1] {
                if[deref[ns + k] != deref[ent + 4 + k]] {
                    op set[same] = 0;
                    break;
                };
            };
            if[same == 1] {
                eval m_sys3[3, fd, 0, 0];
                return 0;
            };
        };
    };
    if[G_spliced_cnt < 64] {
        expr[ent] = reg + G_spliced_cnt * 68;
        op set[deref[ent]] = n;
        op set[deref[ent + 1]] = 0;
        op set[deref[ent + 2]] = 0;
        op set[deref[ent + 3]] = 0;
        limit[k = 0][k < n][k += 1] {
            op set[deref[ent + 4 + k]] = deref[ns + k];
        };
    };
    op set[G_spliced_cnt] += 1;

    // map the file (module_path_buf holds the opened candidate)
    expr[st] = qword[G_md + MD_STAT];
    if[m_sys3[5, fd, st, 0] < 0] {
        eval driver_fail[ZK_D041];
    };
    expr[fsize] = qword[st + 48];
    expr[src] = m_mmap[fsize, fd];
    if[src == 0 - 1] {
        eval driver_fail[ZK_D041];
    };
    expr[path] = qword[G_md + MD_MODULE_PATH];
    expr[src_id] = zork_register_source[src, fsize, path] & 4294967295;
    if[src_id == 4294967295] {
        // the 64-slot source registry is full
        eval driver_fail[ZK_D042];
    };

    // this level's directory buffer
    if[G_depth >= 4096] {
        eval lexer_fail[];
    };
    expr[mydir] = qword[G_md + MD_DIR_POOL] + G_depth * 256;
    op set[G_depth] += 1;
    op set[deref[mydir]] = 0;

    eval emit_module_marker[src_id, ns_len, ns];

    // Lex, then copy the tokens (minus EOF) immediately: the lexer's token
    // array is reused by the next lex.
    expr[cnt] = lex_file[src, fsize];
    expr[toks] = lex_tokens[];
    if[lex_failed[] != 0] {
        op set[G_lex_err_src] = src_id;
        eval lexer_fail[];
    };
    expr[block_start] = G_comb_cnt;
    expr[ncopy] = cnt - 1;
    if[ncopy > 0] {
        if[G_comb_cnt + ncopy > COMBINED_CAP] {
            eval lexer_fail[];
        };
        eval m_memcpy[qword[G_md + MD_COMB_TOKS] + G_comb_cnt * 24, toks, ncopy * 24];
        op set[G_comb_cnt] += ncopy;
    };

    // this module's own directory: module_path_buf up to its last '/'
    mut expr[mydir_len] = 0;
    limit[k = 0][deref[path + k] != 0][k += 1] {
        if[deref[path + k] == 47] {
            op set[mydir_len] = k + 1;
        };
    };
    if[mydir_len != 0] {
        limit[k = 0][k < mydir_len][k += 1] {
            op set[deref[mydir + k]] = deref[path + k];
        };
        op set[deref[mydir + mydir_len]] = 0;
    };
    eval m_sys3[3, fd, 0, 0];

    // Splice this module's own use clauses. Tokens appended by the nested
    // splices land after block_end and are not rescanned here.
    expr[comb] = qword[G_md + MD_COMB_TOKS];
    expr[block_end] = G_comb_cnt;
    mut expr[s] = block_start;
    limit[][s <= block_end - 3][] {
        expr[r] = use_clause[comb, s, block_end];
        if[r == 0] {
            op set[s] += 1;
        } else {
            expr[comps] = G_comps;
            expr[nt] = comb + (s + 2 + 2 * (comps - 1)) * 24;
            expr[sub_ns] = qword[nt + 16];
            expr[sub_len] = ((qword[nt + 8] >> 32) & 4294967295);
            eval build_path[comb, s, comps];
            if[splice_module_file[sub_ns, sub_len, mydir, mydir_len] != 0] {
                // back to this module's namespace for the rest of its decls
                eval emit_module_marker[src_id, ns_len, ns];
            };
            op set[s] += r;
        };
    };
    op set[G_depth] -= 1;
    return 1;
}

// ── the driver ──────────────────────────────────────────────────────────

declare func[usage()] return[void] {
    eval main_print_cstr["usage: ./sigc <file.sig> [--object] [-o <output.s>]\n       ./sigc test [<dir>] [-j N] [--keep]\n"];
    eval exit_with[1];
}

// write_dump: write n bytes at buf to the file at path (D041 on failure).
declare func[write_dump(path[ptr], buf[ptr], n[int])] return[void] {
    // O_WRONLY | O_CREAT | O_TRUNC, mode 0644
    expr[fd] = m_sys3[2, path, 577, 420];
    if[fd < 0] {
        eval driver_fail[ZK_D041];
    };
    eval m_sys3[1, fd, buf, n];
    eval m_sys3[3, fd, 0, 0];
}

declare func[main_run(argc[int], argv[ptr])] return[int] {
    op set[G_md] = m_base[];
    if[argc < 2] {
        eval usage[];
    };

    // --object anywhere after the input file
    limit[i = 2][i < argc][i += 1] {
        if[cstr_eq[qword[argv + i * 8], "--object"] == 1] {
            op set[qword[qword[G_md + MD_OBJECT_MODE]]] = 1;
        };
    };
    // -o <output.s>, only as argv[2] argv[3]; a dangling -o is a usage error
    if[argc == 3] {
        if[cstr_eq[qword[argv + 16], "-o"] == 1] {
            eval usage[];
        };
    } elif[argc >= 4] {
        if[cstr_eq[qword[argv + 16], "-o"] == 1] {
            op set[qword[qword[G_md + MD_OUT_PATH]]] = qword[argv + 24];
        };
    };

    // `sigc test`: the C batch driver (sigc/test_mode.c)
    if[cstr_eq[qword[argv + 8], "test"] == 1] {
        return sigc_test_run[argc, argv];
    };

    // The importer's directory: argv[1] up to its last '/'.
    expr[path] = qword[argv + 8];
    mut expr[dlen] = 0;
    limit[k = 0][deref[path + k] != 0][k += 1] {
        if[deref[path + k] == 47] {
            op set[dlen] = k + 1;
        };
    };
    op set[G_importer_len] = dlen;
    if[dlen != 0] {
        expr[db] = qword[G_md + MD_IMPORTER_DIR];
        eval m_memcpy[db, path, dlen];
        op set[deref[db + dlen]] = 0;
    };

    // SIGMA.toml project root (sigc/toml.c): the first search candidate.
    op set[G_toml_found] = sigma_toml_root[qword[G_md + MD_TOML_ROOT], 1024];

    expr[fd] = m_sys3[2, path, 0, 0];
    if[fd < 0] {
        eval driver_fail[ZK_D041];
    };
    expr[st] = qword[G_md + MD_STAT];
    if[m_sys3[5, fd, st, 0] < 0] {
        eval driver_fail[ZK_D041];
    };
    expr[fsize] = qword[st + 48];
    expr[src] = m_mmap[fsize, fd];
    if[src == 0 - 1] {
        eval driver_fail[ZK_D041];
    };
    eval zork_set_source[src, fsize, path];

    expr[cnt] = lex_file[src, fsize];
    expr[toks] = lex_tokens[];
    if[lex_failed[] != 0] {
        eval lexer_fail[];
    };
    expr[ut] = qword[G_md + MD_USER_TOKS];
    eval m_memcpy[ut, toks, cnt * 24];
    op set[G_user_cnt] = cnt;
    op set[G_comb_cnt] = 0;

    // Splice every use[...] module of the user file.
    limit[i = 0][i <= G_user_cnt - 3][i += 1] {
        expr[r] = use_clause[ut, i, G_user_cnt];
        if[r != 0] {
            expr[comps] = G_comps;
            // namespace path depth is at most 3 (checked before any lookup)
            if[comps >= 4] {
                eval driver_fail[ZK_D001];
            };
            expr[nt] = ut + (i + 2 + 2 * (comps - 1)) * 24;
            expr[ns] = qword[nt + 16];
            expr[ns_len] = ((qword[nt + 8] >> 32) & 4294967295);
            mut expr[alias] = 0;
            expr[ai] = i + 2 * comps + 1;
            if[ai < G_user_cnt] {
                if[(qword[ut + ai * 24] & 4294967295) == 31] {
                    op set[alias] = qword[ut + ai * 24 + 40];
                };
            };
            eval scan_ns_register[ns, alias];
            if[shadowed[ns, ns_len] == 0] {
                eval build_path[ut, i, comps];
                eval splice_module_file[ns, ns_len, qword[G_md + MD_IMPORTER_DIR], G_importer_len];
            };
        };
    };

    // A reset marker returns the parser to the (unnamespaced) main file.
    if[G_spliced_cnt != 0] {
        eval emit_module_marker[0, 0, 0];
    };
    if[G_comb_cnt + G_user_cnt > COMBINED_CAP] {
        eval lexer_fail[];
    };
    expr[comb] = qword[G_md + MD_COMB_TOKS];
    eval m_memcpy[comb + G_comb_cnt * 24, ut, G_user_cnt * 24];
    op set[G_comb_cnt] += G_user_cnt;

    eval write_dump["build/tokens.bin", comb, G_comb_cnt * 24];

    eval parser_init[];
    expr[ast] = parse_tokens[comb, G_comb_cnt];
    if[deref[qword[G_md + MD_PARSE_ERR]] != 0] {
        return 1;
    };
    if[semantic_run[ast] == 0] {
        return 1;
    };
    eval write_dump["build/ast.bin", ast_pool_base[], ast_pool_used[]];
    if[codegen_run[ast] == 0] {
        return 1;
    };
    eval main_print_cstr["AST successfully dumped to build/ast.bin\n"];
    return 0;
}
