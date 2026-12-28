/*
 * std/fmt/source/print — the source formatter's printer: one canonical layout
 * for Sigma source (book 27.12).
 *
 *   print[tokens, src] -> the formatted source, as bytes
 *
 * It walks std::syntax's tokens, not the tree. Comments and blank lines are
 * the bytes between one token and the next, so nothing about them has to be
 * stored: every gap is rescanned when the printer reaches it. The layout:
 *
 *   indentation  4 spaces per open bracket whose contents start a new line;
 *                a line inside a block that continues a statement (the line
 *                before ends in, or this one starts with, a binary operator)
 *                gets 4 more
 *   comments     four or more consecutive standalone // lines become one
 *                multiline block comment; shorter runs and inline comments
 *                stay put
 *
 *   line breaks  as in the source, except inside a [ ] or ( ) list with a
 *                comma: a trailing comma puts one element per line; without
 *                one the list goes on one line if it fits in 120 columns, and
 *                is split (adding the comma) if it does not. Nested lists may
 *                split too, but only two expanded levels are allowed along one
 *                expression path; deeper lists stay compact. A list holding a
 *                comment or a multi-line block keeps its own lines.
 *   blank lines  any run becomes one; none after an opening bracket or
 *                before a closing one; one after a multi-line top-level item
 *   spacing      by token pairs (fmt_space)
 *   use[...]     item names sorted (aliases stay with their names); split as
 *                `a,\n b,\n from path` (13.8)
 *   conditions   a list inside if[...] / elif[...] / limit[...] is not split
 *                for length: the condition breaks after && and || where its
 *                author broke it
 *
 * Alignment is a second pass (align.sig): the printer leaves marker bytes
 * where a column may start (FM_EQ before a statement's `=`, FM_TYPE before a
 * field's type, FM_COM before a trailing // comment), each standing for one
 * space, and cancels a marker whose statement does not end on its line.
 */

use[std::core::bytes];
use[std::core::strings];
use[std::alloc::heap];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[Token, TokenKind from std::syntax];

const M_PRESERVE: i64         = 0;
const M_FLAT: i64             = 1;
const M_EXPLODE: i64          = 2;
const WIDTH: i64              = 120;
const MAX_EXPLODED_DEPTH: i64 = 2;
const FM_EQ: i64              = 1;
const FM_COM: i64             = 2;
const FM_TYPE: i64            = 3;

/*
 * ── the printer's token classes ─────────────────────────────────────────
 *
 * Not the compiler's numbers and not std::syntax's kinds: the layout tests
 * compare and range-test these (is_word, is_binop, is_operand_end), so only
 * their order matters. class_of maps a token onto one.
 */

const T_EOF: i64      = 1;
const T_IDENT: i64    = 2; // T_IDENT..T_BYTE: a word
const T_INT: i64      = 3;
const T_FLOAT: i64    = 4;
const T_STR: i64      = 5;
const T_CSTR: i64     = 6;
const T_CHAR: i64     = 7;
const T_BYTE: i64     = 8;
const T_RAWBLOCK: i64 = 9;
const T_ATNAME: i64   = 10;
const T_LPAREN: i64   = 11;
const T_RPAREN: i64   = 12;
const T_LBRACK: i64   = 13;
const T_RBRACK: i64   = 14;
const T_LBRACE: i64   = 15;
const T_RBRACE: i64   = 16;
const T_COMMA: i64    = 17;
const T_SEMI: i64     = 18;
const T_COLON: i64    = 19;
const T_DCOLON: i64   = 20;
const T_DOT: i64      = 21;
const T_DOTDOT: i64   = 22;
const T_EQ: i64       = 23;
const T_FATARROW: i64 = 24;
const T_ARROW: i64    = 25;
const T_QUESTION: i64 = 26;
const T_HASH: i64     = 27;
const T_AT: i64       = 28;
// T_PLUS..T_GE: the binary operators
const T_PLUS: i64     = 29;
const T_MINUS: i64    = 30;
const T_STAR: i64     = 31;
const T_SLASH: i64    = 32;
const T_PERCENT: i64  = 33;
const T_CARET: i64    = 34;
const T_STARSTAR: i64 = 35;
const T_PLUSPLUS: i64 = 36;
const T_SHL: i64      = 37;
const T_SHR: i64      = 38;
const T_ROTL: i64     = 39;
const T_ROTR: i64     = 40;
const T_LT: i64       = 41;
const T_GT: i64       = 42;
const T_LE: i64       = 43;
const T_GE: i64       = 44;
const T_EQEQ: i64     = 45;
const T_NE: i64       = 46;
const T_AMP: i64      = 47;
const T_XOR: i64      = 48;
const T_PIPE: i64     = 49;
const T_ANDAND: i64   = 50;
const T_OROR: i64     = 51;
const T_BANG: i64     = 52;
const T_TILDE: i64    = 53;
const T_PLUSW: i64    = 54;
const T_MINUSW: i64   = 55;
const T_STARW: i64    = 56;
const T_PLUSS: i64    = 57;
const T_MINUSS: i64   = 58;
const T_STARS: i64    = 59;
// a compound assignment: T_ASSIGN_OFS..KW_BASE
const T_ASSIGN_OFS: i64 = 60;
// a keyword: one class here, the layout needs no keyword id
const KW_BASE: i64 = 80;
const KW_LAST: i64 = 80;
const T_OTHER: i64 = 100;

// ── state ───────────────────────────────────────────────────────────────

mut G_src: str   = "";    // the file as it was read
mut G_n: i64     = 0;     // its length
mut G_start: i64 = 0;     // where its first gap starts (past a byte-order mark)
mut G_tk: vector[i64];    // class_of, per token
mut G_to: vector[i64];    // the token's byte offset in G_src
mut G_tl: vector[i64];    // its length
mut G_nt: i64 = 0;        // how many
mut G_match: vector[i64]; // per token: the matching bracket's index, or -1
mut G_par: vector[i64];   // per token: the innermost enclosing opener, or -1
mut G_out: vector[u8];
mut G_col: i64   = 0;     // display column on the current output line
mut G_lind: i64  = 0;     // indent of the current output line
mut G_lhas: i64  = 0;     // the current output line has text
mut G_lastk: i64 = 0;     // the last token printed, or -1
// the open brackets
mut G_fo: vector[i64];    // opener index
mut G_fi: vector[i64];    // indent of the line it opened on
mut G_fm: vector[i64];    // M_*
mut G_fl: vector[i64];    // output line number it opened on
mut G_fs: vector[i64];    // 1: the body of a store (its fields align)
mut G_d: i64    = 0;
mut G_line: i64 = 0;      // output line number
// alignment markers waiting for their statement's end (offsets, or -1)
mut G_peq: i64      = 0;
mut G_ptype: i64    = 0;
mut G_eqok: i64     = 0; // a statement starts this line: its first = may align
mut G_ldepth: i64   = 0; // bracket depth where the line's statement started
mut G_lfirst: i64   = 0; // the first token of the current line
mut G_typenext: i64 = 0;
mut G_lwords: i64   = 0; // every token on the line so far is a word
mut G_topblank: i64 = 0; // a multi-line top-level item just ended
mut G_aftercom: i64 = 0; // a block comment ends the line so far (spaced)
mut G_nitattr: i64  = 0; // inside an @nit attribute (its lint names)
// gap scanning
mut G_cnl: i64   = 0;
mut G_crend: i64 = 0; // end of a run of consecutive // comments
mut G_gcom: i64  = 0; // the gap before the last token asked holds a comment

