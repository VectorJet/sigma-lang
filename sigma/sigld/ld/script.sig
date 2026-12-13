/*
 * sigld/ld/script — linker scripts: the part of GNU ld's language that
 * freestanding Sigma programs use (runtime/gba/gba.ld, sigc --script):
 *
 *   ENTRY(sym)  OUTPUT_FORMAT(...) OUTPUT_ARCH(...) (ignored)
 *   MEMORY { name (rwx) : ORIGIN = expr, LENGTH = expr ... }
 *   SECTIONS {
 *       sym = expr;   . = expr;   PROVIDE(sym = expr);
 *       .name [addr] [(NOLOAD)] : [AT(lma)] { items } [> region] [AT> region]
 *       /DISCARD/ : { patterns }
 *   }
 *   items: file(pattern ...)  KEEP(...)  SORT(...)  sym = expr;  . = expr;
 *   expressions: numbers (K, M suffixes), symbols, `.`, ADDR SIZEOF LOADADDR
 *   ORIGIN LENGTH ALIGN MAX MIN ABSOLUTE DEFINED, unary - ~ !, * / % + -
 *   << >> < <= > >= == != & | && ||
 *
 * Sections are placed in script order, each input section in the first rule
 * that matches it; sections no rule names are placed after the last one.
 * Every allocated output section is its own PT_LOAD (address, load address).
 */

use[std::platform::linux::consts];
use[std::platform::virtual_memory::mapping];
use[std::fs::file];
use[std::fs::stat];
use[util];
use[db];
use[layout];

// ── tokens ──────────────────────────────────────────────────────────────

const T_WORD: i64  = 1;
const T_NUM: i64   = 2;
const T_PUNCT: i64 = 3;
const T_STR: i64   = 4;
const T_END: i64   = 5;

store Tok {
    mut kind: i64;
    mut text: str;
    mut line: i64;
}

mut toks       = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Tok) as i64];
mut tp: i64    = 0;
mut spath: str = "";

func tok[i: i64] return[ptr[Tok]] {
    @unsafe { return bitcast[toks.at + i * toks.esz, ptr[Tok]]; };
}

func add_tok[kind: i64, a: i64, n: i64, line: i64] {
    expr i     = util::tab_add[addr[toks]];
    expr t     = tok[i];
    set t.kind = kind;
    set t.text = util::sview[a, n];
    set t.line = line;
}

func word_char[c: i64] return[bool] {
    return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c == 46
        || c == 36 || c == 42 || c == 63 || c == 47 || c == 45 || c == 91 || c == 93 || c == 94;
}

func lex[p: i64, n: i64] {
    mut i: i64    = 0;
    mut line: i64 = 1;
    limit[i < n] {
        expr c = util::ld8[p + i];
        if[c == 10] {
            set line += 1;
            set i += 1;
        } elif[c == 32 || c == 9 || c == 13] {
            set i += 1;
        } elif[c == 47 && i + 1 < n && util::ld8[p + i + 1] == 42] {
            set i += 2;
            limit[i + 1 < n && !(util::ld8[p + i] == 42 && util::ld8[p + i + 1] == 47)][i += 1] {
                if[util::ld8[p + i] == 10] {
                    set line += 1;
                };
            };
            set i += 2;
        } elif[c == 34] {
            mut e = i + 1;
            limit[e < n && util::ld8[p + e] != 34][e += 1] {};
            add_tok[T_STR, p + i + 1, e - i - 1, line];
            set i = e + 1;
        } elif[c >= 48 && c <= 57] {
            mut e = i;
            limit[e < n && ((util::ld8[p + e] >= 48 && util::ld8[p + e] <= 57) || (util::ld8[p + e] >= 97 && util::ld8[p + e] <= 122)
                || (util::ld8[p + e] >= 65 && util::ld8[p + e] <= 90))][e += 1] {};
            add_tok[T_NUM, p + i, e - i, line];
            set i = e;
        } elif[word_char[c] && !(c == 45 && i + 1 < n && util::ld8[p + i + 1] == 32)
            && !(c == 42 && i + 1 < n && util::ld8[p + i + 1] == 32 && i > 0 && util::ld8[p + i - 1] == 32)
            && !(c == 47 && i + 1 < n && util::ld8[p + i + 1] == 32)] {
            mut e = i;
            limit[e < n && word_char[util::ld8[p + e]]][e += 1] {};
            add_tok[T_WORD, p + i, e - i, line];
            set i = e;
        } else {
            // two-character operators
            mut k: i64 = 1;
            if[i + 1 < n] {
                expr d = util::ld8[p + i + 1];
                if[(c == 60 && d == 60) || (c == 62 && d == 62) || (c == 60 && d == 61) || (c == 62 && d == 61)
                    || (c == 61 && d == 61) || (c == 33 && d == 61) || (c == 38 && d == 38) || (c == 124 && d == 124)
                    || (d == 61 && (c == 43 || c == 45 || c == 42 || c == 47 || c == 38 || c == 124))] {
                    set k = 2;
                };
            };
            add_tok[T_PUNCT, p + i, k, line];
            set i += k;
        };
    };
    add_tok[T_END, p + n, 0, line];
}

