// sigc/lexer.sig — the sigc lexer, written in Sigma.
//
// Replaces seed/lexer.sig (the frozen @asm lexer) and must behave
// identically: same token stream, same error records, same data symbols.
//
// ── Interface (what the other modules link against) ─────────────────────
//   lex_file(src, len) -> token count
//       Lexes src into tokens_array (MAX_TOKENS x 24-byte Token, below),
//       always ending with a TT_EOF token (preceded by TT_OVERFLOW when a
//       buffer overflowed) unless the array is full.
//   lex_tokens() -> tokens_array
//   is_word_token(Token*) -> 1 if the token is an identifier or a keyword
//       (any TT value in the keyword table), else 0.
//   char_class   256-byte class table (C_NULL/SPACE/ALPHA/DIGIT/PUNCT/QUOTE),
//                read by semantic and codegen.
//   lex_overflow byte: 1 when the token array or the string pool filled.
//   lex_err_kind qword: ZK_L0## recorded during lexing (0 = none).
//   lex_err_line, lex_err_col  qword: position of the last recorded
//                condition (also set by every string literal and block
//                comment, error or not).
//
// Token (24 bytes): +0 dword type, +4 dword line, +8 dword col,
// +12 dword len, +16 qword val (src pointer; INT value; str_buf pointer
// for TT_STRING, whose len is the decoded length).
//
// The decoded string pool (str_buf) is shared by every lex_file call in a
// compilation — the use[] splice in main lexes the user file, then each
// module — so str_buf_pos is never reset.
//
// ── Layout ──────────────────────────────────────────────────────────────
// The @asm block below is the ABI shim: it defines the raw-named data the
// other modules reference and an accessor for its addresses. Everything
// else is Sigma. build.sh keeps only the symbols
// in sigc/lexer.exports global.