// ── tokens and source bytes ─────────────────────────────────────────────

// a heap copy of s: the printer keeps the text in a global
func copy_text[s: str] return[own str] {
    expr n = s.len as i64;
    if[n == 0] {
        return "";
    };
    match heap::malloc[n] {
        Ok[p] => {
            @unsafe {
                bytes::copy[bitcast[p, i64], bitcast[s.data, i64], n];
                return view[bitcast[bitcast[p, i64], ptr[u8]], n] as str;
            };
        },
        Err[e] => { panic["fmt: out of memory"]; },
    };
    return "";
}

// source byte q (0: none, as a NUL past the end would be)
func sb[q: i64] return[i64] {
    if[q < 0 || q >= G_n] {
        return 0;
    };
    return G_src[q] as i64;
}

func tk[i: i64] return[i64] {
    return G_tk.get[i];
}

// where token i starts in the source
func tp[i: i64] return[i64] {
    return G_to.get[i];
}

func tl[i: i64] return[i64] {
    return G_tl.get[i];
}

// where token i's printed text starts: a raw body's token holds the text
// between its braces, which are printed with it
func tstart[i: i64] return[i64] {
    if[tk[i] == T_RAWBLOCK] {
        return tp[i] -% 1;
    };
    return tp[i];
}

func te[i: i64] return[i64] {
    if[tk[i] == T_RAWBLOCK] {
        return tp[i] +% tl[i] +% 1;
    };
    return tp[i] +% tl[i];
}

// the text to print for token i (a raw block's braces included)
func ts[i: i64] return[str] {
    return G_src[tstart[i] until te[i]];
}

// the token's own text, without a raw block's braces
func tok_text[i: i64] return[str] {
    return G_src[tp[i] until tp[i] +% tl[i]];
}

// is token i the word w?
func tok_is[i: i64, w: str] return[i64] {
    if[strings::equal[tok_text[i], w]] {
        return 1;
    };
    return 0;
}

// does the source at p, n bytes long, read t?
func range_is[p: i64, n: i64, t: str] return[i64] {
    if[strings::equal[G_src[p until p +% n], t]] {
        return 1;
    };
    return 0;
}

func gap_start[i: i64] return[i64] {
    if[i == 0] {
        return G_start;
    };
    return te[i -% 1];
}

// the printer's class of a token: std::syntax's kind, and the text of an
// operator (the kinds fold every operator into one)
func class_of[k: TokenKind, s: str] return[i64] {
    if[k == TokenKind.Ident] {
        return T_IDENT;
    };
    if[k == TokenKind.Int] {
        return T_INT;
    };
    if[k == TokenKind.Float] {
        return T_FLOAT;
    };
    if[k == TokenKind.Str] {
        return T_STR;
    };
    if[k == TokenKind.CStr] {
        return T_CSTR;
    };
    if[k == TokenKind.Char] {
        return T_CHAR;
    };
    if[k == TokenKind.RawBlock] {
        return T_RAWBLOCK;
    };
    if[k == TokenKind.AtName] {
        return T_ATNAME;
    };
    if[k == TokenKind.Keyword] {
        return KW_BASE;
    };
    if[k == TokenKind.LParen] {
        return T_LPAREN;
    };
    if[k == TokenKind.RParen] {
        return T_RPAREN;
    };
    if[k == TokenKind.LBrack] {
        return T_LBRACK;
    };
    if[k == TokenKind.RBrack] {
        return T_RBRACK;
    };
    if[k == TokenKind.LBrace] {
        return T_LBRACE;
    };
    if[k == TokenKind.RBrace] {
        return T_RBRACE;
    };
    if[k == TokenKind.Comma] {
        return T_COMMA;
    };
    if[k == TokenKind.Semi] {
        return T_SEMI;
    };
    if[k == TokenKind.Colon] {
        return T_COLON;
    };
    if[k == TokenKind.DColon] {
        return T_DCOLON;
    };
    if[k == TokenKind.Dot] {
        return T_DOT;
    };
    if[k == TokenKind.DotDot] {
        return T_DOTDOT;
    };
    if[k == TokenKind.Eq] {
        return T_EQ;
    };
    if[k == TokenKind.FatArrow] {
        return T_FATARROW;
    };
    if[k == TokenKind.Arrow] {
        return T_ARROW;
    };
    if[k == TokenKind.Question] {
        return T_QUESTION;
    };
    if[k == TokenKind.Hash] {
        return T_HASH;
    };
    if[k == TokenKind.At] {
        return T_AT;
    };
    if[k == TokenKind.Eof] {
        return T_EOF;
    };
    if[k == TokenKind.Operator] {
        return class_op[s];
    };
    return T_OTHER;
}

// the class of an operator token, by its spelling
func class_op[s: str] return[i64] {
    if[strings::equal[s, "+"]] {
        return T_PLUS;
    };
    if[strings::equal[s, "-"]] {
        return T_MINUS;
    };
    if[strings::equal[s, "*"]] {
        return T_STAR;
    };
    if[strings::equal[s, "/"]] {
        return T_SLASH;
    };
    if[strings::equal[s, "%"]] {
        return T_PERCENT;
    };
    if[strings::equal[s, "^"]] {
        return T_CARET;
    };
    if[strings::equal[s, "^^"]] {
        return T_XOR;
    };
    if[strings::equal[s, "**"]] {
        return T_STARSTAR;
    };
    if[strings::equal[s, "++"]] {
        return T_PLUSPLUS;
    };
    if[strings::equal[s, "<<"]] {
        return T_SHL;
    };
    if[strings::equal[s, ">>"]] {
        return T_SHR;
    };
    if[strings::equal[s, "<<|"]] {
        return T_ROTL;
    };
    if[strings::equal[s, ">>|"]] {
        return T_ROTR;
    };
    if[strings::equal[s, "<"]] {
        return T_LT;
    };
    if[strings::equal[s, ">"]] {
        return T_GT;
    };
    if[strings::equal[s, "<="]] {
        return T_LE;
    };
    if[strings::equal[s, ">="]] {
        return T_GE;
    };
    if[strings::equal[s, "=="]] {
        return T_EQEQ;
    };
    if[strings::equal[s, "!="]] {
        return T_NE;
    };
    if[strings::equal[s, "&"]] {
        return T_AMP;
    };
    if[strings::equal[s, "|"]] {
        return T_PIPE;
    };
    if[strings::equal[s, "&&"]] {
        return T_ANDAND;
    };
    if[strings::equal[s, "||"]] {
        return T_OROR;
    };
    if[strings::equal[s, "!"]] {
        return T_BANG;
    };
    if[strings::equal[s, "~"]] {
        return T_TILDE;
    };
    if[strings::equal[s, "+%"]] {
        return T_PLUSW;
    };
    if[strings::equal[s, "-%"]] {
        return T_MINUSW;
    };
    if[strings::equal[s, "*%"]] {
        return T_STARW;
    };
    if[strings::equal[s, "+|"]] {
        return T_PLUSS;
    };
    if[strings::equal[s, "-|"]] {
        return T_MINUSS;
    };
    if[strings::equal[s, "*|"]] {
        return T_STARS;
    };
    // every other operator is a compound assignment (`+=`, `*%=`, ...)
    return T_ASSIGN_OFS;
}

