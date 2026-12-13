/*
 * std/text/regex — regular expressions for scripts: the subset of Python's
 * `re` that tools use, matched by backtracking.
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
 * The pattern compiles to a small program (Pike's instruction set, relative
 * jumps); matching backtracks over it, trying the left of each split first.
 * Patterns that can loop on an empty match ((a*)*) are cut off by a step
 * limit and fail.
 */
mode[functional];

use[std::alloc::heap];
use[std::core::strings];
use[std::collections::vector];

const MULTILINE: i64 = 1;
const DOTALL: i64    = 2;

store[enum] RegexError {
    Syntax,
    TooComplex,
}

// instructions: 3 words each, [op, x, y]; jumps are relative, in instructions
const OP_CHAR: i64  = 1; // x: the byte
const OP_ANY: i64   = 2; // . (no newline unless DOTALL)
const OP_CLASS: i64 = 3; // x: the class's index (4 words of bits each)
const OP_BOL: i64   = 4;
const OP_EOL: i64   = 5;
const OP_WORDB: i64 = 6;
const OP_NWORD: i64 = 7;
const OP_SAVE: i64  = 8;  // x: the capture slot (2 per group)
const OP_SPLIT: i64 = 9;  // try pc + x, then pc + y
const OP_JMP: i64   = 10; // pc + x
const OP_MATCH: i64 = 11;

const NSLOT: i64 = 20; // group 0 and groups 1..9, start and end each

// the program of a pattern
store regex {
    mut prog:  vector::vector[i64];
    mut cls:   vector::vector[i64];
    mut flags: i64;
    mut ngrp:  i64;
    mut steps: i64;

    // the first match at or after byte `from` of s, into m: is there one?
    op search[self: regex, s: str, from: i64, m: captures] return[bool] {
        mut st = from;
        limit[st <= strings::len[s]][st += 1] {
            over[k = 0 until NSLOT] {
                m.caps.put[k, 0 - 1];
            };
            set self.steps = 0;
            expr e         = run[self, s, 0, st, m];
            if[e >= 0] {
                m.caps.put[0, st];
                m.caps.put[1, e];
                return true;
            };
        };
        return false;
    }

    // does the whole of s match?
    op full[self: regex, s: str, m: captures] return[bool] {
        over[k = 0 until NSLOT] {
            m.caps.put[k, 0 - 1];
        };
        set self.steps = 0;
        set self.flags = self.flags | 4; // MATCH only at the end
        expr e         = run[self, s, 0, 0, m];
        set self.flags = self.flags & (0 - 5);
        if[e == strings::len[s]] {
            m.caps.put[0, 0];
            m.caps.put[1, e];
            return true;
        };
        return false;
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
        self.cls.deinit[];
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
    over[k = 0 until NSLOT] {
        v.push[0 - 1];
    };
    return captures[caps = v];
}

// ---- matching -----------------------------------------------------------

func is_word[c: u8] return[bool] {
    return strings::is_alnum[c] || c == 95;
}

func in_class[re: regex, k: i64, c: u8] return[bool] {
    expr w = re.cls.get[k * 4 + ((c as i64) >> 6)];
    return ((w >> ((c as i64) & 63)) & 1) == 1;
}

// the end of a match of the program from pc at byte sp, or -1
func run[re: regex, s: str, pc0: i64, sp0: i64, m: captures] return[i64] {
    mut pc = pc0;
    mut sp = sp0;
    expr n = strings::len[s];
    limit {
        set re.steps += 1;
        if[re.steps > 50000000] {
            return 0 - 1;
        };
        expr o = re.prog.get[pc * 3];
        expr x = re.prog.get[pc * 3 + 1];
        if[o == OP_CHAR] {
            if[sp >= n || (s[sp] as i64) != x] {
                return 0 - 1;
            };
            set pc += 1;
            set sp += 1;
        } elif[o == OP_ANY] {
            if[sp >= n || (s[sp] == 10 && (re.flags & DOTALL) == 0)] {
                return 0 - 1;
            };
            set pc += 1;
            set sp += 1;
        } elif[o == OP_CLASS] {
            if[sp >= n || !in_class[re, x, s[sp]]] {
                return 0 - 1;
            };
            set pc += 1;
            set sp += 1;
        } elif[o == OP_BOL] {
            if[!(sp == 0 || ((re.flags & MULTILINE) != 0 && s[sp - 1] == 10))] {
                return 0 - 1;
            };
            set pc += 1;
        } elif[o == OP_EOL] {
            if[!(sp == n || ((re.flags & MULTILINE) != 0 && s[sp] == 10))] {
                return 0 - 1;
            };
            set pc += 1;
        } elif[o == OP_WORDB || o == OP_NWORD] {
            expr a  = sp > 0 && is_word[s[sp - 1]];
            expr b  = sp < n && is_word[s[sp]];
            expr at = a != b;
            if[(o == OP_WORDB) != at] {
                return 0 - 1;
            };
            set pc += 1;
        } elif[o == OP_SAVE] {
            expr old = m.caps.get[x];
            m.caps.put[x, sp];
            expr r = run[re, s, pc + 1, sp, m];
            if[r < 0] {
                m.caps.put[x, old];
            };
            return r;
        } elif[o == OP_SPLIT] {
            expr r = run[re, s, pc + x, sp, m];
            if[r >= 0] {
                return r;
            };
            set pc += re.prog.get[pc * 3 + 2];
        } elif[o == OP_JMP] {
            set pc += x;
        } else {
            // OP_MATCH (full[]: only at the end)
            if[(re.flags & 4) != 0 && sp != n] {
                return 0 - 1;
            };
            return sp;
        };
    };
    return 0 - 1;
}

// ---- compiling ----------------------------------------------------------

// the compiler's state: the pattern and where it is
store parser {
    mut pat:  str;
    mut at:   i64;
    mut ngrp: i64;
    mut cls:  vector::vector[i64];
    mut bad:  bool;
}

func frag_new[] return[vector::vector[i64]] {
    return vector::vector_new[i64][heap::default_allocator[]];
}

func emit[f: vector::vector[i64], code: i64, x: i64, y: i64] {
    f.push[code];
    f.push[x];
    f.push[y];
}

// append fragment b's instructions to a, and free b
func append[a: vector::vector[i64], b: vector::vector[i64]] {
    over[i = 0 until b.count[]] {
        a.push[b.get[i]];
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
            set has = is_word[b];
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
            emit[f, OP_SAVE, 2 * g, 0];
        };
        append[f, parse_alt[p]];
        if[peek[p] != 41] {
            set p.bad = true;
        };
        set p.at += 1;
        if[cap] {
            emit[f, OP_SAVE, 2 * g + 1, 0];
        };
    } elif[c == 91] {
        emit[f, OP_CLASS, parse_class[p], 0];
    } elif[c == 46] {
        emit[f, OP_ANY, 0, 0];
    } elif[c == 94] {
        emit[f, OP_BOL, 0, 0];
    } elif[c == 36] {
        emit[f, OP_EOL, 0, 0];
    } elif[c == 92] {
        expr e = peek[p];
        set p.at += 1;
        if[e == 98] {
            emit[f, OP_WORDB, 0, 0];
        } elif[e == 66] {
            emit[f, OP_NWORD, 0, 0];
        } else {
            expr k = class_new[p];
            if[class_escape[p, k, e]] {
                emit[f, OP_CLASS, k, 0];
            } elif[e == 120] {
                expr x = hex_escape[p];
                if[x < 0] {
                    set p.bad = true;
                };
                emit[f, OP_CHAR, x, 0];
            } else {
                emit[f, OP_CHAR, escape_byte[e], 0];
            };
        };
    } else {
        emit[f, OP_CHAR, c, 0];
    };
    return f;
}

