/*
 * std/text/regex — regular expressions for scripts: the subset of Python's
 * `re` that tools use, matched in time linear in the text.
 *
 *   use[std::text::regex];
 *   mut re = regex::compile["^const (\\w+): i64 *= *(-?\\d+);", regex::MULTILINE]?;
 *   mut m  = regex::captures_new[];
 *   mut at = 0;
 *   limit[re.search[s, at, m]] {
 *       io::print[re.group[s, m, 1], "\n"];   // each constant's name
 *       set at = m.next[];                     // past this match (at least one byte on)
 *   };
 *   re.deinit[]; m.deinit[];
 *
 * Syntax: literals and escapes (\. \\ \n \t \xHH ...), `.`, classes [a-z] [^...]
 * (with \w \d \s inside), \w \W \d \D \s \S, anchors ^ $ \b \B, groups (...)
 * (captured, numbered from 1, at most 9) and (?:...), alternation |, and the
 * quantifiers * + ? {m} {m,} {m,n}, each lazy with a trailing ?.
 * Flags: MULTILINE (^ and $ at every line), DOTALL (. matches a newline).
 *
 * Matches are the ones a backtracking matcher finds: the leftmost start, and
 * from it the first way in order of preference (the left alternative, the
 * greedy or lazy count). The pattern compiles to a small program
 * (regex/program). search runs it as an automaton over the text for the end
 * of the match, its reverse back from there for the start (regex/dfa), and
 * fills in the groups, when the pattern has any, inside the match only
 * (regex/capture).
 *
 * A regex holds the automaton's table, which a search adds to: threads each
 * need their own.
 */
mode[functional];

use[std::alloc::heap];
use[std::core::strings];
use[std::collections::text];
use[std::collections::vector];
use[std::text::regex::program];
use[std::text::regex::dfa];
use[std::text::regex::capture];

const MULTILINE: i64 = program::MULTILINE;
const DOTALL: i64    = program::DOTALL;

store[enum] RegexError {
    Syntax,
    TooComplex,
}

// the most instructions a pattern may take (x{m,n} copies x)
const MAX_PROG: i64 = 100000;

// the program of a pattern
// Searches of at most SHORT bytes are done by trial until the regex has seen
// WARM bytes: most patterns a script compiles never repay the automata.
const SHORT: i64 = 256;
const WARM: i64  = 4096;

store regex {
    mut prog:    vector::vector[i64];
    mut cls:     vector::vector[i64];
    mut flags:   i64;
    mut ngrp:    i64;
    mut pat:     str;                 // a copy
    mut seen:    i64;                 // bytes searched by trial
    mut made:    bool;                // the automata and back are there
    mut back:    vector::vector[i64]; // the reversed pattern's program
    mut ends:    dfa::dfa;            // finds where a match ends
    mut starts:  dfa::dfa;            // and from there where it starts
    mut tracing: capture::tracer;

    // the first match at or after byte `from` of s, into m: is there one?
    op search[self: regex, s: str, from: i64, m: captures] return[bool] {
        expr n = strings::len[s];
        if[from < 0 || from > n] {
            return false;
        };
        if[!self.made] {
            if[self.seen < WARM && n - from <= SHORT] {
                set self.seen += n - from + 1;
                return try_starts[self, s, from, m];
            };
            make_automata[self];
        };
        mut st = 0;
        mut e  = 0;
        @unsafe {
            expr text = bitcast[s.data, i64];
            set e     = dfa::find_end[self.ends, text, n, from];
            if[e < 0] {
                return false;
            };
            if[self.ends.retry != 0] {
                set st = dfa::find_start[self.starts, text, n, from, e];
            };
        };
        if[st < 0] {
            panic["regex: a match with no start"];
        };
        if[self.ngrp == 0] {
            dfa::fill[m.caps, program::NSLOT, 0 - 1];
            m.caps.put[0, st];
            m.caps.put[1, e];
            return true;
        };
        return match_span[self, s, st, e, m];
    }

    // does the whole of s match?
    op full[self: regex, s: str, m: captures] return[bool] {
        return match_span[self, s, 0, strings::len[s], m];
    }

    // group g of the last match of s ("" when it did not take part)
    op group[self: regex, s: str, m: captures, g: i64] return[str] {
        expr a = m.caps.get[2 * g];
        expr b = m.caps.get[2 * g + 1];
        if[a < 0 || b < a] {
            return "";
        };
        return s[a until b] as str;
    }

    op groups[self: regex] return[i64] {
        return self.ngrp;
    }

    op deinit[self: regex] {
        self.prog.deinit[];
        self.back.deinit[];
        self.cls.deinit[];
        self.ends.deinit[];
        self.starts.deinit[];
        self.tracing.deinit[];
        text::free[self.pat];
    }
}

