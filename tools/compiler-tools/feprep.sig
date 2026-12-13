// feprep.sig <srcdir> <outdir> <module>... — prepare the Sigma frontend's
// modules for the seed compiler (book 32.4: sigma/compiler/production/*.sig).
//
// The frontend modules are Sigma in the seed's dialect (SIGMA.md), compiled
// by bootstrap/legacy/build/sigc in module-object mode, one object per module. For
// each module m this writes <outdir>/m.sig as
//
//     <the module's @asm shim (its first top-level `};`)>
//     <extern func[...] lines for every other module's functions it calls>
//     <the rest of the module, with <srcdir>/defs.sig's constants inlined>
//
// so modules call each other directly and share constants without
// hand-maintained headers. The constants are substituted as literals rather
// than declared: the seed caps a module at 400 top-level declarations (and
// at 100 extern symbols, so only the functions a module calls are
// declared). <outdir>/m.keep lists the symbols the object keeps global: its
// own functions and _start. The seed exports every local's var_* slot,
// which would otherwise collide between modules at link time.
//
// The modules are named in link order; externs follow that order. Written in
// the seed's dialect as one self-contained module, so the bootstrap compiler
// builds it with no other tool (tools/compiler-tools/sigc0.sh, build.sig).

declare op[fp_abi] = @asm {
global _start
extern fp_main

section .bss
alignb 8
ffi_align_slot resq 1

section .text
_start:
    mov rdi, [rsp]
    lea rsi, [rsp + 8]
    and rsp, -16
    call fp_main
    mov rdi, rax
    mov eax, 60
    syscall

// fp_sys3(n, a, b, c) -> raw syscall result
fp_sys3:
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    syscall
    ret

// fp_mmap(len) -> anonymous read/write mapping
fp_mmap:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    ret

// fp_memcpy(dst, src, n)
fp_memcpy:
    mov rcx, rdx
    cld
    rep movsb
    ret
section .text
};

extern func[fp_sys3(n[int], a[int], b[int], c[int])] return[int];
extern func[fp_mmap(len[int])] return[ptr];
extern func[fp_memcpy(dst[ptr], src[ptr], n[int])] return[void];

const[int][ARENA_CHUNK] = 67108864;
const[int][MAX_EXTERNS] = 100;   // the seed codegen's extern-symbol table size
const[int][MAX_DECLS] = 400;     // the seed parser's top-level declaration limit

// a declared function: +0 name, +8 parameter text, +16 return type
const[int][FN_SIZE] = 24;

expr[G_arena] = 0;
expr[G_arena_end] = 0;

// ── memory and output ───────────────────────────────────────────────────

declare func[fp_exit(code[int])] return[void] {
    eval fp_sys3[60, code, 0, 0];
}

declare func[fp_alloc(n[int])] return[ptr] {
    expr[need] = (n + 7) & (0 - 8);
    if[need > ARENA_CHUNK / 4] {
        expr[big] = fp_mmap[need];
        if[big < 0] {
            eval die["feprep: out of memory"];
        };
        return big;
    };
    if[G_arena + need > G_arena_end] {
        expr[chunk] = fp_mmap[ARENA_CHUNK];
        if[chunk < 0] {
            eval die["feprep: out of memory"];
        };
        op set[G_arena] = chunk;
        op set[G_arena_end] = chunk + ARENA_CHUNK;
    };
    expr[p] = G_arena;
    op set[G_arena] = G_arena + need;
    return p;
}

declare func[fp_copy(d[ptr], s[ptr], n[int])] return[void] {
    if[n > 0] {
        eval fp_memcpy[d, s, n];
    };
}

declare func[cstr_len(s[ptr])] return[int] {
    mut expr[n] = 0;
    limit[][deref[s + n] != 0][n += 1] { };
    return n;
}

declare func[cstr_of(p[ptr], n[int])] return[ptr] {
    expr[d] = fp_alloc[n + 1];
    eval fp_copy[d, p, n];
    return d;
}

// byte buffer: +0 data, +8 length, +16 capacity
declare func[buf_new(cap0[int])] return[ptr] {
    mut expr[c] = cap0;
    if[c < 16] {
        op set[c] = 16;
    };
    expr[b] = fp_alloc[24];
    op set[qword[b]] = fp_alloc[c];
    op set[qword[b + 8]] = 0;
    op set[qword[b + 16]] = c;
    return b;
}

