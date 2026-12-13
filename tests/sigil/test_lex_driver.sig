// ═════════════════════════════════════════════════════════════════════════════
// test_lex_driver.sig — sigIL lexer test (refactored: helpers not everything drawer)
// ═════════════════════════════════════════════════════════════════════════════
// Tokenizes a sigIL snippet and prints the token sequence.
// ═════════════════════════════════════════════════════════════════════════════

use[std.io];
use[std.string];

// ─── Token types needed for test snippet ───────────────────────────────

const[int][TT_EOF]   = 0;
const[int][TT_INT]   = 1;
const[int][TT_TMP]   = 4;
const[int][TT_LBL]   = 5;
const[int][TT_IDENT] = 7;
const[int][TT_I32]   = 14;
const[int][TT_ADD]   = 30;
const[int][TT_SUB]   = 31;
const[int][TT_MUL]   = 32;
const[int][TT_RET]   = 69;
const[int][TT_FUNC]  = 92;
const[int][TT_PUB]   = 93;
const[int][TT_COMMA] = 100;
const[int][TT_EQ]    = 101;
const[int][TT_COLON] = 102;
const[int][TT_LPAREN]= 103;
const[int][TT_RPAREN]= 104;
const[int][TT_LBRACE]= 105;
const[int][TT_RBRACE]= 106;
const[int][TT_NL]    = 112;
const[int][TT_ERROR] = 255;

// The sigIL source to tokenize
const[str][sigil_src] = "pub func i32 @main() {\n@entry:\n    %a = add i32 3, 4\n    %b = sub i32 %a, 1\n    %c = mul i32 %b, 2\n    ret i32 %c\n}\n";

// ─── Lexer Store ───────────────────────────────────────────────────────