func cur[] return[str] {
    return tok[tp].text;
}

func kind[] return[i64] {
    return tok[tp].kind;
}

func is[s: str] return[bool] {
    return kind[] != T_END && util::seq[cur[], s];
}

func next[] return[str] {
    expr t = cur[];
    if[kind[] != T_END] {
        set tp += 1;
    };
    return t;
}

func fail[msg: str] {
    util::die2[
        "K031",
        util::cat3["linker script ", spath, util::cat3[":", util::num_str[tok[tp].line], util::cat[": ", msg]]],
        util::cat3["at '", cur[], "'"],
    ];
}

func expect[s: str] {
    if[!is[s]] {
        fail[util::cat3["expected '", s, "'"]];
    };
    set tp += 1;
}

func accept[s: str] return[bool] {
    if[is[s]] {
        set tp += 1;
        return true;
    };
    return false;
}

// skip a balanced ( ... )
func skip_parens[] {
    expect["("];
    mut d: i64 = 1;
    limit[d > 0 && kind[] != T_END] {
        if[is["("]] {
            set d += 1;
        } elif[is[")"]] {
            set d -= 1;
        };
        set tp += 1;
    };
}

// ── expressions ─────────────────────────────────────────────────────────

const E_NUM: i64  = 1;
const E_SYM: i64  = 2;
const E_DOT: i64  = 3;
const E_BIN: i64  = 4;
const E_NEG: i64  = 5;
const E_NOT: i64  = 6;
const E_INV: i64  = 7;
const E_CALL: i64 = 8;

store Node {
    mut kind: i64;
    mut nv:   i64;
    mut name: str;
    mut a:    i64;
    mut b:    i64;
}

mut nodes = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Node) as i64];

func node[i: i64] return[ptr[Node]] {
    @unsafe { return bitcast[nodes.at + i * nodes.esz, ptr[Node]]; };
}

func mk[k: i64, nv: i64, name: str, a: i64, b: i64] return[i64] {
    expr i     = util::tab_add[addr[nodes]];
    expr p     = node[i];
    set p.kind = k;
    set p.nv   = nv;
    set p.name = util::sview[util::str_addr[name], util::slen[name]];
    set p.a    = a;
    set p.b    = b;
    return i;
}

func number[t: str] return[i64] {
    mut n        = util::slen[t];
    mut mul: i64 = 1;
    expr last    = t[n - 1];
    if[last == 75 || last == 107] {
        set mul = 1024;
        set n -= 1;
    } elif[last == 77 || last == 109] {
        set mul = 1048576;
        set n -= 1;
    };
    expr v = util::parse_num[util::sview[util::str_addr[t], n]];
    if[v < 0] {
        fail[util::cat["bad number ", t]];
    };
    return v * mul;
}

func prec[o: str] return[i64] {
    if[util::seq[o, "*"] || util::seq[o, "/"] || util::seq[o, "%"]] {
        return 10;
    };
    if[util::seq[o, "+"] || util::seq[o, "-"]] {
        return 9;
    };
    if[util::seq[o, "<<"] || util::seq[o, ">>"]] {
        return 8;
    };
    if[util::seq[o, "<"] || util::seq[o, "<="] || util::seq[o, ">"] || util::seq[o, ">="]] {
        return 7;
    };
    if[util::seq[o, "=="] || util::seq[o, "!="]] {
        return 6;
    };
    if[util::seq[o, "&"]] {
        return 5;
    };
    if[util::seq[o, "|"]] {
        return 4;
    };
    if[util::seq[o, "&&"]] {
        return 3;
    };
    if[util::seq[o, "||"]] {
        return 2;
    };
    return 0;
}

func parse_expr[] return[i64] {
    return parse_bin[1];
}

func parse_bin[minp: i64] return[i64] {
    mut l = parse_unary[];
    limit {
        if[kind[] != T_PUNCT && !(kind[] == T_WORD && (is["*"] || is["/"] || is["-"]))] {
            break;
        };
        expr o = cur[];
        expr p = prec[o];
        if[p < minp || p == 0] {
            break;
        };
        set tp += 1;
        expr r = parse_bin[p + 1];
        set l  = mk[E_BIN, 0, o, l, r];
    };
    return l;
}