func new_i64s[n: i64] return[vector[i64]] {
    mut v      = vector_new[i64][heap::default_allocator[]];
    mut k: i64 = 0;
    limit[k < n][k += 1] {
        match v.push[0] {
            Ok[x] => {},
            Err[e] => { panic["fmt: out of memory"]; },
        };
    };
    return v;
}

// ── output ──────────────────────────────────────────────────────────────

// one byte, without the column bookkeeping
func out_raw[c: i64] {
    match G_out.push[(c) as u8] {
        Ok[x] => {},
        Err[e] => { panic["fmt: out of memory"]; },
    };
}

func out_byte[c: i64] {
    out_raw[c];
    if[c == 10] {
        set G_col = 0;
        set G_line += 1;
    } elif[(c & 192) != 128] {
        set G_col += 1;
    };
    set G_lhas = 1;
}

func out_mem[s: str] {
    over[k = 0 until s.len] {
        out_byte[s[k] as i64];
    };
}

func is_open[k: i64] return[i64] {
    if[k == T_LBRACK || k == T_LPAREN || k == T_LBRACE] {
        return 1;
    };
    return 0;
}

func is_close[k: i64] return[i64] {
    if[k == T_RBRACK || k == T_RPAREN || k == T_RBRACE] {
        return 1;
    };
    return 0;
}

func is_kw[k: i64] return[i64] {
    if[k >= KW_BASE && k <= KW_LAST] {
        return 1;
    };
    return 0;
}

func is_word[k: i64] return[i64] {
    if[(k >= T_IDENT && k <= T_BYTE) || k == T_ATNAME || is_kw[k] == 1] {
        return 1;
    };
    return 0;
}

// an operator that can stand between two operands
func is_binop[k: i64] return[i64] {
    if[k == T_EQ || k == T_FATARROW || k == T_ARROW] {
        return 1;
    };
    if[(k >= T_PLUS && k <= T_GE) || (k >= T_EQEQ && k <= T_OROR) || (k >= T_PLUSW && k <= T_STARS)] {
        return 1;
    };
    if[k >= T_ASSIGN_OFS && k < KW_BASE] {
        return 1;
    };
    return 0;
}

// a token that ends an operand: what follows it is a binary operator
func is_operand_end[k: i64] return[i64] {
    if[k == T_RPAREN || k == T_RBRACK || k == T_RBRACE || k == T_QUESTION] {
        return 1;
    };
    if[(k >= T_IDENT && k <= T_BYTE) || k == T_ATNAME] {
        return 1;
    };
    return 0;
}

// the source had a space or a line break right before token i
func src_space[i: i64] return[i64] {
    if[i == 0] {
        return 0;
    };
    if[tstart[i] > te[i -% 1]] {
        return 1;
    };
    return 0;
}

// token i is a prefix operator (j is the token printed before it)
func is_unary[j: i64, i: i64] return[i64] {
    expr k = tk[i];
    if[k == T_TILDE] {
        return 1;
    };
    if[k != T_MINUS && k != T_PLUS && k != T_STAR && k != T_AMP && k != T_BANG] {
        return 0;
    };
    if[k == T_STAR && i +% 1 < G_nt && tk[i +% 1] == T_IDENT && range_is[tp[i +% 1], tl[i +% 1], "from"] == 1] {
        // use[* from Color]: a glob, not a dereference (book 18.5.7)
        return 0;
    };
    if[j < 0] {
        return 1;
    };
    expr kj = tk[j];
    if[is_operand_end[kj] == 1] {
        return 0;
    };
    if[is_kw[kj] == 1] {
        // `return -1` or `x as i64 - 1`: the source's spacing tells
        if[i +% 1 < G_nt && src_space[i +% 1] == 0] {
            return 1;
        };
        return 0;
    };
    return 1;
}

// 1 when tokens j and i, printed on one line, are separated by a space
func space_between[j: i64, i: i64] return[i64] {
    if[j < 0] {
        return 0;
    };
    expr kp = tk[j];
    expr kc = tk[i];
    if[kc == T_RPAREN || kc == T_RBRACK || kc == T_COMMA || kc == T_SEMI] {
        return 0;
    };
    if[kp == T_LPAREN || kp == T_LBRACK] {
        return 0;
    };
    if[kp == T_COMMA || kp == T_SEMI] {
        return 1;
    };
    if[kp == T_LBRACE && kc == T_RBRACE] {
        // an empty block: {}
        return 0;
    };
    if[kc == T_RBRACE || kp == T_LBRACE || kc == T_LBRACE || kc == T_RAWBLOCK] {
        return 1;
    };
    if[kc == T_DOT || kp == T_DOT || kc == T_DCOLON || kp == T_DCOLON] {
        return 0;
    };
    if[kp == T_AT || kp == T_HASH] {
        return 0;
    };
    if[kp == T_RPAREN && kc == T_IDENT && src_space[i] == 0] {
        // a name hole's suffix in @ast, (name)_all (book 22.17): the two
        // parts are one name
        return 0;
    };
    // lint names in @nit allow[...] are words with hyphens (infinite-loop)
    if[G_nitattr == 1 && (kc == T_MINUS || kp == T_MINUS)] {
        return src_space[i];
    };
    if[kc == T_DOTDOT || kp == T_DOTDOT || kc == T_QUESTION || kp == T_QUESTION] {
        return src_space[i];
    };
    if[kc == T_COLON] {
        return 0;
    };
    if[kp == T_COLON] {
        return 1;
    };
    if[kc == T_LBRACK] {
        if[is_kw[kp] == 1] {
            return src_space[i];
        };
        if[is_word[kp] == 1 || kp == T_RBRACK || kp == T_RPAREN || kp == T_BANG] {
            return 0;
        };
        if[is_binop[kp] == 1 && is_unary[j -% 1, j] == 1] {
            return 0;
        };
        return 1;
    };
    if[kc == T_LPAREN] {
        if[is_word[kp] == 1 || kp == T_RBRACK || kp == T_RPAREN] {
            return src_space[i];
        };
        if[(is_binop[kp] == 1 || kp == T_BANG || kp == T_TILDE) && is_unary[j -% 1, j] == 1] {
            return 0;
        };
        return 1;
    };
    if[kc == T_BANG && is_unary[j, i] == 0] {
        // T!E
        return src_space[i];
    };
    if[kp == T_BANG && is_unary[j -% 1, j] == 0] {
        return src_space[i];
    };
    if[is_binop[kp] == 1 || kp == T_BANG || kp == T_TILDE] {
        if[is_unary[j -% 1, j] == 1] {
            return 0;
        };
        return 1;
    };
    return 1;
}