store[Lexer] {
    var[src]; var[pos]; var[line]; var[sz];
    vec[byte][tb] size[64];
    var[tok]; var[tok_int]; var[tok_start];

    declare op[init(buf, len)] {
        op set[src] = buf; op set[pos] = 0;
        op set[line] = 1; op set[sz] = len;
        op set[tok] = 0; op set[tok_int] = 0; op set[tok_start] = 0;
    };

    // ── print_tok ───────────────────────────────────────────────────────
    declare op[print_tok()] {
        expr[t] = tok;
        // Control flow
        if[t == TT_EOF]    { io.out[str]["EOF\n"]; };
        if[t == TT_NL]     { io.out[str]["NL\n"]; };
        // Prefix tokens
        if[t == TT_TMP]    { io.out[str]["TMP\n"]; };
        if[t == TT_LBL]    { io.out[str]["LBL\n"]; };
        // Literals
        if[t == TT_INT]    { io.out[str]["INT\n"]; };
        if[t == TT_IDENT]  { io.out[str]["IDENT\n"]; };
        // Type keywords
        if[t == TT_I32]    { io.out[str]["I32\n"]; };
        // Instruction keywords
        if[t == TT_ADD]    { io.out[str]["ADD\n"]; };
        if[t == TT_SUB]    { io.out[str]["SUB\n"]; };
        if[t == TT_MUL]    { io.out[str]["MUL\n"]; };
        if[t == TT_RET]    { io.out[str]["RET\n"]; };
        // Top-level keywords
        if[t == TT_FUNC]   { io.out[str]["FUNC\n"]; };
        if[t == TT_PUB]    { io.out[str]["PUB\n"]; };
        // Punctuation
        if[t == TT_COMMA]  { io.out[str]["COMMA\n"]; };
        if[t == TT_EQ]     { io.out[str]["EQ\n"]; };
        if[t == TT_COLON]  { io.out[str]["COLON\n"]; };
        if[t == TT_LPAREN] { io.out[str]["LPAREN\n"]; };
        if[t == TT_RPAREN] { io.out[str]["RPAREN\n"]; };
        if[t == TT_LBRACE] { io.out[str]["LBRACE\n"]; };
        if[t == TT_RBRACE] { io.out[str]["RBRACE\n"]; };
        // Error
        if[t == TT_ERROR]  { io.out[str]["ERROR\n"]; };
    };

    // ── skip_space ──────────────────────────────────────────────────────
    // Advance pos past whitespace and // comments.
    //   EOF   → pos >= sz, tok unchanged (next() checks pos >= sz)
    //   NL    → tok = TT_NL, pos advanced, line incremented
    //   char  → tok_start set to position of first non-whitespace char
    declare op[skip_space()] {
        limit[pos < sz] {
            expr[c] = deref[src + pos];
            if[c == 32 || c == 9] {
                op set[pos] = pos + 1;                    // space / tab
            } elif[c == 10] {
                op set[tok] = TT_NL;
                op set[pos] = pos + 1;
                op set[line] = line + 1;
                break;
            } elif[c == 13] {
                op set[pos] = pos + 1;                    // CR (ignore)
            } elif[c == 47 && pos + 1 < sz && deref[src + pos + 1] == 47] {
                // //-comment: skip to newline
                limit[pos < sz && deref[src + pos] != 10][pos += 1] {}
                if[pos < sz && deref[src + pos] == 10] {
                    op set[pos] = pos + 1;
                };
                op set[line] = line + 1;
            } else {
                op set[tok_start] = pos;                  // start of next token
                break;
            };
        };
    };

    // ── scan_prefix ─────────────────────────────────────────────────────
    // Called when tok_start points to '%', '@', or ':'.
    // Reads the identifier name into tb buffer, sets tok.
    declare op[scan_prefix()] {
        expr[c] = deref[src + tok_start];
        if[c == 37] {       // '%' → temporary
            op set[tok] = TT_TMP; op set[pos] = tok_start + 1;
            expr[ti] = 0;
            limit[pos < sz && ti < 63][pos += 1] {
                expr[cc] = deref[src + pos];
                if[(cc >= 97 && cc <= 122) || cc == 95 || (cc >= 48 && cc <= 57)] {
                    op set[deref[addr[tb] + ti]] = cc; op set[ti] = ti + 1;
                } else { break; };
            };
            op set[deref[addr[tb] + ti]] = 0;
        } elif[c == 64] {   // '@' → label
            op set[tok] = TT_LBL; op set[pos] = tok_start + 1;
            expr[ti] = 0;
            limit[pos < sz && ti < 63][pos += 1] {
                expr[cc] = deref[src + pos];
                if[(cc >= 97 && cc <= 122) || cc == 95 || (cc >= 48 && cc <= 57)] {
                    op set[deref[addr[tb] + ti]] = cc; op set[ti] = ti + 1;
                } else { break; };
            };
            op set[deref[addr[tb] + ti]] = 0;
        } elif[c == 58] {   // ':' → colon (type refs not yet supported)
            op set[tok] = TT_COLON; op set[pos] = tok_start + 1;
        };
    };

    // ── scan_number ─────────────────────────────────────────────────────
    // Called when tok_start points to a digit (0-9).
    // Parses integer, sets tok = TT_INT and tok_int = value.
    declare op[scan_number()] {
        op set[tok] = TT_INT; op set[tok_int] = 0; op set[pos] = tok_start;
        limit[pos < sz][pos += 1] {
            expr[cc] = deref[src + pos];
            if[cc >= 48 && cc <= 57] {
                op set[tok_int] = tok_int * 10 + (cc - 48);
            } else { break; };
        };
    };

    // ── scan_ident ──────────────────────────────────────────────────────
    // Called when tok_start points to alpha or '_'.
    // Reads the identifier name into tb buffer, sets pos past it.
    // Leaves tok = TT_IDENT (may be overridden by classify_keyword).
    declare op[scan_ident()] {
        op set[tok] = TT_IDENT; op set[pos] = tok_start;
        expr[ti] = 0;
        limit[pos < sz && ti < 63][pos += 1] {
            expr[cc] = deref[src + pos];
            if[(cc >= 97 && cc <= 122) || cc == 95 || (cc >= 48 && cc <= 57)] {
                op set[deref[addr[tb] + ti]] = cc; op set[ti] = ti + 1;
            } else { break; };
        };
        op set[deref[addr[tb] + ti]] = 0;
    };

    // ── classify_keyword ────────────────────────────────────────────────
    // Override tok from TT_IDENT to the appropriate keyword type if
    // the identifier in tb matches a known sigIL keyword.
    declare op[classify_keyword()] {
        expr[fc] = deref[addr[tb]];
        expr[ln] = 0;
        limit[deref[addr[tb] + ln] != 0 && ln < 64][ln += 1] {}

        if[ln == 3 && fc == 97] {
            string.streq[addr[tb], "add"];
            if[string[result] == 1] { op set[tok] = TT_ADD; };
        };
        if[ln == 4 && fc == 102 && tok == TT_IDENT] {
            string.streq[addr[tb], "func"];
            if[string[result] == 1] { op set[tok] = TT_FUNC; };
        };
        if[ln == 3 && fc == 105 && tok == TT_IDENT] {
            string.streq[addr[tb], "i32"];
            if[string[result] == 1] { op set[tok] = TT_I32; };
        };
        if[ln == 3 && fc == 109 && tok == TT_IDENT] {
            string.streq[addr[tb], "mul"];
            if[string[result] == 1] { op set[tok] = TT_MUL; };
        };
        if[ln == 3 && fc == 112 && tok == TT_IDENT] {
            string.streq[addr[tb], "pub"];
            if[string[result] == 1] { op set[tok] = TT_PUB; };
        };
        if[ln == 3 && fc == 114 && tok == TT_IDENT] {
            string.streq[addr[tb], "ret"];
            if[string[result] == 1] { op set[tok] = TT_RET; };
        };
        if[ln == 3 && fc == 115 && tok == TT_IDENT] {
            string.streq[addr[tb], "sub"];
            if[string[result] == 1] { op set[tok] = TT_SUB; };
        };
    };

    // ── next ────────────────────────────────────────────────────────────
    // Advance to the next token. Sets tok, tok_int (for INT).
    // Returns through tok: TT_EOF, TT_NL, or any token type.
    declare op[next()] {
        op set[tok] = 0; op set[tok_int] = 0;

        // Phase 1: skip whitespace & comments
        Lexer.skip_space[];

        // Phase 2: check for EOF (only if skip_space didn't find NL)
        if[pos >= sz && tok == 0] { op set[tok] = TT_EOF; }
        // Phase 3: classify if skip_space found a real char
        elif[tok == 0] {
            expr[c] = deref[src + tok_start];
            op set[pos] = tok_start + 1;

            // Prefix characters: % @ :
            if[c == 37 || c == 64 || c == 58] {
                Lexer.scan_prefix[];
            }
            // Digit
            elif[c >= 48 && c <= 57] {
                Lexer.scan_number[];
            }
            // Alpha or underscore
            elif[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95] {
                Lexer.scan_ident[];
                Lexer.classify_keyword[];
            }
            // Single-character punctuation
            else {
                if[c == 44] { op set[tok] = TT_COMMA; };
                if[c == 61] { op set[tok] = TT_EQ; };
                if[c == 40] { op set[tok] = TT_LPAREN; };
                if[c == 41] { op set[tok] = TT_RPAREN; };
                if[c == 123]{ op set[tok] = TT_LBRACE; };
                if[c == 125]{ op set[tok] = TT_RBRACE; };
            };
        };
    };
}

// ─── Test: Tokenize the sigIL source ────────────────────────────────────

declare func[main] {
    string.slen[sigil_src];
    Lexer.init[sigil_src, string[len]];

    limit[tc = 0][tc < 100][tc += 1] {
        Lexer.next[];
        expr[t] = Lexer[tok];
        Lexer.print_tok[];
        if[t == TT_EOF] { break; };
    };
}