// a copy of fragment f
func frag_copy[f: vector::vector[i64]] return[vector::vector[i64]] {
    mut g = frag_new[];
    over[i = 0 until f.count[]] {
        g.push[f.get[i]];
    };
    return g;
}

// e? (greedy unless lazy)
func opt_of[e: vector::vector[i64], lazy: bool] return[vector::vector[i64]] {
    mut f  = frag_new[];
    expr n = ninstr[e];
    if[lazy] {
        emit[f, OP_SPLIT, n + 1, 1];
    } else {
        emit[f, OP_SPLIT, 1, n + 1];
    };
    append[f, e];
    return f;
}

// e*
func star_of[e: vector::vector[i64], lazy: bool] return[vector::vector[i64]] {
    mut f  = frag_new[];
    expr n = ninstr[e];
    if[lazy] {
        emit[f, OP_SPLIT, n + 2, 1];
    } else {
        emit[f, OP_SPLIT, 1, n + 2];
    };
    append[f, e];
    emit[f, OP_JMP, 0 - (n + 1), 0];
    return f;
}

// a number at the parser, or -1
func parse_num[p: parser] return[i64] {
    mut v = 0 - 1;
    limit[peek[p] >= 48 && peek[p] <= 57] {
        if[v < 0] {
            set v = 0;
        };
        set v = v * 10 + (peek[p] - 48);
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
        // lo copies, then (hi - lo) optional ones, or a star
        mut f = frag_new[];
        over[i = 0 until lo] {
            append[f, frag_copy[e]];
        };
        if[hi < 0] {
            append[f, star_of[frag_copy[e], lazy]];
        } else {
            over[i = lo until hi] {
                append[f, opt_of[frag_copy[e], lazy]];
            };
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
        append[f, parse_repeat[p]];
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
    emit[f, OP_SPLIT, 1, ninstr[a] + 2];
    expr nb = ninstr[b];
    append[f, a];
    emit[f, OP_JMP, nb + 1, 0];
    append[f, b];
    return f;
}

// the program of pattern pat (flags: MULTILINE, DOTALL)
func compile[pat: str, flags: i64] return[regex!RegexError] {
    mut p = parser[
        pat = pat,
        at = 0,
        ngrp = 0,
        cls = vector::vector_new[i64][heap::default_allocator[]],
        bad = false,
    ];
    mut f = parse_alt[p];
    if[p.bad || p.at < strings::len[pat]] {
        f.deinit[];
        p.cls.deinit[];
        return Err[RegexError.Syntax];
    };
    emit[f, OP_MATCH, 0, 0];
    return Ok[regex[prog = f, cls = p.cls, flags = flags, ngrp = p.ngrp, steps = 0]];
}