func parse_unary[] return[i64] {
    if[accept["-"]] {
        return mk[E_NEG, 0, "", parse_unary[], 0];
    };
    if[accept["~"]] {
        return mk[E_INV, 0, "", parse_unary[], 0];
    };
    if[accept["!"]] {
        return mk[E_NOT, 0, "", parse_unary[], 0];
    };
    if[accept["("]] {
        expr e = parse_expr[];
        expect[")"];
        return e;
    };
    if[kind[] == T_NUM] {
        return mk[E_NUM, number[next[]], "", 0, 0];
    };
    if[kind[] == T_WORD] {
        expr w = next[];
        if[util::seq[w, "."]] {
            return mk[E_DOT, 0, "", 0, 0];
        };
        if[util::starts[w, "-"] && util::slen[w] > 1] {
            return mk[
                E_NEG,
                0,
                "",
                mk[E_NUM, number[util::sview[util::str_addr[w] + 1, util::slen[w] - 1]], "", 0, 0],
                0,
            ];
        };
        if[is["("]] {
            set tp += 1;
            mut a: i64 = 0 - 1;
            mut b: i64 = 0 - 1;
            if[util::seq[w, "ADDR"] || util::seq[w, "SIZEOF"] || util::seq[w, "LOADADDR"] || util::seq[w, "ORIGIN"]
                || util::seq[w, "LENGTH"] || util::seq[w, "DEFINED"] || util::seq[w, "ALIGNOF"]] {
                expr arg = next[];
                expect[")"];
                return mk[E_CALL, 0, w, mk[E_SYM, 0, arg, 0, 0], 0 - 1];
            };
            set a = parse_expr[];
            if[accept[","]] {
                set b = parse_expr[];
            };
            expect[")"];
            return mk[E_CALL, 0, w, a, b];
        };
        return mk[E_SYM, 0, w, 0, 0];
    };
    fail["expected an expression"];
    return 0;
}

// ── memory regions ──────────────────────────────────────────────────────

store Region {
    mut name:   str;
    mut origin: i64;
    mut len:    i64;
    mut cursor: i64;
}

mut regions = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Region) as i64];

func region[i: i64] return[ptr[Region]] {
    @unsafe { return bitcast[regions.at + i * regions.esz, ptr[Region]]; };
}

func find_region[n: str] return[i64] {
    over[i = 0 until regions.n] {
        if[util::seq[region[i].name, n]] {
            return i;
        };
    };
    fail[util::cat["unknown memory region ", n]];
    return 0 - 1;
}

func parse_memory[] {
    expect["{"];
    limit[!is["}"] && kind[] != T_END] {
        expr nm = next[];
        if[is["("]] {
            skip_parens[];
        };
        expect[":"];
        mut org: i64 = 0;
        mut len: i64 = 0;
        limit {
            expr k = next[];
            expect["="];
            expr v = evx[parse_expr[], 0];
            if[util::seq[k, "ORIGIN"] || util::seq[k, "org"] || util::seq[k, "o"]] {
                set org = v;
            } else {
                set len = v;
            };
            if[!accept[","]] {
                break;
            };
        };
        expr r        = util::tab_add[addr[regions]];
        expr rp       = region[r];
        set rp.name   = util::sview[util::str_addr[nm], util::slen[nm]];
        set rp.origin = org;
        set rp.len    = len;
        set rp.cursor = org;
    };
    expect["}"];
}

// ── statements ──────────────────────────────────────────────────────────

const S_ASSIGN: i64  = 1;
const S_OUTSEC: i64  = 2;
const S_DISCARD: i64 = 3;

const I_PATTERN: i64 = 1;
const I_ASSIGN: i64  = 2;

store Stmt {
    mut kind:    i64;
    mut name:    str;
    mut ex:      i64; // assignment value
    mut provide: i64;
    mut addr_ex: i64; // output section address, -1
    mut at_ex:   i64; // AT(lma), -1
    mut region:  i64;
    mut lregion: i64;
    mut noload:  i64;
    mut item0:   i64;
    mut nitems:  i64;
    mut osec:    i64;
}

store Item {
    mut kind:    i64;
    mut filepat: str;
    mut pat0:    i64;
    mut npat:    i64;
    mut keep:    i64;
    mut name:    str; // assignment
    mut ex:      i64;
    mut provide: i64;
}

mut stmts = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Stmt) as i64];
mut items = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Item) as i64];
mut pats  = util::Tab[at = 0, n = 0, cap = 0, esz = 16];

func stmt[i: i64] return[ptr[Stmt]] {
    @unsafe { return bitcast[stmts.at + i * stmts.esz, ptr[Stmt]]; };
}