// the capture positions of a match (captures_new): m.start[g] / m.end[g], -1 when group g
// did not take part
store captures {
    mut caps: vector::vector[i64];

    op start[self: captures, g: i64] return[i64] {
        return self.caps.get[2 * g];
    }

    op end[self: captures, g: i64] return[i64] {
        return self.caps.get[2 * g + 1];
    }

    // where to search next: the end of this match, one byte on if it was empty
    op next[self: captures] return[i64] {
        if[self.caps.get[1] == self.caps.get[0]] {
            return self.caps.get[1] + 1;
        };
        return self.caps.get[1];
    }

    op deinit[self: captures] {
        self.caps.deinit[];
    }
}

func captures_new[] return[captures] {
    mut v = vector::vector_new[i64][heap::default_allocator[]];
    over[k = 0 until program::NSLOT] {
        v.push[0 - 1];
    };
    return captures[caps = v];
}

// the automata, and the reversed program they need
func make_automata[re: regex] {
    mut p         = parser_of[re.pat, re.cls];
    set re.back   = assemble[p, true];
    set re.cls    = p.cls;
    set re.ends   = dfa::dfa_new[re.prog, re.cls, re.flags, true];
    set re.starts = dfa::dfa_new[re.back, re.cls, re.flags, false];
    set re.made   = true;
}

// search by trying one start after another
func try_starts[re: regex, s: str, from: i64, m: captures] return[bool] {
    expr n = strings::len[s];
    dfa::fill[m.caps, program::NSLOT, 0 - 1];
    capture::clear[re.tracing, re.prog, n - from];
    // ^... without MULTILINE matches at the start of the text or not at all
    mut last = n;
    if[re.prog.get[0] == program::OP_BOL && (re.flags & MULTILINE) == 0] {
        set last = 0;
    };
    over[st = from to last] {
        expr e = capture::trace[re.tracing, re.prog, re.cls, re.flags, s, from, st, n, false, m.caps];
        if[e >= 0] {
            m.caps.put[0, st];
            m.caps.put[1, e];
            return true;
        };
    };
    return false;
}

// m for the match of s from st to e; false if the pattern does not match there
func match_span[re: regex, s: str, st: i64, e: i64, m: captures] return[bool] {
    dfa::fill[m.caps, program::NSLOT, 0 - 1];
    capture::clear[re.tracing, re.prog, e - st];
    if[capture::trace[re.tracing, re.prog, re.cls, re.flags, s, st, st, e, true, m.caps] < 0] {
        return false;
    };
    m.caps.put[0, st];
    m.caps.put[1, e];
    return true;
}

// ---- compiling ----------------------------------------------------------

// the compiler's state: the pattern and where it is
store parser {
    mut pat:  str;
    mut at:   i64;
    mut ngrp: i64;
    mut cls:  vector::vector[i64];
    mut bad:  bool;
    mut big:  bool; // more than MAX_PROG instructions
    mut rev:  bool; // compile the pattern read backwards (no groups)
}

func frag_new[] return[vector::vector[i64]] {
    return vector::vector_new[i64][heap::default_allocator[]];
}

func emit[f: vector::vector[i64], code: i64, x: i64, y: i64] {
    dfa::add[f, code];
    dfa::add[f, x];
    dfa::add[f, y];
}

// append fragment b's instructions to a, and free b
func append[a: vector::vector[i64], b: vector::vector[i64]] {
    over[i = 0 until b.count[]] {
        dfa::add[a, b.get[i]];
    };
    b.deinit[];
}