declare op[lexer_abi] = @asm {
section .data
// Character classes: 0 NULL, 1 SPACE, 2 ALPHA, 3 DIGIT, 4 PUNCT, 5 QUOTE.
char_class:
    db 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 1, 1, 0, 0, 1, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0
    db 1, 4, 5, 4, 4, 4, 4, 4
    db 4, 4, 4, 4, 4, 4, 4, 4
    db 3, 3, 3, 3, 3, 3, 3, 3
    db 3, 3, 4, 4, 4, 4, 4, 4
    db 4, 2, 2, 2, 2, 2, 2, 2
    db 2, 2, 2, 2, 2, 2, 2, 2
    db 2, 2, 2, 2, 2, 2, 2, 2
    db 2, 2, 2, 4, 4, 4, 4, 2
    db 4, 2, 2, 2, 2, 2, 2, 2
    db 2, 2, 2, 2, 2, 2, 2, 2
    db 2, 2, 2, 2, 2, 2, 2, 2
    db 2, 2, 2, 4, 4, 4, 4, 0
    times 128 db 2
// Word-character table (lex_run reads it at char_class + 256): 1 where
// char_class is 2 (alpha) or 3 (digit), else 0.
lex_word_table:
    times 48 db 0
    times 10 db 1                // 0-9
    times 7 db 0
    times 26 db 1                // A-Z
    db 0, 0, 0, 0, 1, 0          // [ \ ] ^ _ `
    times 26 db 1                // a-z
    times 5 db 0                 // { | } ~ DEL
    times 128 db 1

// Keyword table (lex_keyword reads it at char_class + 512): for each word
// length 0-7 a [first, end) row range, then rows of (key, TT_*) where the
// key is the keyword's bytes packed little-endian.
lex_kw_index:
    dq 0, 0              // length 0
    dq 0, 0              // length 1
    dq 0, 5              // length 2
    dq 5, 19              // length 3
    dq 19, 35              // length 4
    dq 35, 44              // length 5
    dq 44, 50              // length 6
    dq 50, 54              // length 7
lex_kw_rows:
    dq 28783, 14    // 0: op
    dq 26223, 26    // 1: of
    dq 28532, 30    // 2: to
    dq 29537, 31    // 3: as
    dq 26217, 94    // 4: if
    dq 6648693, 19    // 5: use
    dq 7632237, 21    // 6: mut
    dq 7496054, 22    // 7: var
    dq 7628147, 25    // 8: set
    dq 7631479, 29    // 9: wrt
    dq 7174515, 36    // 10: sym
    dq 7173486, 37    // 11: num
    dq 7958113, 38    // 12: any
    dq 7630441, 40    // 13: int
    dq 7500915, 42    // 14: str
    dq 6514038, 44    // 15: vec
    dq 9602786, 59    // 16: U+2192 arrow
    dq 10389730, 48    // 17: U+221E infinity
    dq 7500912, 100    // 18: ptr
    dq 1668183398, 11    // 19: func
    dq 1919973477, 13    // 20: expr
    dq 1818326629, 15    // 21: eval
    dq 1684370032, 16    // 22: pred
    dq 1702060386, 18    // 23: base
    dq 1953259880, 24    // 24: halt
    dq 1702521203, 27    // 25: size
    dq 1919252079, 28    // 26: over
    dq 1702195828, 32    // 27: true
    dq 1819047278, 34    // 28: null
    dq 1684631414, 35    // 29: void
    dq 1819242338, 39    // 30: bool
    dq 1919181921, 90    // 31: addr
    dq 1702132066, 92    // 32: byte
    dq 1718185061, 95    // 33: elif
    dq 1702063205, 96    // 34: else
    dq 435711603827, 12    // 35: store
    dq 499984984428, 17    // 36: limit
    dq 500152823651, 20    // 37: const
    dq 435728179558, 33    // 38: false
    dq 499850898534, 41    // 39: float
    dq 521643912809, 48    // 40: infty
    dq 439788660068, 91    // 41: deref
    dq 461195539042, 93    // 42: break
    dq 448345170285, 102    // 43: match
    dq 121437875889522, 23    // 44: return
    dq 132394287128941, 45    // 45: matrix
    dq 125823003551092, 46    // 46: tensor
    dq 109304441107824, 97    // 47: public
    dq 128034844735589, 99    // 48: export
    dq 121437607458917, 111    // 49: extern
    dq 28554735403623780, 10    // 50: declare
    dq 33888513622372195, 43    // 51: complex
    dq 31093567915781749, 47    // 52: unknown
    dq 28556934595048048, 98    // 53: private

section .bss
alignb 8
tokens_array resb 3145728       // MAX_TOKENS (131,072) x 24-byte Token
str_buf      resb 262144        // STR_BUF_SIZE
// lex_state: the block lex_run reads and writes through its st argument.
lex_state:
str_buf_pos  resq 1             // st + 0
lex_err_kind resq 1             // st + 8
lex_err_line resq 1             // st + 16
lex_err_col  resq 1             // st + 24
lex_overflow resb 1             // st + 32

section .data
align 8
// lex_addrs: the tables lex_file hands to lex_run
lex_addrs:
    dq tokens_array             // +0
    dq char_class               // +8
    dq str_buf                  // +16
    dq lex_state                // +24

section .text
global char_class
global lex_overflow
global lex_err_kind
global lex_err_line
global lex_err_col

lex_addrs_ptr:
    lea rax, [lex_addrs]
    ret
};

extern func[lex_addrs_ptr()] return[ptr];

declare func[lex_file(src[ptr], slen[int])] return[int] {
    expr[t] = lex_addrs_ptr[];
    return lex_run[src, slen, qword[t], qword[t + 8], qword[t + 16], qword[t + 24]];
}

declare func[lex_tokens()] return[ptr] {
    return qword[lex_addrs_ptr[]];
}

declare func[is_word_token(tok[ptr])] return[int] {
    return lex_word_type[qword[tok] & 4294967295];
}

// Token types (TT_*) emitted here; the full list is in seed/lexer.sig.
//   1 INT  3 STRING  4 IDENTIFIER  47 UNKNOWN  0 EOF  254 OVERFLOW
// Limits: MAX_TOKENS 131072, STR_BUF_SIZE 262144.
// Lexer error kinds (ZK_L0##, sigc/zork_error_handlers.h):
//   1 buffer overflow  2 unterminated string  3 unterminated block comment
//   4 stray character  5 unknown escape       6 malformed \xNN escape

