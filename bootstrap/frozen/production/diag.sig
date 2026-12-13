// compiler/production/diag.sig — Zork diagnostics (book 23.12).
//
//   [Zork][Semantic] error[S009]: Cannot mutate an immutable binding
//    --> main.sig:12:8
//      |
//   12 |     set x = 3;
//      |        ^
//     = 'x' is a constant binding.
//
// Sources are registered once (diag_add_source) and named by an id, so a
// diagnostic inside an imported module shows that module's file and line.
// A position is line << 24 | column, the token encoding (compiler/production/defs.sig).

declare op[diag_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

const[int][MAX_SOURCES] = 1024;

expr[G_src_path] = 0;    // MAX_SOURCES pointers to C-string paths
expr[G_src_data] = 0;    // MAX_SOURCES pointers to the source text
expr[G_src_len] = 0;     // MAX_SOURCES lengths
expr[G_nsrc] = 0;
expr[G_errors] = 0;      // errors reported so far
expr[G_warnings] = 0;
expr[G_note] = 0;        // pending `= note` line (C string) or 0

declare func[diag_init()] return[void] {
    op set[G_src_path] = fe_alloc[MAX_SOURCES * 8];
    op set[G_src_data] = fe_alloc[MAX_SOURCES * 8];
    op set[G_src_len] = fe_alloc[MAX_SOURCES * 8];
    op set[G_nsrc] = 0;
}

// diag_add_source(path, data, len) -> source id
declare func[diag_add_source(path[ptr], data[ptr], n[int])] return[int] {
    expr[id] = G_nsrc;
    if[id >= MAX_SOURCES] {
        eval err_cstr["sigma: too many source files\n"];
        eval fe_exit[3];
    };
    op set[qword[G_src_path + id * 8]] = path;
    op set[qword[G_src_data + id * 8]] = data;
    op set[qword[G_src_len + id * 8]] = n;
    op set[G_nsrc] = id + 1;
    return id;
}

declare func[diag_source_text(id[int])] return[ptr] {
    if[id < 0 || id >= G_nsrc] {
        return 0;
    };
    return qword[G_src_data + id * 8];
}

declare func[diag_source_len(id[int])] return[int] {
    if[id < 0 || id >= G_nsrc] {
        return 0;
    };
    return qword[G_src_len + id * 8];
}

declare func[diag_source_path(id[int])] return[ptr] {
    return qword[G_src_path + id * 8];
}

declare func[diag_error_count()] return[int] {
    return G_errors;
}

declare func[diag_warning_count()] return[int] {
    return G_warnings;
}

// diag_note(text): a `= note` line for the next diagnostic
declare func[diag_note(text[ptr])] return[void] {
    op set[G_note] = text;
}

declare func[diag_phase_name(phase[int])] return[ptr] {
    if[phase == PH_LEXER] {
        return "Lexer";
    };
    if[phase == PH_PARSE] {
        return "Parse";
    };
    if[phase == PH_SEMANTIC] {
        return "Semantic";
    };
    if[phase == PH_CODEGEN] {
        return "Codegen";
    };
    if[phase == PH_DRIVER] {
        return "Driver";
    };
    return "Warning";
}

// diag_report(phase, code, msg, src, pos): print one diagnostic. code is a
// C string such as "S009"; codes starting with W are warnings. pos is
// line << 24 | col, or 0 for none.
declare func[diag_report(phase[int], code[ptr], msg[ptr], src[int], pos[int])] return[void] {
    expr[b] = buf_new[256];
    mut expr[is_warn] = 0;
    if[deref[code] == 87] {
        op set[is_warn] = 1;
    };
    eval buf_cstr[b, "[Zork]["];
    if[is_warn == 1] {
        eval buf_cstr[b, "Warning"];
    } else {
        eval buf_cstr[b, diag_phase_name[phase]];
    };
    if[is_warn == 1] {
        eval buf_cstr[b, "] warning["];
        op set[G_warnings] += 1;
    } else {
        eval buf_cstr[b, "] error["];
        op set[G_errors] += 1;
    };
    eval buf_cstr[b, code];
    eval buf_cstr[b, "]: "];
    eval buf_cstr[b, msg];
    eval buf_byte[b, 10];
    if[src >= 0 && src < G_nsrc] {
        expr[line] = pos >> 24;
        expr[col] = pos & 16777215;
        eval buf_cstr[b, " --> "];
        eval buf_cstr[b, qword[G_src_path + src * 8]];
        if[pos != 0] {
            eval buf_byte[b, 58];
            eval buf_int[b, line];
            eval buf_byte[b, 58];
            eval buf_int[b, col];
        };
        eval buf_byte[b, 10];
        if[pos != 0] {
            eval diag_snippet[b, src, line, col];
        };
    };
    if[G_note != 0] {
        eval buf_cstr[b, "   = "];
        eval buf_cstr[b, G_note];
        eval buf_byte[b, 10];
        op set[G_note] = 0;
    };
    eval buf_byte[b, 10];
    eval out_buf[2, b];
}

// the source line, a gutter with its number, and a caret under col
declare func[diag_snippet(b[ptr], src[int], line[int], col[int])] return[void] {
    expr[data] = qword[G_src_data + src * 8];
    expr[n] = qword[G_src_len + src * 8];
    mut expr[k] = 0;
    mut expr[cur] = 1;
    limit[][k < n && cur < line][k += 1] {
        if[deref[data + k] == 10] {
            op set[cur] += 1;
        };
    };
    if[cur != line] {
        return;
    };
    mut expr[e] = k;
    limit[][e < n && deref[data + e] != 10][e += 1] { };
    // gutter width: the digits of the line number
    expr[nb] = buf_new[16];
    eval buf_int[nb, line];
    expr[w] = buf_len[nb];
    eval diag_pad[b, w + 2];
    eval buf_cstr[b, "|\n"];
    eval buf_byte[b, 32];
    eval buf_mem[b, buf_data[nb], w];
    eval buf_cstr[b, " | "];
    eval buf_mem[b, data + k, e - k];
    eval buf_byte[b, 10];
    eval diag_pad[b, w + 2];
    eval buf_cstr[b, "| "];
    mut expr[c] = 1;
    limit[][c < col][c += 1] {
        // keep tabs so the caret lines up with the source above
        if[k + c - 1 < e && deref[data + k + c - 1] == 9] {
            eval buf_byte[b, 9];
        } else {
            eval buf_byte[b, 32];
        };
    };
    eval buf_cstr[b, "^\n"];
}

declare func[diag_pad(b[ptr], n[int])] return[void] {
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        eval buf_byte[b, 32];
    };
}