// ── gaps: whitespace and comments ─────────────────────────────────────

func is_ws[c: i64] return[i64] {
    if[c == 32 || c == 9 || c == 10 || c == 13 || c == 11 || c == 12] {
        return 1;
    };
    return 0;
}

// the first byte at or after q that is not whitespace (or e); line feeds
// passed in G_cnl
func skip_ws[q: i64, e: i64] return[i64] {
    set G_cnl  = 0;
    mut r: i64 = q;
    limit[r < e && is_ws[sb[r]] == 1][r +%= 1] {
        if[sb[r] == '\n' as i64] {
            set G_cnl += 1;
        };
    };
    return r;
}

// one past the comment at q (a // comment ends before its line feed)
func com_end[q: i64, e: i64] return[i64] {
    mut r: i64 = q;
    if[sb[q +% 1] == '/' as i64] {
        limit[r < e && sb[r] != '\n' as i64][r +%= 1] {};
        return r;
    };
    mut depth: i64 = 0;
    limit[r < e] {
        if[sb[r] == '/' as i64 && r +% 1 < e && sb[r +% 1] == '*' as i64] {
            set depth += 1;
            set r +%= 2;
            continue;
        };
        if[sb[r] == '*' as i64 && r +% 1 < e && sb[r +% 1] == '/' as i64] {
            set depth -= 1;
            set r +%= 2;
            if[depth == 0] {
                return r;
            };
            continue;
        };
        set r +%= 1;
    };
    return r;
}

func gap_nl[i: i64] return[i64] {
    expr e      = tstart[i];
    mut q: i64  = gap_start[i];
    mut nl: i64 = 0;
    set G_gcom  = 0;
    limit[q < e] {
        set q = skip_ws[q, e];
        set nl += G_cnl;
        if[q >= e] {
            break;
        };
        set G_gcom = 1;
        set q      = com_end[q, e];
    };
    return nl;
}

// ── output ────────────────────────────────────────────────────────────

// a comment, each line without its trailing whitespace
func out_comment[p: i64, n: i64] {
    mut k: i64 = 0;
    limit[k < n] {
        mut le: i64 = k;
        limit[le < n && sb[p +% le] != '\n' as i64][le +%= 1] {};
        mut t: i64 = le;
        limit[t > k && is_ws[sb[p +% t -% 1]] == 1][t -%= 1] {};
        out_mem[G_src[p +% k until p +% t]];
        if[le < n] {
            out_byte[10];
        };
        set k = le +% 1;
    };
}

// a run of consecutive standalone // comments. Blank lines, block comments,
// block-comment delimiters and tool directive lines stop the run; those lines
// must remain line comments. G_crend is the end of the run.
func comment_run[q: i64, e: i64] return[i64] {
    mut r: i64     = q;
    mut count: i64 = 0;
    set G_crend    = q;
    limit[r < e] {
        if[r +% 1 >= e || sb[r] != '/' as i64 || sb[r +% 1] != '/' as i64] {
            break;
        };
        expr ce         = com_end[r, e];
        mut marker: i64 = r +% 2;
        limit[marker < ce && (sb[marker] == ' ' as i64 || sb[marker] == '\t' as i64)][marker +%= 1] {};
        if[(marker +% 7 <= ce && range_is[marker, 7, "unsafe:"] == 1) ||
            (marker +% 10 <= ce && range_is[marker, 10, "nit:ignore"] == 1) ||
            (marker +% 12 <= ce && range_is[marker, 12, "Generated by"] == 1) ||
            (marker +% 11 <= ce && range_is[marker, 11, "do not edit"] == 1)] {
            break;
        };
        mut x: i64    = r +% 2;
        mut safe: i64 = 1;
        limit[x +% 1 < ce][x +%= 1] {
            if[(sb[x] == '*' as i64 && sb[x +% 1] == '/' as i64) || (sb[x] == '/' as i64 && sb[x +% 1] == '*' as i64)] {
                set safe = 0;
                break;
            };
        };
        if[safe == 0] {
            break;
        };
        set count += 1;
        set G_crend = ce;
        set r       = skip_ws[ce, e];
        if[G_cnl != 1 || r +% 1 >= e || sb[r] != '/' as i64 || sb[r +% 1] != '/' as i64] {
            break;
        };
    };
    return count;
}

// print a run as a single, consistently indented block comment
func out_comment_run[p: i64, last: i64, e: i64] {
    expr ind = G_lind;
    out_mem["/*"];
    mut q: i64 = p;
    limit[q < last] {
        expr ce = com_end[q, e];
        out_break[1, ind];
        out_mem[" *"];
        mut body: i64 = q +% 2;
        mut end: i64  = ce;
        limit[end > body && is_ws[sb[end -% 1]] == 1][end -%= 1] {};
        if[body < end] {
            if[is_ws[sb[body]] == 1] {
                set body += 1;
            };
            out_byte[32];
            out_mem[G_src[body until end]];
        };
        set q = skip_ws[ce, e];
    };
    out_break[1, ind];
    out_mem[" */"];
}

// a marker's byte back to a plain space: its statement left the line
func cancel_markers[] {
    if[G_peq >= 0] {
        G_out.put[G_peq, 32 as u8];
        set G_peq = 0 -% 1;
    };
    if[G_ptype >= 0] {
        G_out.put[G_ptype, 32 as u8];
        set G_ptype = 0 -% 1;
    };
}

// k line breaks (k = 2 leaves a blank line), then the indent
func out_break[k: i64, ind: i64] {
    cancel_markers[];
    set G_typenext = 0;
    if[G_out.count[] > 0] {
        mut j: i64 = 0;
        limit[j < k][j +%= 1] {
            out_byte[10];
        };
    };
    mut s: i64 = 0;
    limit[s < ind][s +%= 1] {
        out_raw[32];
    };
    set G_col  = ind;
    set G_lind = ind;
    set G_lhas = 0;
}

// ── brackets ──────────────────────────────────────────────────────────

func top[] return[i64] {
    return G_d -% 1;
}

