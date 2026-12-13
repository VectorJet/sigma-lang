// compiler/production/lexer.sig — the Sigma lexer (book ch. 4, 28.7, App. B).
//
//   lex_init()                         build the keyword table (once)
//   lex_source(src_id, data, n) -> token array (Token records, defs.sig),
//                                      always ending in T_EOF
//   lex_count()                     -> tokens in the last array
//
// Comments are // and nested /* */. Identifiers are [A-Za-z_] then
// [A-Za-z0-9_]; bytes >= 128 (UTF-8) also count as identifier characters.
// Number, string, and char tokens keep their source text; the parser and
// semantic pass decode them (exact integers via bc-style big arithmetic).
// The body of @asm { ... } / @sigil { ... } is one T_RAWBLOCK token.
//
// Errors (Appendix A.1): L002 unterminated string, L003 unterminated block
// comment, L004 invalid character, L005 unknown escape, L006 malformed
// \xNN. The lexer reports and keeps going, so one run shows them all.

declare op[lexer_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

const[int][KW_HASH_SIZE] = 512;   // power of two, > 2 x keywords

expr[G_kw_tab] = 0;      // KW_HASH_SIZE x [text ptr, len, kind]
expr[G_ntok] = 0;
expr[G_src] = 0;         // source id of the current lex
expr[G_oplen] = 0;       // length matched by lex_op

// Appendix B in KW_* order (compiler/production/defs.sig), space separated.
declare func[lex_kw_words()] return[ptr] {
    return "func store expr op eval pred const mut type mode timeline predicate comptime foreign export public private derive pure readonly unsafe effect constraint interface defaults errset noescape inout own isolated take swap if elif else limit match break return halt set base over to step reverse int float complex byte bit bool char str cstr ptr array matrix tensor closure union null void any rawptr voidptr sym num word logical container callable aggregate structype optype tuple variable slice rawslice range raw true false infty addr deref and or nor xor not as of size wrt use from continue guard";
}

declare func[lex_init()] return[void] {
    op set[G_kw_tab] = fe_alloc[KW_HASH_SIZE * 24];
    expr[w] = lex_kw_words[];
    mut expr[k] = 0;
    mut expr[id] = KW_BASE;
    limit[][deref[w + k] != 0][] {
        mut expr[e] = k;
        limit[][deref[w + e] != 0 && deref[w + e] != 32][e += 1] { };
        eval lex_kw_put[w + k, e - k, id];
        op set[id] += 1;
        op set[k] = e;
        if[deref[w + k] == 32] {
            op set[k] += 1;
        };
    };
}

declare func[lex_kw_put(p[ptr], n[int], kind[int])] return[void] {
    mut expr[h] = mem_hash[p, n] & (KW_HASH_SIZE - 1);
    limit[][qword[G_kw_tab + h * 24] != 0][] {
        op set[h] = (h + 1) & (KW_HASH_SIZE - 1);
    };
    expr[slot] = G_kw_tab + h * 24;
    op set[qword[slot]] = p;
    op set[qword[slot + 8]] = n;
    op set[qword[slot + 16]] = kind;
}

// the keyword kind of an identifier range, or T_IDENT
declare func[lex_kw_find(p[ptr], n[int])] return[int] {
    mut expr[h] = mem_hash[p, n] & (KW_HASH_SIZE - 1);
    limit[][qword[G_kw_tab + h * 24] != 0][] {
        expr[slot] = G_kw_tab + h * 24;
        if[mem_eq[qword[slot], qword[slot + 8], p, n] == 1] {
            return qword[slot + 16];
        };
        op set[h] = (h + 1) & (KW_HASH_SIZE - 1);
    };
    return T_IDENT;
}

declare func[lex_count()] return[int] {
    return G_ntok;
}

declare func[is_ident_start(c[int])] return[int] {
    if[c >= 97 && c <= 122] {
        return 1;
    };
    if[c >= 65 && c <= 90] {
        return 1;
    };
    if[c == 95 || c >= 128] {
        return 1;
    };
    return 0;
}

declare func[is_ident_char(c[int])] return[int] {
    if[is_ident_start[c] == 1] {
        return 1;
    };
    if[c >= 48 && c <= 57] {
        return 1;
    };
    return 0;
}

declare func[is_digit(c[int])] return[int] {
    if[c >= 48 && c <= 57] {
        return 1;
    };
    return 0;
}

declare func[hex_val(c[int])] return[int] {
    if[c >= 48 && c <= 57] {
        return c - 48;
    };
    if[c >= 97 && c <= 102] {
        return c - 87;
    };
    if[c >= 65 && c <= 70] {
        return c - 55;
    };
    return 0 - 1;
}

declare func[lex_error(code[ptr], msg[ptr], line[int], col[int])] return[void] {
    eval diag_report[PH_LEXER, code, msg, G_src, (line << 24) | col];
}

// lex_op(p, avail): the operator/punctuation kind at p, its length in
// G_oplen; 0 when the byte starts no operator. Longest match wins.
declare func[lex_op(p[ptr], avail[int])] return[int] {
    expr[c] = deref[p];
    mut expr[c1] = 0;
    mut expr[c2] = 0;
    mut expr[c3] = 0;
    if[avail > 1] {
        op set[c1] = deref[p + 1];
    };
    if[avail > 2] {
        op set[c2] = deref[p + 2];
    };
    if[avail > 3] {
        op set[c3] = deref[p + 3];
    };
    op set[G_oplen] = 1;
    // single structural punctuation
    if[c == 40] { return T_LPAREN; };
    if[c == 41] { return T_RPAREN; };
    if[c == 91] { return T_LBRACK; };
    if[c == 93] { return T_RBRACK; };
    if[c == 123] { return T_LBRACE; };
    if[c == 125] { return T_RBRACE; };
    if[c == 44] { return T_COMMA; };
    if[c == 59] { return T_SEMI; };
    if[c == 63] { return T_QUESTION; };
    if[c == 35] { return T_HASH; };
    if[c == 126] { return T_TILDE; };
    if[c == 58] {
        if[c1 == 58] {
            op set[G_oplen] = 2;
            return T_DCOLON;
        };
        return T_COLON;
    };
    if[c == 46] {
        if[c1 == 46] {
            op set[G_oplen] = 2;
            return T_DOTDOT;
        };
        return T_DOT;
    };
    if[c == 61] {
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_EQEQ;
        };
        if[c1 == 62] {
            op set[G_oplen] = 2;
            return T_FATARROW;
        };
        return T_EQ;
    };
    if[c == 33] {
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_NE;
        };
        return T_BANG;
    };
    if[c == 60] {
        if[c1 == 60] {
            if[c2 == 124] {
                if[c3 == 61] {
                    op set[G_oplen] = 4;
                    return T_ROTL + T_ASSIGN_OFS;
                };
                op set[G_oplen] = 3;
                return T_ROTL;
            };
            if[c2 == 61] {
                op set[G_oplen] = 3;
                return T_SHL + T_ASSIGN_OFS;
            };
            op set[G_oplen] = 2;
            return T_SHL;
        };
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_LE;
        };
        return T_LT;
    };
    if[c == 62] {
        if[c1 == 62] {
            if[c2 == 124] {
                if[c3 == 61] {
                    op set[G_oplen] = 4;
                    return T_ROTR + T_ASSIGN_OFS;
                };
                op set[G_oplen] = 3;
                return T_ROTR;
            };
            if[c2 == 61] {
                op set[G_oplen] = 3;
                return T_SHR + T_ASSIGN_OFS;
            };
            op set[G_oplen] = 2;
            return T_SHR;
        };
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_GE;
        };
        return T_GT;
    };
    if[c == 38] {
        if[c1 == 38] {
            op set[G_oplen] = 2;
            return T_ANDAND;
        };
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_AMP + T_ASSIGN_OFS;
        };
        return T_AMP;
    };
    if[c == 124] {
        if[c1 == 124] {
            op set[G_oplen] = 2;
            return T_OROR;
        };
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_PIPE + T_ASSIGN_OFS;
        };
        return T_PIPE;
    };
    if[c == 94] {
        if[c1 == 94] {
            if[c2 == 61] {
                op set[G_oplen] = 3;
                return T_XOR + T_ASSIGN_OFS;
            };
            op set[G_oplen] = 2;
            return T_XOR;
        };
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_CARET + T_ASSIGN_OFS;
        };
        return T_CARET;
    };
    if[c == 47] {
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_SLASH + T_ASSIGN_OFS;
        };
        return T_SLASH;
    };
    if[c == 37] {
        if[c1 == 61] {
            op set[G_oplen] = 2;
            return T_PERCENT + T_ASSIGN_OFS;
        };
        return T_PERCENT;
    };
    if[c == 64] {
        return T_AT;
    };
    // + - * with their wrapping (%), saturating (|), and assigning forms
    mut expr[base_kind] = 0;
    mut expr[w_kind] = 0;
    mut expr[s_kind] = 0;
    if[c == 43] {
        op set[base_kind] = T_PLUS;
        op set[w_kind] = T_PLUSW;
        op set[s_kind] = T_PLUSS;
        if[c1 == 43] {
            op set[G_oplen] = 2;
            return T_PLUSPLUS;
        };
    };
    if[c == 45] {
        op set[base_kind] = T_MINUS;
        op set[w_kind] = T_MINUSW;
        op set[s_kind] = T_MINUSS;
        if[c1 == 62] {
            op set[G_oplen] = 2;
            return T_ARROW;
        };
    };
    if[c == 42] {
        op set[base_kind] = T_STAR;
        op set[w_kind] = T_STARW;
        op set[s_kind] = T_STARS;
        if[c1 == 42] {
            op set[G_oplen] = 2;
            return T_STARSTAR;
        };
    };
    if[base_kind == 0] {
        return 0;
    };
    if[c1 == 37] {
        if[c2 == 61] {
            op set[G_oplen] = 3;
            return w_kind + T_ASSIGN_OFS;
        };
        op set[G_oplen] = 2;
        return w_kind;
    };
    if[c1 == 124 && c2 != 124] {
        if[c2 == 61] {
            op set[G_oplen] = 3;
            return s_kind + T_ASSIGN_OFS;
        };
        op set[G_oplen] = 2;
        return s_kind;
    };
    if[c1 == 61] {
        op set[G_oplen] = 2;
        return base_kind + T_ASSIGN_OFS;
    };
    return base_kind;
}