func item[i: i64] return[ptr[Item]] {
    @unsafe { return bitcast[items.at + i * items.esz, ptr[Item]]; };
}

func pat[i: i64] return[str] {
    expr a = util::tab_addr[addr[pats], i];
    return util::sview[util::ld64[a], util::ld64[a + 8]];
}

func add_pat[s: str] {
    expr i = util::tab_add[addr[pats]];
    expr a = util::tab_addr[addr[pats], i];
    util::st64[a, util::str_addr[s]];
    util::st64[a + 8, util::slen[s]];
}

func new_stmt[k: i64, name: str] return[i64] {
    expr i        = util::tab_add[addr[stmts]];
    expr s        = stmt[i];
    set s.kind    = k;
    set s.name    = util::sview[util::str_addr[name], util::slen[name]];
    set s.addr_ex = 0 - 1;
    set s.at_ex   = 0 - 1;
    set s.region  = 0 - 1;
    set s.lregion = 0 - 1;
    set s.osec    = 0 - 1;
    return i;
}

// sym = expr;  sym += expr;  . = expr;  (the name already read)
func parse_assign_rhs[name: str] return[i64] {
    if[accept["+="]] {
        expr e = mk[E_BIN, 0, "+", mk[E_SYM, 0, name, 0, 0], parse_expr[]];
        return e;
    };
    if[accept["-="]] {
        return mk[E_BIN, 0, "-", mk[E_SYM, 0, name, 0, 0], parse_expr[]];
    };
    expect["="];
    return parse_expr[];
}

func parse_items[s: i64] {
    expect["{"];
    set stmt[s].item0 = items.n;
    limit[!is["}"] && kind[] != T_END] {
        if[accept[";"]] {
            continue;
        };
        if[is["PROVIDE"] || is["PROVIDE_HIDDEN"]] {
            set tp += 1;
            expect["("];
            expr nm = next[];
            expr e  = parse_assign_rhs[nm];
            expect[")"];
            expr it              = util::tab_add[addr[items]];
            set item[it].kind    = I_ASSIGN;
            set item[it].name    = util::sview[util::str_addr[nm], util::slen[nm]];
            set item[it].ex      = e;
            set item[it].provide = 1;
            accept[";"];
            continue;
        };
        expr t1 = tok[tp + 1].text;
        if[kind[] == T_WORD && (util::seq[t1, "="] || util::seq[t1, "+="] || util::seq[t1, "-="])] {
            expr nm           = next[];
            expr e            = parse_assign_rhs[nm];
            expr it           = util::tab_add[addr[items]];
            set item[it].kind = I_ASSIGN;
            set item[it].name = util::sview[util::str_addr[nm], util::slen[nm]];
            set item[it].ex   = e;
            accept[";"];
            continue;
        };
        if[is["FILL"] || is["BYTE"] || is["SHORT"] || is["LONG"] || is["QUAD"] || is["SQUAD"]] {
            fail["data commands are not supported"];
        };
        parse_pattern[0];
    };
    expect["}"];
    set stmt[s].nitems = items.n - stmt[s].item0;
}

// file(section patterns), possibly inside KEEP(...) / SORT(...)
func parse_pattern[keep: i64] {
    if[is["KEEP"]] {
        set tp += 1;
        expect["("];
        parse_pattern[1];
        expect[")"];
        return;
    };
    mut filepat = next[];
    if[util::starts[filepat, "SORT"] && is["("]] {
        // SORT(*)(...) / SORT_BY_NAME(...): the order is input order here
        set tp += 1;
        set filepat = next[];
        expect[")"];
    };
    expr it              = util::tab_add[addr[items]];
    set item[it].kind    = I_PATTERN;
    set item[it].filepat = util::sview[util::str_addr[filepat], util::slen[filepat]];
    set item[it].keep    = keep;
    set item[it].pat0    = pats.n;
    if[accept["("]] {
        limit[!is[")"] && kind[] != T_END] {
            if[is["SORT"] || is["SORT_BY_NAME"] || is["SORT_BY_ALIGNMENT"] || is["EXCLUDE_FILE"]] {
                if[is["EXCLUDE_FILE"]] {
                    fail["EXCLUDE_FILE is not supported"];
                };
                set tp += 1;
                expect["("];
                limit[!is[")"] && kind[] != T_END] {
                    add_pat[next[]];
                };
                expect[")"];
            } else {
                add_pat[next[]];
            };
        };
        expect[")"];
    } else {
        add_pat["*"];
    };
    set item[it].npat = pats.n - item[it].pat0;
}