// the { at o opens a store's body: `store Name {`, `store[enum] E {`
func is_store_body[o: i64] return[i64] {
    if[tk[o] != T_LBRACE] {
        return 0;
    };
    mut j: i64 = o -% 1;
    limit[j >= 0][j -%= 1] {
        expr k = tk[j];
        if[k == T_SEMI || k == T_LBRACE || k == T_RBRACE] {
            return 0;
        };
        if[k == T_RBRACK || k == T_RPAREN] {
            if[G_match.get[j] >= 0] {
                set j = G_match.get[j];
            };
            continue;
        };
        if[range_is[tp[j], tl[j], "store"] == 1 || range_is[tp[j], tl[j], "union"] == 1] {
            return 1;
        };
    };
    return 0;
}

func push_frame[o: i64, m: i64] {
    G_fo.put[G_d, o];
    G_fi.put[G_d, G_lind];
    G_fm.put[G_d, m];
    G_fl.put[G_d, G_line];
    G_fs.put[G_d, is_store_body[o]];
    set G_d += 1;
}

// the indent of a line whose first token is i (as_close: i closes the top
// bracket)
func line_indent[i: i64, as_close: i64] return[i64] {
    if[G_d == 0] {
        if[continues[i] == 1] {
            return 4;
        };
        return 0;
    };
    expr t = top[];
    if[as_close == 1 && is_close[tk[i]] == 1] {
        return G_fi.get[t];
    };
    mut ind: i64 = G_fi.get[t] +% 4;
    expr k       = tk[G_fo.get[t]];
    if[(k == T_LBRACE || G_fm.get[t] == M_EXPLODE) && continues[i] == 1] {
        set ind += 4;
    };
    return ind;
}

// a line starting with token i continues the statement of the line before
func continues[i: i64] return[i64] {
    if[G_lastk < 0] {
        return 0;
    };
    expr kl = tk[G_lastk];
    if[is_binop[kl] == 1 && is_unary[G_lastk -% 1, G_lastk] == 0] {
        return 1;
    };
    expr k = tk[i];
    if[k == T_DOT || k == T_ANDAND || k == T_OROR || k == T_FATARROW || k == T_ARROW] {
        return 1;
    };
    if[is_binop[k] == 1 && k != T_STAR && k != T_AMP && k != T_MINUS && k != T_PLUS] {
        return 1;
    };
    return 0;
}

// the direct comma before the closer c of the bracket opened at o, or -1
func trailing_comma[o: i64, c: i64] return[i64] {
    if[c -% 1 > o && tk[c -% 1] == T_COMMA] {
        return c -% 1;
    };
    return 0 -% 1;
}

func direct_commas[o: i64, c: i64] return[i64] {
    mut n: i64 = 0;
    mut j: i64 = o +% 1;
    limit[j < c] {
        if[is_open[tk[j]] == 1 && G_match.get[j] > j] {
            set j = G_match.get[j] +% 1;
            continue;
        };
        if[tk[j] == T_COMMA] {
            set n += 1;
        };
        set j +%= 1;
    };
    return n;
}

// the width of tokens a..b on one line, or -1 when they cannot share one
// (a comment, a multi-line token, a multi-line block, a forced split)
func flat_width[a: i64, b: i64, compact_nested: i64] return[i64] {
    mut w: i64      = 0;
    mut prev: i64   = 0 -% 1;
    mut j: i64      = a;
    mut braces: i64 = 0;
    limit[j <= b][j +%= 1] {
        expr k = tk[j];
        if[j > a] {
            expr nl = gap_nl[j];
            if[G_gcom == 1] {
                return 0 -% 1;
            };
            if[nl > 0 && braces > 0] {
                return 0 -% 1;
            };
        };
        if[k == T_LBRACE] {
            set braces += 1;
        } elif[k == T_RBRACE] {
            set braces -= 1;
        };
        if[k == T_COMMA && j +% 1 <= b && is_close[tk[j +% 1]] == 1 && G_par.get[j] == G_match.get[j +% 1]] {
            // a trailing comma: dropped from this list on one line, but one
            // inside it keeps that inner list split, unless the nesting cap
            // says the entire descendant expression must stay compact
            if[G_match.get[j +% 1] != a && compact_nested == 0] {
                return 0 -% 1;
            };
            continue;
        };
        expr p     = tstart[j];
        expr n     = te[j] -% p;
        mut q: i64 = 0;
        limit[q < n][q +%= 1] {
            expr c = sb[p +% q];
            if[c == 10] {
                return 0 -% 1;
            };
            if[(c & 192) != 128] {
                set w += 1;
            };
        };
        if[prev >= 0] {
            set w += space_between[prev, j];
        };
        set prev = j;
    };
    return w;
}

// the width of what follows token c on its source line
func rest_width[c: i64] return[i64] {
    mut w: i64    = 0;
    mut prev: i64 = c;
    mut j: i64    = c +% 1;
    limit[j < G_nt -% 1][j +%= 1] {
        expr nl = gap_nl[j];
        if[nl > 0 || G_gcom == 1] {
            break;
        };
        expr p     = tstart[j];
        expr n     = te[j] -% p;
        mut q: i64 = 0;
        limit[q < n][q +%= 1] {
            expr ch = sb[p +% q];
            if[ch == 10] {
                return w;
            };
            if[(ch & 192) != 128] {
                set w += 1;
            };
        };
        set w += space_between[prev, j];
        set prev = j;
    };
    return w;
}

// the layout of the list opened at o
func decide[o: i64] return[i64] {
    if[G_d > 0 && G_fm.get[top[]] == M_FLAT] {
        return M_FLAT;
    };
    expr k = tk[o];
    if[k == T_LBRACE] {
        return M_PRESERVE;
    };
    expr c = G_match.get[o];
    if[c < 0 || direct_commas[o, c] == 0] {
        return M_PRESERVE;
    };
    /*
     * A long outer call can justify one nested list breaking as well. Beyond
     * that, keep deeper calls compact: recursively exploding every bracket
     * turns one expression into a vertical syntax tree. This is deliberately
     * checked before the trailing-comma rule, since those commas may have
     * been inserted by an earlier formatter pass at a deeper level.
     */
    mut exploded: i64 = 0;
    mut depth: i64    = G_d -% 1;
    limit[depth >= 0][depth -%= 1] {
        if[G_fm.get[depth] == M_EXPLODE] {
            set exploded += 1;
        };
    };
    if[exploded >= MAX_EXPLODED_DEPTH] {
        if[flat_width[o, c, 1] >= 0] {
            return M_FLAT;
        };
        return M_PRESERVE;
    };
    // inside a keyword's bracket that is not a list (if[...], elif[...],
    // limit[...]: a condition), a list is not split for length: the
    // condition's own line breaks (after && and ||) are the author's
    mut in_cond: i64 = 0;
    mut fr: i64      = G_d -% 1;
    limit[fr >= 0][fr -%= 1] {
        // out through brackets that are not lists, to a keyword's
        expr topo = G_fo.get[fr];
        if[tk[topo] == T_LBRACE || G_fm.get[fr] != M_PRESERVE || direct_commas[topo, G_match.get[topo]] != 0] {
            break;
        };
        if[tk[topo] == T_LBRACK && topo > 0 && is_kw[tk[topo -% 1]] == 1] {
            set in_cond = 1;
            break;
        };
    };
    if[trailing_comma[o, c] >= 0] {
        return M_EXPLODE;
    };
    expr w = flat_width[o, c, 0];
    if[w < 0] {
        return M_PRESERVE;
    };
    if[in_cond == 1] {
        return M_FLAT;
    };
    mut col: i64 = G_col;
    if[G_lhas == 1 && G_lastk >= 0] {
        set col += space_between[G_lastk, o];
    };
    if[col +% w +% rest_width[c] <= WIDTH] {
        return M_FLAT;
    };
    return M_EXPLODE;
}