declare func[buf_mem(b[ptr], p[ptr], n[int])] return[void] {
    expr[len0] = qword[b + 8];
    mut expr[c] = qword[b + 16];
    if[len0 + n + 1 > c] {
        limit[][len0 + n + 1 > c][] {
            op set[c] = c * 2;
        };
        expr[d] = fp_alloc[c];
        eval fp_copy[d, qword[b], len0];
        op set[qword[b]] = d;
        op set[qword[b + 16]] = c;
    };
    eval fp_copy[qword[b] + len0, p, n];
    op set[qword[b + 8]] = len0 + n;
    // always NUL-terminated past the end
    op set[deref[qword[b] + len0 + n]] = 0;
}

declare func[buf_cstr(b[ptr], s[ptr])] return[void] {
    eval buf_mem[b, s, cstr_len[s]];
}

declare func[buf_int(b[ptr], v[int])] return[void] {
    expr[tmp] = fp_alloc[24];
    mut expr[k] = 0;
    mut expr[x] = v;
    if[x == 0] {
        eval buf_cstr[b, "0"];
        return;
    };
    limit[][x > 0][] {
        op set[deref[tmp + 22 - k]] = 48 + x % 10;
        op set[x] = x / 10;
        op set[k] += 1;
    };
    eval buf_mem[b, tmp + 23 - k, k];
}

declare func[err_buf(b[ptr])] return[void] {
    eval fp_sys3[1, 2, qword[b], qword[b + 8]];
}

// die(msg): msg and a newline on stderr, exit status 1
declare func[die(msg[ptr])] return[void] {
    expr[b] = buf_new[256];
    eval buf_cstr[b, msg];
    eval buf_cstr[b, "\n"];
    eval err_buf[b];
    eval fp_exit[1];
}

// ── strings ─────────────────────────────────────────────────────────────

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