func parse_sections[] {
    expect["{"];
    limit[!is["}"] && kind[] != T_END] {
        if[accept[";"]] {
            continue;
        };
        if[is["PROVIDE"] || is["PROVIDE_HIDDEN"]] {
            set tp += 1;
            expect["("];
            expr nm             = next[];
            expr s              = new_stmt[S_ASSIGN, nm];
            set stmt[s].ex      = parse_assign_rhs[nm];
            set stmt[s].provide = 1;
            expect[")"];
            accept[";"];
            continue;
        };
        expr name = next[];
        if[is["="] || is["+="] || is["-="]] {
            expr s         = new_stmt[S_ASSIGN, name];
            set stmt[s].ex = parse_assign_rhs[name];
            accept[";"];
            continue;
        };
        if[util::seq[name, "/DISCARD/"]] {
            expr s = new_stmt[S_DISCARD, name];
            expect[":"];
            parse_items[s];
            continue;
        };
        expr s = new_stmt[S_OUTSEC, name];
        // [addr] [(NOLOAD)] :
        limit[!is[":"] && kind[] != T_END] {
            if[is["("] && (util::seq[tok[tp + 1].text, "NOLOAD"] || util::seq[tok[tp + 1].text, "COPY"]
                || util::seq[tok[tp + 1].text, "INFO"] || util::seq[tok[tp + 1].text, "OVERLAY"])] {
                if[util::seq[tok[tp + 1].text, "NOLOAD"]] {
                    set stmt[s].noload = 1;
                };
                skip_parens[];
            } else {
                set stmt[s].addr_ex = parse_expr[];
            };
        };
        expect[":"];
        limit[!is["{"] && kind[] != T_END] {
            if[accept["AT"]] {
                expect["("];
                set stmt[s].at_ex = parse_expr[];
                expect[")"];
            } elif[is["ALIGN"] || is["SUBALIGN"]] {
                set tp += 1;
                skip_parens[];
            } else {
                fail["unexpected token before the section's '{'"];
            };
        };
        parse_items[s];
        // > region  AT> region  =fill  :phdr
        limit {
            if[accept[">"]] {
                set stmt[s].region = find_region[next[]];
            } elif[is["AT"] && util::seq[tok[tp + 1].text, ">"]] {
                set tp += 2;
                set stmt[s].lregion = find_region[next[]];
            } elif[is[":"] && kind[] != T_END] {
                set tp += 2;
            } else {
                break;
            };
        };
        accept[";"];
    };
    expect["}"];
}

func load[path: str] {
    set spath  = util::sview[util::str_addr[path], util::slen[path]];
    mut n: i64 = 0;
    mut p: i64 = 0;
    match file::open[path, consts::O_RDONLY] {
        Err[e] => { util::die["K030", util::cat["cannot open linker script ", path]]; },
        Ok[fd] => {
            match stat::fd_metadata[fd] {
                Ok[m] => { set n = m.len; },
                Err[e] => {},
            };
            if[n > 0] {
                set p = mapping::map_file[fd, 0, n, consts::PROT_READ, false];
            };
            file::close[fd];
        },
    };
    lex[p, n];
    limit[kind[] != T_END] {
        if[accept[";"]] {
            continue;
        };
        if[accept["ENTRY"]] {
            expect["("];
            expr e = next[];
            expect[")"];
            if[db::entry_given == 0] {
                set db::entry_name = util::sview[util::str_addr[e], util::slen[e]];
            };
        } elif[is["OUTPUT_FORMAT"] || is["OUTPUT_ARCH"] || is["SEARCH_DIR"] || is["TARGET"] || is["STARTUP"]] {
            set tp += 1;
            skip_parens[];
        } elif[accept["MEMORY"]] {
            parse_memory[];
        } elif[accept["SECTIONS"]] {
            parse_sections[];
        } elif[is["PROVIDE"] || is["PROVIDE_HIDDEN"]] {
            set tp += 1;
            expect["("];
            expr nm             = next[];
            expr s              = new_stmt[S_ASSIGN, nm];
            set stmt[s].ex      = parse_assign_rhs[nm];
            set stmt[s].provide = 1;
            expect[")"];
        } elif[kind[] == T_WORD] {
            expr nm        = next[];
            expr s         = new_stmt[S_ASSIGN, nm];
            set stmt[s].ex = parse_assign_rhs[nm];
        } else {
            fail["unexpected token"];
        };
    };
}

// ── binning: input sections to the script's output sections ─────────────

mut rank = util::Tab[at = 0, n = 0, cap = 0, esz = 8];

// the name a file pattern sees: an archive member's own name
func match_name[fi: i64] return[str] {
    expr p = db::file[fi].path;
    expr n = util::slen[p];
    if[n > 0 && p[n - 1] == 41] {
        mut k = n - 1;
        limit[k > 0 && p[k] != 40][k -= 1] {};
        return util::sview[util::str_addr[p] + k + 1, n - k - 2];
    };
    mut k = n;
    limit[k > 0 && p[k - 1] != 47][k -= 1] {};
    return util::sview[util::str_addr[p] + k, n - k];
}