// ── use[a, b from path] ───────────────────────────────────────────────

func is_from[j: i64] return[i64] {
    if[tk[j] == T_IDENT && range_is[tp[j], tl[j], "from"] == 1] {
        return 1;
    };
    return 0;
}

// token a's text sorts before token b's
func tok_less[a: i64, b: i64] return[i64] {
    expr pa    = tp[a];
    expr pb    = tp[b];
    expr na    = tl[a];
    expr nb    = tl[b];
    mut k: i64 = 0;
    limit[k < na && k < nb][k +%= 1] {
        expr ca = sb[pa +% k];
        expr cb = sb[pb +% k];
        if[ca != cb] {
            if[ca < cb] {
                return 1;
            };
            return 0;
        };
    };
    if[na < nb] {
        return 1;
    };
    return 0;
}

// an item list use[...] opened at o, printed with its names sorted; 0 when
// it is not one this can reorder (then it is an ordinary list)
func print_use[o: i64] return[i64] {
    expr c = G_match.get[o];
    if[c < 0] {
        return 0;
    };
    // Each item is [name token, alias token (-1 when absent)].
    expr names  = new_i64s[(c -% o) *% 2 +% 2];
    mut nn: i64 = 0;
    mut j: i64  = o +% 1;
    mut tc: i64 = 0;
    limit[j < c] {
        if[tk[j] != T_IDENT || is_from[j] == 1] {
            return 0;
        };
        expr name      = j;
        mut alias: i64 = 0 -% 1;
        set j += 1;
        if[tok_is[j, "as"] == 1] {
            set j += 1;
            if[j >= c || tk[j] != T_IDENT] {
                return 0;
            };
            set alias = j;
            set j += 1;
        };
        names.put[nn *% 2, name];
        names.put[nn *% 2 +% 1, alias];
        set nn += 1;
        if[is_from[j] == 1] {
            break;
        };
        if[tk[j] != T_COMMA] {
            return 0;
        };
        set j += 1;
        if[is_from[j] == 1] {
            set tc = 1;
            break;
        };
    };
    if[j >= c || nn == 0] {
        return 0;
    };
    expr fr    = j;
    mut q: i64 = o +% 1;
    limit[q <= c][q +%= 1] {
        gap_nl[q];
        if[G_gcom == 1] {
            return 0;
        };
        if[q > fr && tk[q] != T_IDENT && tk[q] != T_DCOLON && tk[q] != T_DOT && is_kw[tk[q]] == 0 && q != c] {
            return 0;
        };
    };
    // insertion sort by source name; move each alias token with its name
    mut a: i64 = 1;
    limit[a < nn][a +%= 1] {
        expr x     = names.get[a *% 2];
        expr xa    = names.get[a *% 2 +% 1];
        mut b: i64 = a;
        limit[b > 0 && tok_less[x, names.get[(b -% 1) *% 2]] == 1][b -%= 1] {
            names.put[b *% 2, names.get[(b -% 1) *% 2]];
            names.put[b *% 2 +% 1, names.get[(b -% 1) *% 2 +% 1]];
        };
        names.put[b *% 2, x];
        names.put[b *% 2 +% 1, xa];
    };
    // widths
    mut w: i64 = 2;
    mut s: i64 = 0;
    limit[s < nn][s +%= 1] {
        expr nm = names.get[s *% 2];
        expr al = names.get[s *% 2 +% 1];
        set w += tl[nm];
        if[al >= 0] {
            set w += 4 +% tl[al]; // " as "
        };
        if[s > 0] {
            set w += 2;
        };
    };
    mut tw: i64   = 0;
    mut prev: i64 = 0 -% 1;
    set q         = fr;
    limit[q < c][q +%= 1] {
        set tw += tl[q];
        if[prev >= 0] {
            set tw += space_between[prev, q];
        };
        set prev = q;
    };
    set w += 1 +% tw;
    mut explode: i64 = tc;
    if[G_col +% w +% rest_width[c] > WIDTH] {
        set explode = 1;
    };
    expr home = G_lind;
    out_byte[91];
    expr ind = G_lind +% 4;
    set s    = 0;
    limit[s < nn][s +%= 1] {
        expr nm = names.get[s *% 2];
        expr al = names.get[s *% 2 +% 1];
        if[explode == 1] {
            out_break[1, ind];
        } elif[s > 0] {
            out_byte[32];
        };
        out_mem[tok_text[nm]];
        if[al >= 0] {
            out_byte[32];
            out_byte[97];
            out_byte[115];
            out_byte[32];
            out_mem[tok_text[al]];
        };
        if[explode == 1 || s +% 1 < nn] {
            out_byte[44];
        };
    };
    if[explode == 1] {
        out_break[1, ind];
    } else {
        out_byte[32];
    };
    set prev = 0 -% 1;
    set q    = fr;
    limit[q < c][q +%= 1] {
        if[prev >= 0 && space_between[prev, q] == 1] {
            out_byte[32];
        };
        out_mem[tok_text[q]];
        set prev = q;
    };
    if[explode == 1] {
        out_break[1, home];
    };
    out_byte[93];
    set G_lastk = c;
    return 1;
}

// token i's text spans lines
func tok_has_nl[i: i64] return[i64] {
    mut q: i64 = tstart[i];
    limit[q < te[i]][q +%= 1] {
        if[sb[q] == '\n' as i64] {
            return 1;
        };
    };
    return 0;
}

// ── the walk ──────────────────────────────────────────────────────────