func ninstr[f: vector::vector[i64]] return[i64] {
    return f.count[] / 3;
}

func peek[p: parser] return[i64] {
    if[p.at >= strings::len[p.pat]] {
        return 0 - 1;
    };
    return p.pat[p.at] as i64;
}

// a new class (all bits clear): its index
func class_new[p: parser] return[i64] {
    expr k = p.cls.count[] / 4;
    over[i = 0 until 4] {
        p.cls.push[0];
    };
    return k;
}

func class_set[p: parser, k: i64, c: i64] {
    expr w = k * 4 + (c >> 6);
    p.cls.put[w, p.cls.get[w] | (1 << (c & 63))];
}

// \d \w \s (upper case: the complement) into class k
func class_escape[p: parser, k: i64, e: i64] return[bool] {
    expr lo = e | 32;
    if[lo != 100 && lo != 119 && lo != 115] {
        return false;
    };
    over[c = 0 until 256] {
        expr b  = c as u8;
        mut has = false;
        if[lo == 100] {
            set has = strings::is_digit[b];
        } elif[lo == 119] {
            set has = program::is_word[c];
        } else {
            set has = c == 32 || (c >= 9 && c <= 13);
        };
        if[has != (e != lo)] {
            class_set[p, k, c];
        };
    };
    return true;
}

// \xHH at the parser (past the x): its byte, or -1 when two hex digits do not follow
func hex_escape[p: parser] return[i64] {
    if[p.at + 2 > strings::len[p.pat]] {
        return 0 - 1;
    };
    expr a = hex_digit[p.pat[p.at]];
    expr b = hex_digit[p.pat[p.at + 1]];
    if[a < 0 || b < 0] {
        return 0 - 1;
    };
    set p.at += 2;
    return a * 16 + b;
}

func hex_digit[c: u8] return[i64] {
    if[strings::is_digit[c]] {
        return (c as i64) - 48;
    };
    expr l = strings::to_lower[c] as i64;
    if[l >= 97 && l <= 102] {
        return l - 87;
    };
    return 0 - 1;
}

// the byte an escape stands for (\n \t \r \f \v \0, else itself)
func escape_byte[e: i64] return[i64] {
    if[e == 110] { return 10; };
    if[e == 116] { return 9; };
    if[e == 114] { return 13; };
    if[e == 102] { return 12; };
    if[e == 118] { return 11; };
    if[e == 48] { return 0; };
    return e;
}

// [...] after its '[': the class's index
func parse_class[p: parser] return[i64] {
    expr k  = class_new[p];
    mut neg = false;
    if[peek[p] == 94] {
        set neg = true;
        set p.at += 1;
    };
    mut first = true;
    limit[peek[p] >= 0 && (peek[p] != 93 || first)] {
        set first = false;
        mut c     = peek[p];
        set p.at += 1;
        if[c == 92] {
            expr e = peek[p];
            set p.at += 1;
            if[class_escape[p, k, e]] {
                continue;
            };
            if[e == 120] {
                set c = hex_escape[p];
                if[c < 0] {
                    set p.bad = true;
                    return k;
                };
            } else {
                set c = escape_byte[e];
            };
        };
        // a range c-d (a '-' last, or before ']', is itself)
        if[peek[p] == 45 && p.at + 1 < strings::len[p.pat] && (p.pat[p.at + 1] as i64) != 93] {
            set p.at += 1;
            mut d = peek[p];
            set p.at += 1;
            if[d == 92] {
                set d = escape_byte[peek[p]];
                set p.at += 1;
            };
            over[x = c to d] {
                class_set[p, k, x];
            };
        } else {
            class_set[p, k, c];
        };
    };
    if[peek[p] != 93] {
        set p.bad = true;
        return k;
    };
    set p.at += 1;
    if[neg] {
        over[w = 0 until 4] {
            p.cls.put[k * 4 + w, ~p.cls.get[k * 4 + w]];
        };
    };
    return k;
}