// lex_run: the lexer proper. Returns the token count; see lex_state above
// for st. The word-character table (1 for classes 2 and 3) sits at cc + 256,
// the keyword table at cc + 512.
//
// The scan works on pointers: p is the cursor, se the end of the source,
// tp the next free Token slot.
declare func[lex_run(src[ptr], slen[int], toks[ptr], cc[ptr], sbuf[ptr], st[ptr])] return[int] {
    expr[se] = src + slen;
    expr[wt] = cc + 256;
    mut expr[p] = src;
    mut expr[tp] = toks;
    mut expr[line] = 1;
    mut expr[col] = 1;
    mut expr[count] = 0;
    mut expr[ovf] = 0;
    mut expr[ekind] = 0;
    mut expr[eline] = 0;
    mut expr[ecol] = 0;
    mut expr[sbp] = qword[st];

    limit[][p < se][] {
        expr[c] = deref[p];
        match[deref[cc + c]] {
            // ── whitespace ──
            [1] {
                if[c == 10] {
                    op set[line] += 1;
                    op set[col] = 0;
                };
                // take the run of plain spaces after it (indentation) here
                mut expr[q] = p + 1;
                limit[][q < se && deref[q] == 32][q += 1] { };
                op set[col] += q - p;
                op set[p] = q;
            };

            // ── identifiers and keywords ──
            [2] {
                mut expr[q] = p + 1;
                limit[][q < se && deref[wt + deref[q]]][q += 1] { };
                expr[n] = q - p;
                if[count >= 131072] {
                    if[ovf == 0] {
                        op set[ovf] = 1;
                        op set[ekind] = 1;
                        op set[eline] = line;
                        op set[ecol] = col;
                    };
                } else {
                    mut expr[ty] = 4;
                    if[n <= 7] {
                        op set[ty] = lex_keyword[p, n, se - p, cc + 512];
                    };
                    op set[qword[tp]] = ty | (line << 32);
                    op set[qword[tp + 8]] = col | (n << 32);
                    op set[qword[tp + 16]] = p;
                    op set[tp] += 24;
                    op set[count] += 1;
                };
                op set[p] = q;
                op set[col] += n;
            };

            // ── integer literals ──
            [3] {
                mut expr[acc] = 0;
                mut expr[q] = p;
                limit[][][] {
                    op set[acc] = acc * 10 + deref[q] - 48;
                    op set[q] += 1;
                    if[q >= se] {
                        break;
                    };
                    if[deref[cc + deref[q]] != 3] {
                        break;
                    };
                };
                if[count >= 131072] {
                    if[ovf == 0] {
                        op set[ovf] = 1;
                        op set[ekind] = 1;
                        op set[eline] = line;
                        op set[ecol] = col;
                    };
                } else {
                    op set[qword[tp]] = 1 | (line << 32);
                    op set[qword[tp + 8]] = col;
                    op set[qword[tp + 16]] = acc;
                    op set[tp] += 24;
                    op set[count] += 1;
                };
                op set[col] += q - p;
                op set[p] = q;
            };

            // ── punctuation, operators, comments ──
            [4] {
                mut expr[d] = 0;
                if[p + 1 < se] {
                    op set[d] = deref[p + 1];
                };
                mut expr[ty] = 47;
                mut expr[w] = 1;
                mut expr[cmt] = 0;
                match[c] {
                    [33] {
                        if[d == 61] { op set[ty] = 78; op set[w] = 2; } else { op set[ty] = 85; };
                    };
                    [37] { op set[ty] = 74; };
                    [38] {
                        if[d == 38] {
                            op set[ty] = 89;
                            op set[w] = 2;
                        } elif[d == 61] {
                            op set[ty] = 106;
                            op set[w] = 2;
                        } else {
                            op set[ty] = 86;
                        };
                    };
                    [40] { op set[ty] = 54; };
                    [41] { op set[ty] = 55; };
                    [42] { op set[ty] = 72; };
                    [43] {
                        if[d == 61] { op set[ty] = 83; op set[w] = 2; } else { op set[ty] = 70; };
                    };
                    [44] { op set[ty] = 58; };
                    [45] {
                        if[d == 61] {
                            op set[ty] = 84;
                            op set[w] = 2;
                        } elif[d == 62] {
                            op set[ty] = 59;
                            op set[w] = 2;
                        } else {
                            op set[ty] = 71;
                        };
                    };
                    [46] {
                        if[d == 46] { op set[ty] = 90; op set[w] = 2; } else { op set[ty] = 57; };
                    };
                    [47] {
                        if[d == 47] {
                            op set[cmt] = 1;
                        } elif[d == 42] {
                            op set[cmt] = 2;
                        } else {
                            op set[ty] = 73;
                        };
                    };
                    [58] {
                        if[d == 58] { op set[ty] = 101; op set[w] = 2; };
                    };
                    [59] { op set[ty] = 56; };
                    [60] {
                        if[d == 61] {
                            op set[ty] = 81;
                            op set[w] = 2;
                        } elif[d == 60] {
                            op set[ty] = 103;
                            op set[w] = 2;
                            if[p + 2 < se] {
                                if[deref[p + 2] == 61] {
                                    op set[ty] = 109;
                                    op set[w] = 3;
                                };
                            };
                        } else {
                            op set[ty] = 79;
                        };
                    };
                    [61] {
                        if[d == 61] { op set[ty] = 77; op set[w] = 2; } else { op set[ty] = 76; };
                    };
                    [62] {
                        if[d == 61] {
                            op set[ty] = 82;
                            op set[w] = 2;
                        } elif[d == 62] {
                            op set[ty] = 104;
                            op set[w] = 2;
                            if[p + 2 < se] {
                                if[deref[p + 2] == 61] {
                                    op set[ty] = 110;
                                    op set[w] = 3;
                                };
                            };
                        } else {
                            op set[ty] = 80;
                        };
                    };
                    [64] { op set[ty] = 60; };
                    [91] { op set[ty] = 50; };
                    [93] { op set[ty] = 51; };
                    [94] {
                        if[d == 61] { op set[ty] = 108; op set[w] = 2; } else { op set[ty] = 75; };
                    };
                    [123] { op set[ty] = 52; };
                    [124] {
                        if[d == 124] {
                            op set[ty] = 88;
                            op set[w] = 2;
                        } elif[d == 61] {
                            op set[ty] = 107;
                            op set[w] = 2;
                        } else {
                            op set[ty] = 87;
                        };
                    };
                    [125] { op set[ty] = 53; };
                    [126] { op set[ty] = 105; };
                    [] { };
                };

                if[cmt == 1] {
                    // line comment: skip to (not past) the newline, 8 bytes
                    // at a time while a whole qword remains (SWAR zero-byte
                    // test on the bytes XOR '\n'), then bytewise
                    mut expr[q] = p + 2;
                    limit[][q + 8 <= se][q += 8] {
                        expr[v] = qword[q] ^ 723401728380766730;
                        if[((v - 72340172838076673) & ~v & ~9187201950435737471) != 0] {
                            break;
                        };
                    };
                    limit[][q < se && deref[q] != 10][q += 1] { };
                    op set[col] += q - p;
                    op set[p] = q;
                } elif[cmt == 2] {
                    // block comment; the opener's position is recorded for
                    // an unterminated-comment report. A newline inside
                    // resets col to 0 without the usual +1 (seed behaviour).
                    mut expr[q] = p + 2;
                    op set[col] += 2;
                    op set[ecol] = col - 2;
                    op set[eline] = line;
                    mut expr[fin] = 0;
                    limit[][fin == 0][] {
                        if[q + 1 >= se] {
                            op set[fin] = 2;
                        } else {
                            expr[b] = deref[q];
                            if[b == 10] {
                                op set[line] += 1;
                                op set[col] = 0;
                                op set[q] += 1;
                            } elif[b == 42 && deref[q + 1] == 47] {
                                op set[q] += 2;
                                op set[col] += 2;
                                op set[fin] = 1;
                            } else {
                                op set[q] += 1;
                                op set[col] += 1;
                            };
                        };
                    };
                    if[fin == 2] {
                        op set[ekind] = 3;
                        break;
                    };
                    op set[p] = q;
                } else {
                    if[count >= 131072] {
                        if[ovf == 0] {
                            op set[ovf] = 1;
                            op set[ekind] = 1;
                            op set[eline] = line;
                            op set[ecol] = col;
                        };
                    } else {
                        op set[qword[tp]] = ty | (line << 32);
                        op set[qword[tp + 8]] = col | (w << 32);
                        op set[qword[tp + 16]] = p;
                        op set[tp] += 24;
                        op set[count] += 1;
                    };
                    op set[p] += w;
                    op set[col] += w;
                };
            };

            // ── string literals (escapes decoded into str_buf) ──
            [5] {
                expr[scol] = col;
                op set[ecol] = col;
                op set[eline] = line;
                mut expr[q] = p + 1;
                op set[col] += 1;
                expr[s0] = sbp;
                // fin: 0 scanning, 1 closing quote reached, 2 stop lexing
                mut expr[fin] = 0;
                limit[][fin == 0][] {
                    if[q >= se] {
                        op set[ekind] = 2;
                        op set[fin] = 2;
                    } else {
                        expr[b] = deref[q];
                        if[b == 92] {
                            op set[q] += 1;
                            op set[col] += 1;
                            if[q >= se] {
                                op set[ekind] = 2;
                                op set[fin] = 2;
                            } else {
                                expr[e] = deref[q];
                                mut expr[v] = 0 - 1;
                                match[e] {
                                    [34] { op set[v] = 34; };
                                    [48] { op set[v] = 0; };
                                    [92] { op set[v] = 92; };
                                    [110] { op set[v] = 10; };
                                    [114] { op set[v] = 13; };
                                    [116] { op set[v] = 9; };
                                    [] { };
                                };
                                if[v >= 0] {
                                    if[sbp >= 262144] {
                                        if[ovf == 0] {
                                            op set[ovf] = 1;
                                            op set[ekind] = 1;
                                            op set[eline] = line;
                                            op set[ecol] = col;
                                        };
                                        op set[fin] = 2;
                                    } else {
                                        op set[deref[sbuf + sbp]] = v;
                                        op set[sbp] += 1;
                                        op set[col] += 1;
                                        op set[q] += 1;
                                    };
                                } elif[e == 120] {
                                    // \xNN: position of the backslash for L006
                                    op set[ecol] = col - 1;
                                    op set[eline] = line;
                                    op set[q] += 1;
                                    op set[col] += 1;
                                    op set[fin] = lex_hex_escape[q, se, sbp];
                                    if[fin == 0] {
                                        op set[deref[sbuf + sbp]] = lex_hexval[deref[q]] * 16 + lex_hexval[deref[q + 1]];
                                        op set[sbp] += 1;
                                        op set[q] += 2;
                                        op set[col] += 2;
                                    } elif[fin == 3] {
                                        // malformed: past the digits that were valid
                                        op set[ekind] = 6;
                                        op set[fin] = 2;
                                    } elif[fin == 4] {
                                        op set[col] += 1;
                                        op set[ekind] = 6;
                                        op set[fin] = 2;
                                    } else {
                                        // pool full after two good digits
                                        op set[col] += 2;
                                        if[ovf == 0] {
                                            op set[ovf] = 1;
                                            op set[ekind] = 1;
                                            op set[eline] = line;
                                            op set[ecol] = col;
                                        };
                                        op set[fin] = 2;
                                    };
                                } else {
                                    op set[ekind] = 5;
                                    op set[ecol] = col - 1;
                                    op set[eline] = line;
                                    op set[fin] = 2;
                                };
                            };
                        } elif[b == 34] {
                            op set[fin] = 1;
                        } else {
                            if[b == 10] {
                                op set[line] += 1;
                                op set[col] = 0;
                            };
                            if[sbp >= 262144] {
                                if[ovf == 0] {
                                    op set[ovf] = 1;
                                    op set[ekind] = 1;
                                    op set[eline] = line;
                                    op set[ecol] = col;
                                };
                                op set[fin] = 2;
                            } else {
                                op set[deref[sbuf + sbp]] = b;
                                op set[sbp] += 1;
                                op set[col] += 1;
                                op set[q] += 1;
                            };
                        };
                    };
                };
                if[fin == 2] {
                    break;
                };
                if[count >= 131072] {
                    op set[ovf] = 1;
                } else {
                    op set[qword[tp]] = 3 | (line << 32);
                    op set[qword[tp + 8]] = scol | ((sbp - s0) << 32);
                    op set[qword[tp + 16]] = sbuf + s0;
                    op set[tp] += 24;
                    op set[count] += 1;
                };
                op set[col] += 1;
                op set[p] = q + 1;
            };

            // ── a byte with no token meaning ──
            [] {
                op set[ekind] = 4;
                op set[eline] = line;
                op set[ecol] = col;
                break;
            };
        };
    };

    // Overflow marker, then EOF, each only if the array has room.
    if[ovf != 0] {
        if[count < 131072] {
            op set[qword[tp]] = 254 | (line << 32);
            op set[qword[tp + 8]] = col;
            op set[qword[tp + 16]] = 0;
            op set[tp] += 24;
            op set[count] += 1;
        };
    };
    if[count < 131072] {
        op set[qword[tp]] = line << 32;
        op set[qword[tp + 8]] = col;
        op set[qword[tp + 16]] = 0;
        op set[count] += 1;
    };

    op set[qword[st]] = sbp;
    op set[qword[st + 8]] = ekind;
    op set[qword[st + 16]] = eline;
    op set[qword[st + 24]] = ecol;
    op set[deref[st + 32]] = ovf;
    return count;
}