// the line breaks wanted before token i, before its gap's comments
func want_break[i: i64] return[i64] {
    expr nl    = gap_nl[i];
    mut b: i64 = nl;
    if[b > 2] {
        set b = 2;
    };
    if[G_d > 0] {
        expr t = top[];
        expr m = G_fm.get[t];
        expr o = G_fo.get[t];
        if[m == M_FLAT] {
            return 0;
        };
        if[m == M_EXPLODE] {
            if[i == G_match.get[o] || G_lastk == o] {
                return 1;
            };
            if[G_lastk >= 0 && tk[G_lastk] == T_COMMA && G_par.get[G_lastk] == o && b < 1] {
                set b = 1;
            };
        };
    };
    if[b == 2 && G_lastk >= 0 && is_open[tk[G_lastk]] == 1] {
        set b = 1;
    };
    if[b == 2 && is_close[tk[i]] == 1] {
        set b = 1;
    };
    if[G_d == 0 && b == 1 && G_topblank == 1] {
        set b = 2;
    };
    return b;
}

// the gap before token i: its comments, then the line breaks
func print_gap[i: i64, want: i64] {
    expr e            = tstart[i];
    mut q: i64        = gap_start[i];
    mut ownline: i64  = 0;
    mut seen: i64     = 0;
    mut lastline: i64 = 0;
    mut cap1: i64     = 0;
    if[G_lastk >= 0 && is_open[tk[G_lastk]] == 1] {
        set cap1 = 1;
    };
    limit[q < e] {
        set q = skip_ws[q, e];
        if[q >= e] {
            break;
        };
        mut ce: i64     = com_end[q, e];
        mut isline: i64 = 0;
        if[sb[q +% 1] == '/' as i64] {
            set isline = 1;
        };
        if[G_cnl == 0 && G_lhas == 1 && G_out.count[] > 0] {
            if[isline == 1] {
                out_raw[FM_COM];
                set G_col += 1;
            } elif[G_lastk < 0 || (tk[G_lastk] != T_LBRACK && tk[G_lastk] != T_LPAREN)] {
                out_byte[32];
            };
        } else {
            mut k: i64 = G_cnl;
            if[k > 2] {
                set k = 2;
            };
            if[k < 1] {
                set k = 1;
            };
            if[cap1 == 1 && seen == 0] {
                set k = 1;
            };
            if[G_d == 0 && G_topblank == 1 && seen == 0] {
                set k = 2;
            };
            out_break[k, line_indent[i, 0]];
            set ownline = 1;
        };
        if[isline == 1 && (G_cnl > 0 || G_lhas == 0)] {
            expr before = G_cnl;
            expr count  = comment_run[q, e];
            set G_cnl   = before;
            if[count > 3] {
                out_comment_run[q, G_crend, e];
                set ce = G_crend;
            } else {
                out_comment[q, ce -% q];
            };
        } else {
            out_comment[q, ce -% q];
        };
        set seen     = 1;
        set lastline = isline;
        set q        = ce;
    };
    mut b: i64 = want;
    if[seen == 1] {
        mut b2: i64 = G_cnl;
        if[b2 > 2] {
            set b2 = 2;
        };
        if[lastline == 1 && b2 < 1] {
            set b2 = 1;
        };
        if[ownline == 0 && want >= 1 && b2 < 1] {
            set b2 = 1;
        };
        if[ownline == 0 && want == 2 && b2 < 2] {
            set b2 = 2;
        };
        if[b2 == 2 && is_close[tk[i]] == 1] {
            set b2 = 1;
        };
        if[want == 0 && G_d > 0 && G_fm.get[top[]] == M_FLAT] {
            set b2 = 0;
        };
        set b = b2;
        if[i == G_nt -% 1] {
            return;
        };
    };
    if[i == G_nt -% 1] {
        return;
    };
    if[b > 0 || G_out.count[] == 0] {
        out_break[b, line_indent[i, 1]];
        set G_lfirst = i;
        set G_lwords = 1;
        set G_ldepth = G_d;
        set G_eqok   = 0;
        if[(G_d == 0 || tk[G_fo.get[top[]]] == T_LBRACE) && continues[i] == 0] {
            set G_eqok = 1;
        };
    } elif[seen == 1 && lastline == 0] {
        // after a block comment on this line
        if[is_close[tk[i]] == 0 && tk[i] != T_COMMA && tk[i] != T_SEMI] {
            out_byte[32];
        };
        set G_aftercom = 1;
    };
}

func print_token[i: i64] {
    expr k = tk[i];
    // the space before it
    if[G_aftercom == 1] {
        set G_aftercom = 0;
    } elif[G_lhas == 1 && G_lastk >= 0] {
        if[G_typenext == 1] {
            set G_ptype = G_out.count[];
            out_raw[FM_TYPE];
            set G_col += 1;
        } elif[k == T_EQ && G_eqok == 1 && G_d == G_ldepth] {
            set G_peq = G_out.count[];
            out_raw[FM_EQ];
            set G_col += 1;
            set G_eqok = 0;
        } elif[space_between[G_lastk, i] == 1] {
            out_byte[32];
        };
    };
    set G_typenext = 0;
    if[k == T_EQ] {
        set G_eqok = 0;
    };
    out_mem[ts[i]];
    set G_lhas = 1;
    // a field `[mut] name: T;` on its own line in a store's body
    if[is_word[k] == 0 && k != T_COLON] {
        set G_lwords = 0;
    };
    if[k == T_COLON && G_lwords == 1 && tk[i -% 1] == T_IDENT && G_d > 0 && G_d == G_ldepth && G_eqok == 1] {
        if[G_fs.get[top[]] == 1] {
            set G_typenext = 1;
        };
        set G_lwords = 0;
    };
    if[k == T_SEMI && G_d == G_ldepth] {
        // the statement ended on this line: its markers stay
        set G_peq   = 0 -% 1;
        set G_ptype = 0 -% 1;
        set G_eqok  = 0;
    };
}

// ── the entry ───────────────────────────────────────────────────────────

// take the tokens and the source text: the classes, offsets and lengths the
// printer walks
func setup[toks: vector[Token], src: str] {
    set G_src = copy_text[src];
    set G_n   = src.len as i64;
    set G_nt  = toks.count[];
    set G_tk  = new_i64s[G_nt];
    set G_to  = new_i64s[G_nt];
    set G_tl  = new_i64s[G_nt];
    over[i = 0 until G_nt] {
        expr t = toks.get[i];
        expr o = t.span.start;
        expr n = t.span.end - t.span.start;
        G_tk.put[i, class_of[t.kind, G_src[o until o +% n]]];
        G_to.put[i, o];
        G_tl.put[i, n];
    };
    set G_start = 0;
    if[G_n >= 3 && sb[0] == 239 && sb[1] == 187 && sb[2] == 191] {
        set G_start = 3;
    };
}