// one atom: a fragment
func parse_atom[p: parser] return[vector::vector[i64]] {
    mut f  = frag_new[];
    expr c = peek[p];
    set p.at += 1;
    if[c == 40] {
        // (...) or (?:...)
        mut cap = true;
        if[peek[p] == 63 && p.at + 1 < strings::len[p.pat] && (p.pat[p.at + 1] as i64) == 58] {
            set cap = false;
            set p.at += 2;
        };
        mut g = 0;
        if[cap] {
            set p.ngrp += 1;
            set g = p.ngrp;
            if[g > 9] {
                set p.bad = true;
            };
            if[!p.rev] {
                emit[f, program::OP_SAVE, 2 * g, 0];
            };
        };
        append[f, parse_alt[p]];
        if[peek[p] != 41] {
            set p.bad = true;
        };
        set p.at += 1;
        if[cap && !p.rev] {
            emit[f, program::OP_SAVE, 2 * g + 1, 0];
        };
    } elif[c == 91] {
        emit[f, program::OP_CLASS, parse_class[p], 0];
    } elif[c == 46] {
        emit[f, program::OP_ANY, 0, 0];
    } elif[c == 94 || c == 36] {
        // read backwards, ^ and $ change places
        if[(c == 94) != p.rev] {
            emit[f, program::OP_BOL, 0, 0];
        } else {
            emit[f, program::OP_EOL, 0, 0];
        };
    } elif[c == 92] {
        expr e = peek[p];
        set p.at += 1;
        if[e == 98] {
            emit[f, program::OP_WORDB, 0, 0];
        } elif[e == 66] {
            emit[f, program::OP_NWORD, 0, 0];
        } else {
            expr k = class_new[p];
            if[class_escape[p, k, e]] {
                emit[f, program::OP_CLASS, k, 0];
            } elif[e == 120] {
                expr x = hex_escape[p];
                if[x < 0] {
                    set p.bad = true;
                };
                emit[f, program::OP_CHAR, x, 0];
            } else {
                emit[f, program::OP_CHAR, escape_byte[e], 0];
            };
        };
    } else {
        emit[f, program::OP_CHAR, c, 0];
    };
    return f;
}

// a copy of fragment f
func frag_copy[f: vector::vector[i64]] return[vector::vector[i64]] {
    mut g = frag_new[];
    over[i = 0 until f.count[]] {
        dfa::add[g, f.get[i]];
    };
    return g;
}

// up to k of e, each one only after the one before: (e(e)?)? (greedy unless
// lazy). Leaving goes to the end at once, so fewer rounds are tried before
// more of them (or after, when greedy)
func up_to[e: vector::vector[i64], k: i64, lazy: bool] return[vector::vector[i64]] {
    mut f  = frag_new[];
    expr n = ninstr[e] + 1;
    over[i = 0 until k] {
        if[lazy] {
            emit[f, program::OP_SPLIT, (k - i) * n, 1];
        } else {
            emit[f, program::OP_SPLIT, 1, (k - i) * n];
        };
        append[f, frag_copy[e]];
    };
    return f;
}

// e*: the loop enters e again from its end, not through the first split, so a
// round that matched nothing may stop there ((|a)* matches "" at "a")
func star_of[e: vector::vector[i64], lazy: bool] return[vector::vector[i64]] {
    mut f  = frag_new[];
    expr n = ninstr[e];
    if[lazy] {
        emit[f, program::OP_SPLIT, n + 2, 1];
    } else {
        emit[f, program::OP_SPLIT, 1, n + 2];
    };
    append[f, e];
    if[lazy] {
        emit[f, program::OP_SPLIT, 1, 0 - n];
    } else {
        emit[f, program::OP_SPLIT, 0 - n, 1];
    };
    return f;
}

// a number at the parser, or -1
func parse_num[p: parser] return[i64] {
    mut v = 0 - 1;
    limit[peek[p] >= 48 && peek[p] <= 57] {
        if[v < 0] {
            set v = 0;
        };
        if[v <= MAX_PROG] {
            set v = v * 10 + (peek[p] - 48);
        };
        set p.at += 1;
    };
    return v;
}