// lex_hex_escape: validate the two digits of a \xNN escape starting at q
// (se = end of source). Returns 0 if both are valid and str_buf has room,
// 3 if the first digit is missing or bad, 4 if the second is, 5 if the
// pool is full.
declare func[lex_hex_escape(q[ptr], se[ptr], sbp[int])] return[int] {
    if[q >= se] {
        return 3;
    };
    if[lex_hexval[deref[q]] < 0] {
        return 3;
    };
    if[q + 1 >= se] {
        return 4;
    };
    if[lex_hexval[deref[q + 1]] < 0] {
        return 4;
    };
    if[sbp >= 262144] {
        return 5;
    };
    return 0;
}

// lex_hexval: value of an ASCII hex digit, or -1.
declare func[lex_hexval(h[int])] return[int] {
    if[h >= 48] {
        if[h <= 57] {
            return h - 48;
        };
    };
    if[h >= 65] {
        if[h <= 70] {
            return h - 55;
        };
    };
    if[h >= 97] {
        if[h <= 102] {
            return h - 87;
        };
    };
    return 0 - 1;
}

// lex_keyword: the TT_* of the n-byte word at p, or 4 (TT_IDENTIFIER);
// avail is how many source bytes remain from p, kt the keyword table.
// Keywords are 2-7 bytes, so the word's bytes pack little-endian into one
// integer key (one masked qword load when 8 bytes are readable), compared
// against the table rows for that length. A data table scanned by one
// loop, rather than match chains, keeps this to a few basic blocks.
declare func[lex_keyword(p[ptr], n[int], avail[int], kt[ptr])] return[int] {
    if[n < 2] {
        return 4;
    };
    mut expr[k] = 0;
    if[avail >= 8] {
        op set[k] = qword[p] & ((1 << (n * 8)) - 1);
    } else {
        limit[i = 0][i < n][i += 1] {
            op set[k] |= deref[p + i] << (i * 8);
        };
    };
    expr[rows] = kt + 128;
    limit[e = qword[kt + n * 16]][e < qword[kt + n * 16 + 8]][e += 1] {
        if[qword[rows + e * 16] == k] {
            return qword[rows + e * 16 + 8];
        };
    };
    return 4;
}

// lex_word_type: 1 if t is TT_IDENTIFIER or a keyword's TT_* (including the
// UTF-8 arrow and infinity spellings), else 0. TT_DOTDOT and TT_NEWLINE
// share values with TT_ADDR and TT_EXPORT, so they count too (as in the
// seed's keyword-table scan).
declare func[lex_word_type(t[int])] return[int] {
    if[t == 4] {
        return 1;
    };
    if[t >= 10] {
        if[t <= 48] {
            return 1;
        };
    };
    if[t == 59] {
        return 1;
    };
    if[t >= 90] {
        if[t <= 100] {
            return 1;
        };
    };
    if[t == 102] {
        return 1;
    };
    if[t == 111] {
        return 1;
    };
    return 0;
}