func sec_matches[it: i64, s: i64] return[bool] {
    expr ip = item[it];
    expr sp = db::sec[s];
    if[!util::glob[ip.filepat, match_name[sp.file]] && !util::seq[ip.filepat, "*"]] {
        return false;
    };
    expr internal = db::file[sp.file].internal == 1;
    over[k = 0 until ip.npat] {
        expr pt = pat[ip.pat0 + k];
        if[util::seq[pt, "COMMON"]] {
            if[internal && sp.kind == 8] {
                return true;
            };
        } elif[util::glob[pt, sp.name] && !(internal && sp.kind == 8 && !util::seq[pt, "*"])] {
            return true;
        };
    };
    return false;
}

func assign[] {
    set rank.n = 0;
    limit[rank.n < db::nsecs[]] {
        util::tab_add[addr[rank]];
    };
    over[i = 0 until stmts.n] {
        expr st = stmt[i];
        if[st.kind == S_OUTSEC] {
            expr o                  = layout::osec_new[st.name, 8, 0];
            set st.osec             = o;
            set db::osec[o].noload  = st.noload;
            set db::osec[o].region  = st.region;
            set db::osec[o].lregion = st.lregion;
        };
    };
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.live != 1 || sp.osec != 0 - 1] {
            continue;
        };
        mut done = false;
        over[i = 0 until stmts.n] {
            expr st = stmt[i];
            if[done || (st.kind != S_OUTSEC && st.kind != S_DISCARD)] {
                continue;
            };
            over[k = 0 until st.nitems] {
                expr it = st.item0 + k;
                if[!done && item[it].kind == I_PATTERN && sec_matches[it, s]] {
                    set done = true;
                    if[st.kind == S_DISCARD] {
                        set sp.live = 0;
                        set sp.osec = 0 - 2;
                    } else {
                        expr o      = st.osec;
                        expr osp    = db::osec[o];
                        set sp.osec = o;
                        util::st64[rank.at + s * 8, it];
                        set osp.flags = osp.flags | (sp.flags & 7);
                        if[sp.kind != 8] {
                            set osp.kind = sp.kind;
                        };
                        if[sp.align > osp.align] {
                            set osp.align = sp.align;
                        };
                    };
                };
            };
        };
    };
    over[i = 0 until stmts.n] {
        expr st = stmt[i];
        if[st.kind == S_OUTSEC] {
            expr osp = db::osec[st.osec];
            if[osp.flags == 0] {
                set osp.flags = 2; // an empty section the script places: allocated
            };
            if[st.noload == 1] {
                set osp.kind = 8;
            };
            set osp.cls = layout::class_of[osp.flags, osp.kind];
        };
    };
}

// ── evaluation and placement ────────────────────────────────────────────

func osec_by_name[n: str] return[i64] {
    expr o = layout::find_osec[n];
    if[o < 0] {
        fail[util::cat["no output section ", n]];
    };
    return o;
}