// lex_escape(q, se, line, col) -> length of the escape at q (q points at
// the backslash), reporting L005/L006; 0 at end of input
declare func[lex_escape(q[ptr], se[ptr], line[int], col[int])] return[int] {
    if[q + 1 >= se] {
        return 1;
    };
    expr[e] = deref[q + 1];
    if[e == 110 || e == 116 || e == 114 || e == 48 || e == 92 || e == 34 || e == 39] {
        return 2;
    };
    if[e == 120] {
        if[q + 3 < se && hex_val[deref[q + 2]] >= 0 && hex_val[deref[q + 3]] >= 0] {
            return 4;
        };
        eval lex_error["L006", "Malformed \\xNN hex escape", line, col];
        return 2;
    };
    eval lex_error["L005", "Unknown escape sequence", line, col];
    return 2;
}

// lex_source(src_id, data, n) -> tokens (see the file comment)
declare func[lex_source(src_id[int], data[ptr], n[int])] return[ptr] {
    op set[G_src] = src_id;
    expr[toks] = fe_alloc[(n + 2) * TOK_SIZE];
    expr[se] = data + n;
    mut expr[p] = data;
    mut expr[tp] = toks;
    mut expr[line] = 1;
    mut expr[lstart] = data;     // start of the current line
    mut expr[count] = 0;

    limit[][p < se][] {
        expr[c] = deref[p];
        expr[col] = p - lstart + 1;

        // whitespace
        if[c == 10] {
            op set[line] += 1;
            op set[p] += 1;
            op set[lstart] = p;
        } elif[c == 32 || c == 9 || c == 13 || c == 12] {
            op set[p] += 1;
        } elif[c == 47 && p + 1 < se && deref[p + 1] == 47] {
            // line comment
            limit[][p < se && deref[p] != 10][p += 1] { };
        } elif[c == 47 && p + 1 < se && deref[p + 1] == 42] {
            // block comment (nests)
            expr[sl] = line;
            expr[sc] = col;
            mut expr[depth] = 1;
            op set[p] += 2;
            limit[][p < se && depth > 0][] {
                expr[d] = deref[p];
                if[d == 47 && p + 1 < se && deref[p + 1] == 42] {
                    op set[depth] += 1;
                    op set[p] += 2;
                } elif[d == 42 && p + 1 < se && deref[p + 1] == 47] {
                    op set[depth] -= 1;
                    op set[p] += 2;
                } else {
                    if[d == 10] {
                        op set[line] += 1;
                        op set[lstart] = p + 1;
                    };
                    op set[p] += 1;
                };
            };
            if[depth > 0] {
                eval lex_error["L003", "Unterminated block comment", sl, sc];
            };
        } else {
            mut expr[kind] = 0;
            mut expr[q] = p + 1;
            expr[tline] = line;

            if[(c == 114 || c == 98) && p + 1 < se && (deref[p + 1] == 34 || deref[p + 1] == 39)] {
                // r"raw", r"""raw""", b'byte'
                expr[c1] = deref[p + 1];
                if[c == 98 && c1 == 39] {
                    op set[kind] = T_BYTE;
                    op set[q] = lex_quoted[p + 1, se, 39, 1, tline, col];
                } elif[c == 114 && c1 == 34] {
                    op set[kind] = T_RSTR;
                    op set[q] = lex_string_body[p + 1, se, 0, tline, col];
                } else {
                    // b"..." or r'...': lex as an identifier then a quote
                    op set[kind] = T_IDENT;
                    op set[q] = p + 1;
                };
            } elif[is_ident_start[c] == 1] {
                limit[][q < se && is_ident_char[deref[q]] == 1][q += 1] { };
                op set[kind] = lex_kw_find[p, q - p];
            } elif[is_digit[c] == 1] {
                op set[kind] = T_INT;
                if[c == 48 && q < se && (deref[q] == 120 || deref[q] == 88)] {
                    op set[q] += 1;
                    limit[][q < se && (hex_val[deref[q]] >= 0 || deref[q] == 95)][q += 1] { };
                } elif[c == 48 && q < se && (deref[q] == 111 || deref[q] == 79) && q + 1 < se && deref[q + 1] >= 48 && deref[q + 1] <= 55] {
                    // 0o644 octal
                    op set[q] += 1;
                    limit[][q < se && ((deref[q] >= 48 && deref[q] <= 55) || deref[q] == 95)][q += 1] { };
                } elif[c == 48 && q < se && (deref[q] == 98 || deref[q] == 66) && q + 1 < se && (deref[q + 1] == 48 || deref[q + 1] == 49)] {
                    op set[q] += 1;
                    limit[][q < se && (deref[q] == 48 || deref[q] == 49 || deref[q] == 95)][q += 1] { };
                } else {
                    limit[][q < se && (is_digit[deref[q]] == 1 || deref[q] == 95)][q += 1] { };
                    // a fraction needs a digit after the dot: 0..10 is a range
                    if[q + 1 < se && deref[q] == 46 && is_digit[deref[q + 1]] == 1] {
                        op set[kind] = T_FLOAT;
                        op set[q] += 1;
                        limit[][q < se && (is_digit[deref[q]] == 1 || deref[q] == 95)][q += 1] { };
                    };
                    if[q < se && (deref[q] == 101 || deref[q] == 69)] {
                        mut expr[r] = q + 1;
                        if[r < se && (deref[r] == 43 || deref[r] == 45)] {
                            op set[r] += 1;
                        };
                        if[r < se && is_digit[deref[r]] == 1] {
                            op set[kind] = T_FLOAT;
                            op set[q] = r;
                            limit[][q < se && is_digit[deref[q]] == 1][q += 1] { };
                        };
                    };
                };
            } elif[c == 34] {
                op set[kind] = T_STR;
                op set[q] = lex_string_body[p, se, 1, tline, col];
            } elif[c == 39] {
                op set[kind] = T_CHAR;
                op set[q] = lex_quoted[p, se, 39, 1, tline, col];
            } elif[c == 64] {
                // @name, and the raw bodies of @asm / @sigil
                limit[][q < se && is_ident_char[deref[q]] == 1][q += 1] { };
                if[q > p + 1] {
                    op set[kind] = T_ATNAME;
                    // @unsafe is the unsafe keyword (2026-11-21 bump)
                    if[range_is[p + 1, q - p - 1, "unsafe"] == 1] {
                        op set[kind] = KW_UNSAFE;
                    };
                } else {
                    op set[kind] = T_AT;
                };
            } else {
                op set[kind] = lex_op[p, se - p];
                if[kind == 0] {
                    eval lex_error["L004", "Invalid character in source", line, col];
                    op set[kind] = 0 - 1;
                    op set[q] = p + 1;
                } else {
                    op set[q] = p + G_oplen;
                };
            };

            if[kind > 0] {
                op set[qword[tp]] = kind;
                op set[qword[tp + 8]] = p;
                op set[qword[tp + 16]] = q - p;
                op set[qword[tp + 24]] = (tline << 24) | col;
                op set[tp] += TOK_SIZE;
                op set[count] += 1;
            };

            // newlines inside multi-line strings
            mut expr[k] = p;
            limit[][k < q][k += 1] {
                if[deref[k] == 10] {
                    op set[line] += 1;
                    op set[lstart] = k + 1;
                };
            };

            // @asm / @sigil [arch] / internc: the braced body is one raw token
            mut expr[rawish] = 0;
            if[kind == T_ATNAME && (range_is[p + 1, q - p - 1, "asm"] == 1 || range_is[p + 1, q - p - 1, "sigil"] == 1)] {
                op set[rawish] = 1;
            };
            if[kind == T_IDENT && range_is[p, q - p, "internc"] == 1] {
                op set[rawish] = 1;
            };
            if[rawish == 1] {
                mut expr[r] = q;
                limit[][r < se && (deref[r] == 32 || deref[r] == 9 || deref[r] == 10 || deref[r] == 13)][r += 1] {
                    if[deref[r] == 10] {
                        op set[line] += 1;
                        op set[lstart] = r + 1;
                    };
                };
                // an architecture name before the body: @sigil x86_64 { ... }
                if[r < se && is_ident_start[deref[r]] == 1] {
                    mut expr[ae] = r;
                    limit[][ae < se && is_ident_char[deref[ae]] == 1][ae += 1] { };
                    mut expr[af] = ae;
                    limit[][af < se && (deref[af] == 32 || deref[af] == 9)][af += 1] { };
                    if[af < se && deref[af] == 123] {
                        op set[qword[tp]] = T_IDENT;
                        op set[qword[tp + 8]] = r;
                        op set[qword[tp + 16]] = ae - r;
                        op set[qword[tp + 24]] = (line << 24) | (r - lstart + 1);
                        op set[tp] += TOK_SIZE;
                        op set[count] += 1;
                        op set[r] = af;
                    };
                };
                if[r < se && deref[r] == 123] {
                    expr[bline] = line;
                    expr[bcol] = r - lstart + 1;
                    mut expr[depth] = 1;
                    mut expr[e] = r + 1;
                    limit[][e < se && depth > 0][e += 1] {
                        expr[d] = deref[e];
                        if[d == 123] {
                            op set[depth] += 1;
                        };
                        if[d == 125] {
                            op set[depth] -= 1;
                        };
                        if[d == 10] {
                            op set[line] += 1;
                            op set[lstart] = e + 1;
                        };
                    };
                    if[depth > 0] {
                        eval lex_error["P003", "Unclosed delimiter: the @asm/@sigil body has no closing }", bline, bcol];
                    };
                    // e is one past the closing brace
                    op set[qword[tp]] = T_RAWBLOCK;
                    op set[qword[tp + 8]] = r + 1;
                    op set[qword[tp + 16]] = e - r - 2;
                    op set[qword[tp + 24]] = (bline << 24) | bcol;
                    op set[tp] += TOK_SIZE;
                    op set[count] += 1;
                    op set[q] = e;
                };
            };
            op set[p] = q;
        };
    };
    op set[qword[tp]] = T_EOF;
    op set[qword[tp + 8]] = se;
    op set[qword[tp + 16]] = 0;
    op set[qword[tp + 24]] = (line << 24) | (se - lstart + 1);
    op set[G_ntok] = count + 1;
    return toks;
}