// an atom and its quantifiers
func parse_repeat[p: parser] return[vector::vector[i64]] {
    mut e = parse_atom[p];
    limit {
        expr c = peek[p];
        if[c != 42 && c != 43 && c != 63 && c != 123] {
            return e;
        };
        mut lo    = 0;
        mut hi    = 0 - 1; // -1: unbounded
        expr back = p.at;
        set p.at += 1;
        if[c == 43] {
            set lo = 1;
        } elif[c == 63] {
            set hi = 1;
        } elif[c == 123] {
            set lo = parse_num[p];
            if[lo < 0] {
                // not a quantifier: a literal '{'
                set p.at = back;
                return e;
            };
            set hi = lo;
            if[peek[p] == 44] {
                set p.at += 1;
                set hi = parse_num[p];
            };
            if[peek[p] != 125] {
                set p.bad = true;
                return e;
            };
            set p.at += 1;
        };
        mut lazy = false;
        if[peek[p] == 63] {
            set lazy = true;
            set p.at += 1;
        };
        if[(lo + 1) * (ninstr[e] + 1) > MAX_PROG || (hi + 1) * (ninstr[e] + 1) > MAX_PROG] {
            set p.bad = true;
            set p.big = true;
            return e;
        };
        // lo copies, then (hi - lo) optional ones, or a star
        mut f = frag_new[];
        over[i = 0 until lo] {
            append[f, frag_copy[e]];
        };
        if[hi < 0] {
            append[f, star_of[frag_copy[e], lazy]];
        } else {
            append[f, up_to[e, hi - lo, lazy]];
        };
        e.deinit[];
        set e = f;
    };
    return e;
}

// a sequence, up to '|', ')' or the end
func parse_seq[p: parser] return[vector::vector[i64]] {
    mut f = frag_new[];
    limit[peek[p] >= 0 && peek[p] != 124 && peek[p] != 41 && !p.bad] {
        mut e = parse_repeat[p];
        if[p.rev] {
            append[e, f];
            set f = e;
        } else {
            append[f, e];
        };
    };
    return f;
}

// alternatives a|b|...
func parse_alt[p: parser] return[vector::vector[i64]] {
    mut a = parse_seq[p];
    if[peek[p] != 124] {
        return a;
    };
    set p.at += 1;
    expr b = parse_alt[p];
    mut f  = frag_new[];
    emit[f, program::OP_SPLIT, 1, ninstr[a] + 2];
    expr nb = ninstr[b];
    append[f, a];
    emit[f, program::OP_JMP, nb + 1, 0];
    append[f, b];
    return f;
}

// the program of the parser's pattern, read backwards if rev
func assemble[p: parser, rev: bool] return[vector::vector[i64]] {
    set p.at   = 0;
    set p.ngrp = 0;
    set p.rev  = rev;
    mut f      = parse_alt[p];
    if[p.at < strings::len[p.pat]] {
        set p.bad = true;
    };
    if[ninstr[f] > MAX_PROG] {
        set p.bad = true;
        set p.big = true;
    };
    emit[f, program::OP_MATCH, 0, 0];
    return f;
}

// the program of pattern pat (flags: MULTILINE, DOTALL)
func compile[pat: str, flags: i64] return[regex!RegexError] {
    mut p = parser_of[pat, dfa::words[]];
    mut f = assemble[p, false];
    if[p.bad] {
        f.deinit[];
        p.cls.deinit[];
        if[p.big] {
            return Err[RegexError.TooComplex];
        };
        return Err[RegexError.Syntax];
    };
    mut copy = "";
    match text::join[[pat], ""] {
        Ok[t] => { set copy = t; },
        Err[e] => { panic["regex: out of memory"]; },
    };
    return Ok[regex[
        prog = f,
        cls = p.cls,
        flags = flags,
        ngrp = p.ngrp,
        pat = copy,
        seen = 0,
        made = false,
        back = dfa::words[],
        ends = dfa::blank[],
        starts = dfa::blank[],
        tracing = capture::tracer_new[],
    ]];
}

func parser_of[pat: str, cls: vector::vector[i64]] return[parser] {
    return parser[pat = pat, at = 0, ngrp = 0, cls = cls, bad = false, big = false, rev = false];
}