func evx[e: i64, dot: i64] return[i64] {
    expr p = node[e];
    expr k = p.kind;
    if[k == E_NUM] {
        return p.nv;
    };
    if[k == E_DOT] {
        return dot;
    };
    if[k == E_SYM] {
        expr g = db::glob_find[p.name];
        if[g < 0 || db::glob[g].defined == 0] {
            util::die["K032", util::cat3["linker script: undefined symbol ", p.name, " in an expression"]];
        };
        return db::glob_addr[g];
    };
    if[k == E_NEG] {
        return 0 - evx[p.a, dot];
    };
    if[k == E_INV] {
        return evx[p.a, dot] ^^ (0 - 1);
    };
    if[k == E_NOT] {
        if[evx[p.a, dot] == 0] {
            return 1;
        };
        return 0;
    };
    if[k == E_CALL] {
        expr f = p.name;
        if[util::seq[f, "ADDR"] || util::seq[f, "SIZEOF"] || util::seq[f, "LOADADDR"] || util::seq[f, "ALIGNOF"]] {
            expr o = osec_by_name[node[p.a].name];
            if[util::seq[f, "ADDR"]] {
                return db::osec[o].va;
            };
            if[util::seq[f, "SIZEOF"]] {
                return db::osec[o].sz;
            };
            if[util::seq[f, "ALIGNOF"]] {
                return db::osec[o].align;
            };
            return db::osec[o].lma;
        };
        if[util::seq[f, "ORIGIN"]] {
            return deref[region[find_region[node[p.a].name]]].origin;
        };
        if[util::seq[f, "LENGTH"]] {
            return deref[region[find_region[node[p.a].name]]].len;
        };
        if[util::seq[f, "DEFINED"]] {
            expr g = db::glob_find[node[p.a].name];
            if[g >= 0 && db::glob[g].defined == 1] {
                return 1;
            };
            return 0;
        };
        if[util::seq[f, "ALIGN"]] {
            if[p.b >= 0] {
                return util::align_up[evx[p.a, dot], evx[p.b, dot]];
            };
            return util::align_up[dot, evx[p.a, dot]];
        };
        if[util::seq[f, "MAX"] || util::seq[f, "MIN"]] {
            expr x = evx[p.a, dot];
            expr y = evx[p.b, dot];
            if[(x > y) == util::seq[f, "MAX"]] {
                return x;
            };
            return y;
        };
        if[util::seq[f, "ABSOLUTE"]] {
            return evx[p.a, dot];
        };
        util::die["K031", util::cat["linker script: unsupported function ", f]];
    };
    // binary
    expr o = p.name;
    expr x = evx[p.a, dot];
    expr y = evx[p.b, dot];
    if[util::seq[o, "+"]] { return x +% y; };
    if[util::seq[o, "-"]] { return x -% y; };
    if[util::seq[o, "*"]] { return x *% y; };
    if[util::seq[o, "/"]] {
        if[y == 0] { util::die["K031", "linker script: division by zero"]; };
        return x / y;
    };
    if[util::seq[o, "%"]] {
        if[y == 0] { util::die["K031", "linker script: division by zero"]; };
        return x % y;
    };
    if[util::seq[o, "<<"]] { return x << y; };
    if[util::seq[o, ">>"]] { return x >> y; };
    if[util::seq[o, "&"]] { return x & y; };
    if[util::seq[o, "|"]] { return x | y; };
    mut t = false;
    if[util::seq[o, "<"]] { set t = x < y; };
    if[util::seq[o, "<="]] { set t = x <= y; };
    if[util::seq[o, ">"]] { set t = x > y; };
    if[util::seq[o, ">="]] { set t = x >= y; };
    if[util::seq[o, "=="]] { set t = x == y; };
    if[util::seq[o, "!="]] { set t = x != y; };
    if[util::seq[o, "&&"]] { set t = x != 0 && y != 0; };
    if[util::seq[o, "||"]] { set t = x != 0 || y != 0; };
    if[t] {
        return 1;
    };
    return 0;
}

func define_sym[name: str, v: i64, provide: i64] {
    expr g0 = db::glob_find[name];
    if[provide == 1 && (g0 < 0 || db::glob[g0].defined == 1)] {
        return; // PROVIDE: only for a reference nothing else defines
    };
    expr g         = db::glob_get[name];
    expr gp        = db::glob[g];
    set gp.synth   = 1;
    set gp.defined = 1;
    set gp.va      = v;
}

func page_seg[o: i64, foff: noescape ptr[i64]] {
    expr osp = db::osec[o];
    if[osp.sz == 0 || osp.cls == layout::CLS_NONALLOC] {
        return;
    };
    expr va = osp.va;
    expr f0 = deref[foff];
    expr fo = f0 + ((va - f0) % db::page + db::page) % db::page;
    // a section on the last page of the previous segment, contiguous with it
    // in memory, load address and file, joins it: two segments sharing a
    // page would map over each other
    if[db::nsegs[] > 0] {
        expr pg   = db::seg[db::nsegs[] - 1];
        expr pend = pg.vaddr + pg.memsz;
        if[va >= pend && va < util::align_up[pend, db::page] && fo - pg.foff == va - pg.vaddr
            && osp.lma - pg.paddr == va - pg.vaddr
            && (pg.filesz == pg.memsz || osp.kind == 8)] {
            set pg.flags = pg.flags | layout::seg_flags[osp.cls];
            set pg.memsz = va + osp.sz - pg.vaddr;
            set osp.foff = fo;
            set osp.seg  = db::nsegs[] - 1;
            if[osp.kind != 8] {
                set pg.filesz   = pg.memsz;
                set deref[foff] = fo + osp.sz;
            } else {
                set deref[foff] = fo;
            };
            return;
        };
    };
    expr g       = layout::new_seg[layout::seg_flags[osp.cls], fo, va];
    expr gp      = db::seg[g];
    set gp.paddr = osp.lma;
    set gp.memsz = osp.sz;
    set osp.foff = fo;
    set osp.seg  = g;
    if[osp.kind != 8] {
        set gp.filesz   = osp.sz;
        set deref[foff] = fo + osp.sz;
    } else {
        set deref[foff] = fo;
    };
}