// byte order (Python's str order for ASCII): <0, 0, >0
declare func[cstr_cmp(a[ptr], b[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][][k += 1] {
        expr[ca] = deref[a + k];
        expr[cb] = deref[b + k];
        if[ca != cb || ca == 0] {
            return ca - cb;
        };
    };
    return 0;
}

// the n bytes at p equal the C string c
declare func[range_is(p[ptr], n[int], c[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        expr[ch] = deref[c + k];
        if[ch == 0 || ch != deref[p + k]] {
            return 0;
        };
    };
    if[deref[c + n] == 0] {
        return 1;
    };
    return 0;
}

declare func[starts(s[ptr], w[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][deref[w + k] != 0][k += 1] {
        if[deref[s + k] != deref[w + k]] {
            return 0;
        };
    };
    return 1;
}

// the first occurrence of w in s at or after offset k, or -1
declare func[find_from(s[ptr], k0[int], w[ptr])] return[int] {
    expr[m] = cstr_len[w];
    mut expr[k] = k0;
    limit[][deref[s + k] != 0][k += 1] {
        if[deref[s + k] == deref[w] && range_is[s + k, m, w] == 1] {
            return k;
        };
    };
    return 0 - 1;
}

// [A-Za-z_]
declare func[is_ident0(c[int])] return[int] {
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95] {
        return 1;
    };
    return 0;
}

// [A-Za-z0-9_]
declare func[is_ident(c[int])] return[int] {
    if[is_ident0[c] == 1 || (c >= 48 && c <= 57)] {
        return 1;
    };
    return 0;
}

// a \w character (Python's word boundaries): ASCII alnum, _, or non-ASCII
declare func[is_wordc(c[int])] return[int] {
    if[is_ident[c] == 1 || c >= 128] {
        return 1;
    };
    return 0;
}

// the length of the \w run at p
declare func[word_len(p[ptr])] return[int] {
    mut expr[n] = 0;
    limit[][deref[p + n] != 0 && is_wordc[deref[p + n]] == 1][n += 1] { };
    return n;
}

// p[0..n) is an identifier: [A-Za-z_][A-Za-z0-9_]*
declare func[ident_run(p[ptr], n[int])] return[int] {
    if[n == 0 || is_ident0[deref[p]] == 0] {
        return 0;
    };
    mut expr[k] = 1;
    limit[][k < n][k += 1] {
        if[is_ident[deref[p + k]] == 0] {
            return 0;
        };
    };
    return 1;
}

// ── string-keyed hash map: +0 table, +8 capacity; entries key, value ────

declare func[str_hash(s[ptr])] return[int] {
    mut expr[h] = 1469598103934665603;
    mut expr[k] = 0;
    limit[][deref[s + k] != 0][k += 1] {
        op set[h] = (h ^ deref[s + k]) * 1099511628211;
    };
    return h & 9223372036854775807;
}

declare func[map_new(count[int])] return[ptr] {
    mut expr[c] = 64;
    limit[][c < count * 2][] {
        op set[c] = c * 2;
    };
    expr[m] = fp_alloc[16];
    op set[qword[m]] = fp_alloc[c * 16];
    op set[qword[m + 8]] = c;
    return m;
}

declare func[map_slot(m[ptr], k[ptr])] return[ptr] {
    expr[mask] = qword[m + 8] - 1;
    mut expr[i] = str_hash[k] & mask;
    limit[][][] {
        expr[e] = qword[m] + i * 16;
        if[qword[e] == 0 || cstr_eq[qword[e], k] == 1] {
            return e;
        };
        op set[i] = (i + 1) & mask;
    };
    return 0;
}

declare func[map_put(m[ptr], k[ptr], v[int])] return[void] {
    expr[e] = map_slot[m, k];
    op set[qword[e]] = k;
    op set[qword[e + 8]] = v;
}

// the value for k, or 0 when absent
declare func[map_get(m[ptr], k[ptr])] return[int] {
    expr[e] = map_slot[m, k];
    if[qword[e] == 0] {
        return 0;
    };
    return qword[e + 8];
}

// ── vectors of pointers: +0 data, +8 length, +16 capacity ──────────────

declare func[pv_new()] return[ptr] {
    expr[v] = fp_alloc[24];
    op set[qword[v]] = fp_alloc[128];
    op set[qword[v + 8]] = 0;
    op set[qword[v + 16]] = 16;
    return v;
}

declare func[pv_push(v[ptr], x[ptr])] return[void] {
    expr[n] = qword[v + 8];
    if[n == qword[v + 16]] {
        expr[d] = fp_alloc[n * 16];
        eval fp_copy[d, qword[v], n * 8];
        op set[qword[v]] = d;
        op set[qword[v + 16]] = n * 2;
    };
    op set[qword[qword[v] + n * 8]] = x;
    op set[qword[v + 8]] = n + 1;
}

declare func[pv_len(v[ptr])] return[int] {
    return qword[v + 8];
}

declare func[pv_at(v[ptr], i[int])] return[ptr] {
    return qword[qword[v] + i * 8];
}

// ── files ───────────────────────────────────────────────────────────────

// the whole file as a NUL-terminated string, or 0
declare func[read_text(path[ptr])] return[ptr] {
    expr[fd] = fp_sys3[2, path, 0, 0];
    if[fd < 0] {
        return 0;
    };
    expr[b] = buf_new[65536];
    expr[chunk] = fp_alloc[65536];
    limit[][][] {
        expr[got] = fp_sys3[0, fd, chunk, 65536];
        if[got < 0] {
            return 0;
        };
        if[got == 0] {
            break;
        };
        eval buf_mem[b, chunk, got];
    };
    eval fp_sys3[3, fd, 0, 0];
    return qword[b];
}

declare func[write_buf(path[ptr], b[ptr])] return[void] {
    expr[fd] = fp_sys3[2, path, 577, 420];
    if[fd < 0] {
        expr[e] = buf_new[256];
        eval buf_cstr[e, "feprep: cannot write "];
        eval buf_cstr[e, path];
        eval die[qword[e]];
    };
    mut expr[off] = 0;
    limit[][off < qword[b + 8]][] {
        expr[w] = fp_sys3[1, fd, qword[b] + off, qword[b + 8] - off];
        if[w <= 0] {
            eval die["feprep: write failed"];
        };
        op set[off] += w;
    };
    eval fp_sys3[3, fd, 0, 0];
}

declare func[path_of(dir[ptr], name[ptr], ext[ptr])] return[ptr] {
    expr[b] = buf_new[256];
    eval buf_cstr[b, dir];
    eval buf_cstr[b, "/"];
    eval buf_cstr[b, name];
    eval buf_cstr[b, ext];
    return qword[b];
}

// ── the modules ─────────────────────────────────────────────────────────

// const[int][NAME] = DIGITS; at the start of a line -> the constants map
declare func[load_consts(text[ptr])] return[ptr] {
    // the maps never grow: size them for every line being a constant
    expr[m] = map_new[cstr_len[text] / 16 + 64];
    mut expr[p] = 0;
    limit[][deref[text + p] != 0][] {
        expr[ln] = text + p;
        if[starts[ln, "const[int]["] == 1] {
            expr[nm] = ln + 11;
            expr[nl] = word_len[nm];
            if[ident_run[nm, nl] == 1 && starts[nm + nl, "] = "] == 1] {
                expr[dg] = nm + nl + 4;
                mut expr[k] = 0;
                limit[][deref[dg + k] >= 48 && deref[dg + k] <= 57][k += 1] { };
                if[k > 0 && deref[dg + k] == 59] {
                    eval map_put[m, cstr_of[nm, nl], cstr_of[dg, k]];
                };
            };
        };
        expr[nx] = find_from[text, p, "\n"];
        if[nx < 0] {
            break;
        };
        op set[p] = nx + 1;
    };
    return m;
}

// is the line at ln (to its newline) a function header? Then the function:
// ^declare func\[(NAME)\((.*?)\)\]\s*return\[([^\]]*)\]
declare func[parse_decl(ln[ptr])] return[ptr] {
    if[starts[ln, "declare func["] == 0] {
        return 0;
    };
    expr[nm] = ln + 13;
    mut expr[nl] = 0;
    if[is_ident0[deref[nm]] == 1] {
        op set[nl] = 1;
        limit[][is_ident[deref[nm + nl]] == 1][nl += 1] { };
    };
    if[nl == 0 || deref[nm + nl] != 40] {
        return 0;
    };
    expr[ps] = nm + nl + 1;
    // the shortest parameter text after which the rest of the header matches
    mut expr[k] = 0;
    limit[][deref[ps + k] != 0 && deref[ps + k] != 10][k += 1] {
        if[deref[ps + k] == 41 && deref[ps + k + 1] == 93] {
            mut expr[q] = k + 2;
            limit[][deref[ps + q] == 32 || deref[ps + q] == 9][q += 1] { };
            if[starts[ps + q, "return["] == 1] {
                expr[rs] = ps + q + 7;
                mut expr[r] = 0;
                limit[][deref[rs + r] != 0 && deref[rs + r] != 10 && deref[rs + r] != 93][r += 1] { };
                if[deref[rs + r] == 93] {
                    expr[f] = fp_alloc[FN_SIZE];
                    op set[qword[f]] = cstr_of[nm, nl];
                    op set[qword[f + 8]] = cstr_of[ps, k];
                    op set[qword[f + 16]] = cstr_of[rs, r];
                    return f;
                };
            };
        };
    };
    return 0;
}

// the functions a module declares, in order
declare func[module_funcs(text[ptr])] return[ptr] {
    expr[v] = pv_new[];
    mut expr[p] = 0;
    limit[][deref[text + p] != 0][] {
        expr[f] = parse_decl[text + p];
        if[f != 0] {
            eval pv_push[v, f];
        };
        expr[nx] = find_from[text, p, "\n"];
        if[nx < 0] {
            break;
        };
        op set[p] = nx + 1;
    };
    return v;
}

// every identifier written directly before a '[' (a call, or an index)
declare func[used_names(text[ptr])] return[ptr] {
    // at most one name per two bytes ("a[")
    expr[m] = map_new[cstr_len[text] / 2 + 64];
    mut expr[p] = 0;
    limit[][deref[text + p] != 0][] {
        if[is_wordc[deref[text + p]] == 1] {
            expr[n] = word_len[text + p];
            if[deref[text + p + n] == 91 && ident_run[text + p, n] == 1] {
                eval map_put[m, cstr_of[text + p, n], 1];
            };
            op set[p] += n;
        } else {
            op set[p] += 1;
        };
    };
    return m;
}

// words of seg[0..n) with the constants' values substituted, into b
declare func[subst_words(b[ptr], seg[ptr], n[int], consts[ptr])] return[void] {
    mut expr[p] = 0;
    mut expr[st] = 0;
    limit[][p < n][] {
        if[is_wordc[deref[seg + p]] == 1] {
            mut expr[w] = 0;
            limit[][p + w < n && is_wordc[deref[seg + p + w]] == 1][w += 1] { };
            if[ident_run[seg + p, w] == 1] {
                expr[v] = map_get[consts, cstr_of[seg + p, w]];
                if[v != 0] {
                    eval buf_mem[b, seg + st, p - st];
                    eval buf_cstr[b, v];
                    op set[st] = p + w;
                };
            };
            op set[p] += w;
        } else {
            op set[p] += 1;
        };
    };
    eval buf_mem[b, seg + st, n - st];
}

// the end of the string literal starting at s[q] = '"' ("(?:\\.|[^"\\])*"),
// or -1 when it does not close
declare func[string_end(s[ptr], q[int])] return[int] {
    mut expr[k] = q + 1;
    limit[][deref[s + k] != 0][] {
        expr[c] = deref[s + k];
        if[c == 34] {
            return k + 1;
        };
        if[c == 92] {
            // \\. : any character but a newline after the backslash
            if[deref[s + k + 1] == 0 || deref[s + k + 1] == 10] {
                return 0 - 1;
            };
            op set[k] += 2;
        } else {
            op set[k] += 1;
        };
    };
    return 0 - 1;
}

// text with the constants inlined everywhere outside string literals and
// // comments, into b
declare func[inline_consts(b[ptr], text[ptr], consts[ptr])] return[void] {
    mut expr[q] = 0;
    mut expr[last] = 0;
    limit[][deref[text + q] != 0][] {
        mut expr[e] = 0 - 1;
        if[deref[text + q] == 34] {
            op set[e] = string_end[text, q];
        } elif[deref[text + q] == 47 && deref[text + q + 1] == 47] {
            op set[e] = q + 2;
            limit[][deref[text + e] != 0 && deref[text + e] != 10][e += 1] { };
        };
        if[e < 0] {
            op set[q] += 1;
        } else {
            eval subst_words[b, text + last, q - last, consts];
            eval buf_mem[b, text + q, e - q];
            op set[q] = e;
            op set[last] = e;
        };
    };
    eval subst_words[b, text + last, q - last, consts];
}

// the lines of b starting with declare func[, extern func[, const[ or expr[
declare func[count_decls(b[ptr])] return[int] {
    expr[t] = qword[b];
    mut expr[count] = 0;
    mut expr[p] = 0;
    limit[][deref[t + p] != 0][] {
        expr[ln] = t + p;
        if[starts[ln, "declare func["] == 1 || starts[ln, "extern func["] == 1 || starts[ln, "const["] == 1 || starts[ln, "expr["] == 1] {
            op set[count] += 1;
        };
        expr[nx] = find_from[t, p, "\n"];
        if[nx < 0] {
            break;
        };
        op set[p] = nx + 1;
    };
    return count;
}

// sort a vector of C strings in place (insertion sort; modules are small)
declare func[sort_names(v[ptr])] return[void] {
    expr[d] = qword[v];
    mut expr[i] = 1;
    limit[][i < pv_len[v]][i += 1] {
        expr[x] = qword[d + i * 8];
        mut expr[j] = i;
        limit[][j > 0 && cstr_cmp[qword[d + (j - 1) * 8], x] > 0][j -= 1] {
            op set[qword[d + j * 8]] = qword[d + (j - 1) * 8];
        };
        op set[qword[d + j * 8]] = x;
    };
}

declare func[fp_main(argc[int], argv[ptr])] return[int] {
    if[argc < 4] {
        eval die["usage: feprep <srcdir> <outdir> <module>..."];
    };
    expr[srcdir] = qword[argv + 8];
    expr[outdir] = qword[argv + 16];
    expr[nmod] = argc - 3;
    expr[defs] = read_text[path_of[srcdir, "defs", ".sig"]];
    if[defs == 0] {
        eval die["feprep: cannot read defs.sig"];
    };
    expr[consts] = load_consts[defs];
    // every module's text and functions
    expr[names] = pv_new[];
    expr[texts] = pv_new[];
    expr[funcs] = pv_new[];
    mut expr[i] = 0;
    limit[][i < nmod][i += 1] {
        expr[mn] = qword[argv + (i + 3) * 8];
        expr[tx] = read_text[path_of[srcdir, mn, ".sig"]];
        if[tx == 0] {
            expr[e] = buf_new[256];
            eval buf_cstr[e, "feprep: cannot read "];
            eval buf_cstr[e, path_of[srcdir, mn, ".sig"]];
            eval die[qword[e]];
        };
        eval pv_push[names, mn];
        eval pv_push[texts, tx];
        eval pv_push[funcs, module_funcs[tx]];
    };
    op set[i] = 0;
    limit[][i < nmod][i += 1] {
        expr[m] = pv_at[names, i];
        expr[text] = pv_at[texts, i];
        expr[mine] = pv_at[funcs, i];
        expr[own] = map_new[pv_len[mine]];
        mut expr[k] = 0;
        limit[][k < pv_len[mine]][k += 1] {
            eval map_put[own, qword[pv_at[mine, k]], 1];
        };
        expr[used] = used_names[text];
        // declare only what this module calls: the seed emits at most
        // MAX_EXTERNS extern symbols per module
        expr[ext] = buf_new[8192];
        mut expr[next] = 0;
        mut expr[o] = 0;
        limit[][o < nmod][o += 1] {
            if[o != i] {
                expr[theirs] = pv_at[funcs, o];
                mut expr[j] = 0;
                limit[][j < pv_len[theirs]][j += 1] {
                    expr[f] = pv_at[theirs, j];
                    if[map_get[own, qword[f]] != 0] {
                        expr[e2] = buf_new[256];
                        eval buf_cstr[e2, "function "];
                        eval buf_cstr[e2, qword[f]];
                        eval buf_cstr[e2, " defined in both "];
                        eval buf_cstr[e2, m];
                        eval buf_cstr[e2, " and "];
                        eval buf_cstr[e2, pv_at[names, o]];
                        eval die[qword[e2]];
                    };
                    if[map_get[used, qword[f]] != 0] {
                        if[next > 0] {
                            eval buf_cstr[ext, "\n"];
                        };
                        eval buf_cstr[ext, "extern func["];
                        eval buf_cstr[ext, qword[f]];
                        eval buf_cstr[ext, "("];
                        eval buf_cstr[ext, qword[f + 8]];
                        eval buf_cstr[ext, ")] return["];
                        eval buf_cstr[ext, qword[f + 16]];
                        eval buf_cstr[ext, "];"];
                        op set[next] += 1;
                    };
                };
            };
        };
        if[next > MAX_EXTERNS] {
            expr[e3] = buf_new[256];
            eval buf_cstr[e3, m];
            eval buf_cstr[e3, ".sig calls "];
            eval buf_int[e3, next];
            eval buf_cstr[e3, " functions of other modules; the seed allows "];
            eval buf_int[e3, MAX_EXTERNS];
            eval buf_cstr[e3, ": split the module"];
            eval die[qword[e3]];
        };
        mut expr[cut] = find_from[text, 0, "\n};\n"];
        if[cut < 0] {
            expr[e4] = buf_new[256];
            eval buf_cstr[e4, m];
            eval buf_cstr[e4, ".sig: no @asm shim (expected a top-level `};` line)"];
            eval die[qword[e4]];
        };
        op set[cut] += 4;
        expr[body] = buf_new[cstr_len[text] * 2];
        eval buf_mem[body, text, cut];
        eval buf_cstr[body, "\n"];
        eval buf_mem[body, qword[ext], qword[ext + 8]];
        eval buf_cstr[body, "\n"];
        eval inline_consts[body, text + cut, consts];
        expr[ndecl] = count_decls[body];
        if[ndecl >= MAX_DECLS] {
            expr[e5] = buf_new[256];
            eval buf_cstr[e5, m];
            eval buf_cstr[e5, ".sig has "];
            eval buf_int[e5, ndecl];
            eval buf_cstr[e5, " top-level declarations; the seed allows fewer than "];
            eval buf_int[e5, MAX_DECLS];
            eval buf_cstr[e5, ": split the module"];
            eval die[qword[e5]];
        };
        eval write_buf[path_of[outdir, m, ".sig"], body];
        // the symbols the object keeps global
        expr[keep] = pv_new[];
        op set[k] = 0;
        limit[][k < pv_len[mine]][k += 1] {
            eval pv_push[keep, qword[pv_at[mine, k]]];
        };
        eval sort_names[keep];
        expr[kb] = buf_new[4096];
        eval buf_cstr[kb, "_start\n"];
        op set[k] = 0;
        limit[][k < pv_len[keep]][k += 1] {
            // each name once (a set)
            if[k == 0 || cstr_eq[pv_at[keep, k], pv_at[keep, k - 1]] == 0] {
                eval buf_cstr[kb, pv_at[keep, k]];
                eval buf_cstr[kb, "\n"];
            };
        };
        eval write_buf[path_of[outdir, m, ".keep"], kb];
    };
    return 0;
}