// the formatted source of the tokens
export func print[toks: vector[Token], src: str] return[vector[u8]] {
    setup[toks, src];
    set G_out      = vector_new[u8][heap::default_allocator[]];
    set G_col      = 0;
    set G_lind     = 0;
    set G_lhas     = 0;
    set G_lastk    = 0 -% 1;
    set G_d        = 0;
    set G_line     = 0;
    set G_peq      = 0 -% 1;
    set G_ptype    = 0 -% 1;
    set G_eqok     = 1;
    set G_ldepth   = 0;
    set G_lfirst   = 0;
    set G_typenext = 0;
    set G_topblank = 0;
    set G_nitattr  = 0;
    // brackets
    set G_match = new_i64s[G_nt + 1];
    set G_par   = new_i64s[G_nt + 1];
    expr stack  = new_i64s[G_nt + 1];
    mut sp: i64 = 0;
    mut i: i64  = 0;
    limit[i < G_nt][i +%= 1] {
        G_match.put[i, 0 -% 1];
        if[sp > 0] {
            G_par.put[i, stack.get[sp -% 1]];
        } else {
            G_par.put[i, 0 -% 1];
        };
        expr k = tk[i];
        if[is_open[k] == 1] {
            stack.put[sp, i];
            set sp += 1;
        } elif[is_close[k] == 1 && sp > 0] {
            set sp -= 1;
            expr o = stack.get[sp];
            G_match.put[o, i];
            G_match.put[i, o];
            G_par.put[i, G_par.get[o]];
        };
    };
    set G_fo = new_i64s[G_nt + 1];
    set G_fi = new_i64s[G_nt + 1];
    set G_fm = new_i64s[G_nt + 1];
    set G_fl = new_i64s[G_nt + 1];
    set G_fs = new_i64s[G_nt + 1];
    set i    = 0;
    limit[i < G_nt -% 1] {
        expr k = tk[i];
        if[is_close[k] == 1 && G_d > 0 && G_match.get[i] == G_fo.get[top[]]] {
            expr t = top[];
            if[G_fm.get[t] == M_EXPLODE && trailing_comma[G_fo.get[t], i] < 0] {
                out_byte[44];
            };
        };
        expr wb = want_break[i];
        print_gap[i, wb];
        if[k != T_SEMI] {
            // `};` after a multi-line item keeps the blank line after it
            set G_topblank = 0;
        };
        // a list's trailing comma goes when the list is on one line
        if[k == T_COMMA && G_d > 0 && G_fm.get[top[]] == M_FLAT && i +% 1 < G_nt && G_par.get[i] == G_fo.get[top[]] && is_close[tk[i +% 1]] == 1] {
            set i +%= 1;
            continue;
        };
        if[G_d == 0 && k == T_ATNAME && range_is[tp[i], tl[i], "@nit"] == 1] {
            set G_nitattr = 1;
        } elif[G_d == 0 && (k == T_SEMI || is_kw[k] == 1)] {
            set G_nitattr = 0;
        };
        if[k == T_LBRACK && G_d == 0 && G_lastk >= 0 && is_kw[tk[G_lastk]] == 1 && range_is[tp[G_lastk], tl[G_lastk], "use"] == 1 && print_use[i] == 1] {
            set i = G_match.get[i] +% 1;
            continue;
        };
        if[is_open[k] == 1] {
            expr m = decide[i];
            print_token[i];
            push_frame[i, m];
        } elif[is_close[k] == 1 && G_d > 0 && G_match.get[i] == G_fo.get[top[]]] {
            expr t  = top[];
            expr fl = G_fl.get[t];
            print_token[i];
            set G_d -= 1;
            if[fl != G_line] {
                // what follows a multi-line list on its closing line (`] {`,
                // `] return[T] {`) is indented from where the list opened
                set G_lind = G_fi.get[t];
            };
            if[G_d == 0 && k == T_RBRACE && fl != G_line] {
                set G_topblank = 1;
            };
        } else {
            print_token[i];
            if[G_d == 0 && k == T_RAWBLOCK && tok_has_nl[i] == 1] {
                // a multi-line @asm / @sigil body at the top level
                set G_topblank = 1;
            };
        };
        set G_lastk = i;
        set i +%= 1;
    };
    // the comments after the last token
    print_gap[G_nt -% 1, 0];
    if[G_out.count[] > 0] {
        out_byte[10];
    };
    return G_out;
}

// ── checks: what formatting must not change ─────────────────────────────

// the tokens as a multiset, commas aside (use[...] names are reordered)
export func token_digest[toks: vector[Token], src: str] return[i64] {
    setup[toks, src];
    mut s1: i64  = 0;
    mut s2: i64  = 0;
    mut cnt: i64 = 0;
    mut i: i64   = 0;
    limit[i < G_nt -% 1][i +%= 1] {
        if[tk[i] != T_COMMA] {
            expr h = strings::hash[tok_text[i]] as[truncate, i64] +% tk[i];
            set s1 = s1 +% h;
            set s2 = s2 +% h *% (h | 1);
            set cnt += 1;
        };
    };
    return s1 +% s2 *% 31 +% cnt *% 1000003;
}

// Hash a comment's text a line at a time. Delimiters and indentation are not
// significant: this lets a run of // comments compare equal to the block
// comment that print_gap emits for it.
func digest_comment[h: i64, q: i64, ce: i64, isline: i64] return[i64] {
    mut s: i64 = q +% 2;
    mut e: i64 = ce;
    if[isline == 0] {
        set e -= 2;
    };
    mut hash: i64  = h;
    mut first: i64 = 1;
    limit[s <= e] {
        mut le: i64 = s;
        limit[le < e && sb[le] != '\n' as i64][le +%= 1] {};
        mut a: i64 = s;
        mut b: i64 = le;
        limit[b > a && is_ws[sb[b -% 1]] == 1][b -%= 1] {};
        if[isline == 1] {
            if[a < b && is_ws[sb[a]] == 1] {
                set a += 1;
            };
        } else {
            limit[a < b && is_ws[sb[a]] == 1][a +%= 1] {};
            if[a < b && sb[a] == '*' as i64 && (a +% 1 == b || is_ws[sb[a +% 1]] == 1)] {
                set a += 1;
                if[a < b && is_ws[sb[a]] == 1] {
                    set a += 1;
                };
            };
        };
        if[isline == 0 && a == b && (first == 1 || le == e)] {
            // the opening and closing lines of our generated block
        } else {
            mut x: i64 = a;
            limit[x < b][x +%= 1] {
                set hash = hash *% 131 +% sb[x];
            };
            set hash = hash *% 131 +% 1;
        };
        if[le >= e] {
            break;
        };
        set s     = le +% 1;
        set first = 0;
    };
    return hash;
}

// the comments in order, independent of // versus block delimiters
export func comment_digest[toks: vector[Token], src: str] return[i64] {
    setup[toks, src];
    mut h: i64 = 7;
    mut i: i64 = 0;
    limit[i < G_nt][i +%= 1] {
        expr e     = tstart[i];
        mut q: i64 = gap_start[i];
        limit[q < e] {
            set q = skip_ws[q, e];
            if[q >= e] {
                break;
            };
            expr ce     = com_end[q, e];
            expr isline = sb[q +% 1] == '/' as i64;
            set h       = digest_comment[h, q, ce, isline as i64];
            set q       = ce;
        };
    };
    return h;
}