// place a linker-made section (veneers) in output section o after its last
// input pattern, before trailing assignments (as GNU ld places stubs)
func rank_last[s: i64, o: i64] {
    limit[rank.n < db::nsecs[]] {
        util::tab_add[addr[rank]];
    };
    over[i = 0 until stmts.n] {
        expr st = stmt[i];
        if[st.osec == o] {
            over[k = 0 until st.nitems] {
                if[item[st.item0 + k].kind == I_PATTERN] {
                    util::st64[rank.at + s * 8, st.item0 + k];
                };
            };
        };
    };
}

func place[] {
    mut dot: i64 = 0;
    // placement can run again (veneers): start over
    set db::segs.n = 0;
    over[r = 0 until regions.n] {
        set region[r].cursor = region[r].origin;
    };
    over[o = 0 until db::nosecs[]] {
        set db::osec[o].va = 0;
    };
    over[i = 0 until stmts.n] {
        expr st = stmt[i];
        if[st.kind == S_ASSIGN] {
            expr v = evx[st.ex, dot];
            if[util::seq[st.name, "."]] {
                set dot = v;
            } else {
                define_sym[st.name, v, st.provide];
            };
            continue;
        };
        if[st.kind != S_OUTSEC] {
            continue;
        };
        expr o    = st.osec;
        expr osp  = db::osec[o];
        mut start = dot;
        if[st.addr_ex >= 0] {
            set start = evx[st.addr_ex, dot];
        } elif[st.region >= 0] {
            set start = region[st.region].cursor;
        };
        // an explicit address is taken as it is (GNU ld); otherwise the
        // section starts aligned
        mut va = start;
        if[st.addr_ex < 0] {
            set va = util::align_up[start, osp.align];
        };
        mut c      = va;
        set osp.va = va;
        over[k = 0 until st.nitems] {
            expr it = st.item0 + k;
            expr ip = item[it];
            if[ip.kind == I_ASSIGN] {
                expr v = evx[ip.ex, c];
                if[util::seq[ip.name, "."]] {
                    if[v < c] {
                        fail[util::cat["'.' moves backwards in ", st.name]];
                    };
                    set c = v;
                } else {
                    define_sym[ip.name, v, ip.provide];
                };
                continue;
            };
            over[q = 0 until osp.nins] {
                expr s = db::ins_at[osp.ins + q];
                if[util::ld64[rank.at + s * 8] == it] {
                    expr sp    = db::sec[s];
                    set c      = util::align_up[c, sp.align];
                    set sp.off = c - va;
                    set c += sp.sz;
                };
            };
        };
        set osp.sz = c - va;
        mut lma    = va;
        if[st.at_ex >= 0] {
            set lma = evx[st.at_ex, c];
        } elif[st.lregion >= 0] {
            expr rp = region[st.lregion];
            set lma = util::align_up[rp.cursor, osp.align];
        };
        set osp.lma = lma;
        if[st.lregion >= 0 && osp.kind != 8] {
            set region[st.lregion].cursor = lma + osp.sz;
        };
        if[st.region >= 0] {
            expr rp       = region[st.region];
            set rp.cursor = va + osp.sz;
        };
        set dot = va + osp.sz;
    };
    // sections the script does not name, after the last one
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls == layout::CLS_NONALLOC || osp.va != 0 || script_owns[o]] {
            continue;
        };
        layout::place_plain[o];
        expr va     = util::align_up[dot, osp.align];
        set osp.va  = va;
        set osp.lma = va;
        set dot     = va + osp.sz;
    };
    // a PT_LOAD per allocated section; the ELF headers are not loaded
    mut foff = db::hdr_size;
    over[o = 0 until db::nosecs[]] {
        page_seg[o, addr[foff]];
    };
    set db::alloc_end = foff;
}

func script_owns[o: i64] return[bool] {
    over[i = 0 until stmts.n] {
        if[stmt[i].osec == o] {
            return true;
        };
    };
    return false;
}

// after the last placement: sections that overflow their memory regions
func define[] {
    over[i = 0 until stmts.n] {
        expr st = stmt[i];
        if[st.kind != S_OUTSEC || st.region < 0] {
            continue;
        };
        expr osp = db::osec[st.osec];
        expr rp  = region[st.region];
        expr e   = osp.va + osp.sz;
        if[rp.len > 0 && (osp.va < rp.origin || e > rp.origin + rp.len)] {
            util::error2[
                "K033",
                util::cat3["section ", st.name, util::cat[" overflows memory region ", rp.name]],
                util::cat3[
                    "it ends at ",
                    util::hex_str[e],
                    util::cat["; the region ends at ", util::hex_str[rp.origin + rp.len]],
                ],
            ];
        };
    };
}