// lex_quoted(p, se, quote, escapes, line, col): p at the opening quote;
// returns one past the closing quote (L002 when unterminated on its line)
declare func[lex_quoted(p[ptr], se[ptr], quote[int], escapes[int], line[int], col[int])] return[ptr] {
    mut expr[q] = p + 1;
    limit[][q < se][] {
        expr[d] = deref[q];
        if[d == quote] {
            return q + 1;
        };
        if[d == 10] {
            break;
        };
        if[d == 92 && escapes == 1] {
            op set[q] += lex_escape[q, se, line, col + (q - p)];
        } else {
            op set[q] += 1;
        };
    };
    eval lex_error["L002", "Unterminated string literal", line, col];
    return q;
}

// lex_string_body(p, se, escapes, line, col): p at the first quote of
// "...", """...""", or the quote of r"..."; returns one past the end
declare func[lex_string_body(p[ptr], se[ptr], escapes[int], line[int], col[int])] return[ptr] {
    if[p + 2 < se && deref[p + 1] == 34 && deref[p + 2] == 34] {
        // """ ... """ may span lines
        mut expr[q] = p + 3;
        limit[][q + 2 < se][] {
            if[deref[q] == 34 && deref[q + 1] == 34 && deref[q + 2] == 34] {
                return q + 3;
            };
            if[deref[q] == 92 && escapes == 1] {
                op set[q] += lex_escape[q, se, line, col];
            } else {
                op set[q] += 1;
            };
        };
        eval lex_error["L002", "Unterminated string literal", line, col];
        return se;
    };
    if[escapes == 0] {
        // raw: no escapes; "" stands for one quote
        mut expr[q] = p + 1;
        limit[][q < se && deref[q] != 10][] {
            if[deref[q] == 34] {
                if[q + 1 < se && deref[q + 1] == 34] {
                    op set[q] += 2;
                } else {
                    return q + 1;
                };
            } else {
                op set[q] += 1;
            };
        };
        eval lex_error["L002", "Unterminated string literal", line, col];
        return q;
    };
    return lex_quoted[p, se, 34, 1, line, col];
}
