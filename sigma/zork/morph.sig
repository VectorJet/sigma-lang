/*
 * zork/morph — English inflection for regular words (book 23.13).
 *
 * The rules are SimpleNLG's (SimpleNLG, morphology/english/MorphologyRules):
 *
 *   plural      consonant + y -> ies   s z x ch sh -> +es   else +s
 *   past        e -> +d                consonant + y -> ied  else +ed
 *   participle  = past
 *   ing         ie -> ying             e (not after i y e o) -> drop e   else +ing
 *   3s          consonant + y -> ies   s z x ch sh o -> +es  else +s
 *
 *   doubling    a one-vowel word ending consonant-vowel-consonant (not w x y)
 *               doubles its last consonant: run -> running, stop -> stopped
 *
 * Irregular forms never reach these rules: the lexicon lists them
 * (zork/registry/lexicon.reg) and zork/grammar takes them from there.
 */

use[buf_byte, buf_cstr, buf_int, buf_mem, byte_of, cstr_addr, cstr_len, mem_eq from rt];

const ZF_BASE: i64 = 0;
const ZF_PL: i64   = 1;
const ZF_PAST: i64 = 2;
const ZF_PART: i64 = 3;
const ZF_ING: i64  = 4;
const ZF_3S: i64   = 5;

export func zm_vowel[c: i64] return[i64] {
    if[c == 97 || c == 101 || c == 105 || c == 111 || c == 117] {
        return 1;
    };
    return 0;
}

// does the n bytes at p end with the C string s?
export func zm_ends[p: i64, n: i64, s_text: cstr] return[i64] {
    expr m = cstr_len[s_text];
    if[m > n] {
        return 0;
    };
    return mem_eq[p +% n -% m, m, s_text, m];
}

// ends with a consonant then y (city, carry; not day, key)
export func zm_cons_y[p: i64, n: i64] return[i64] {
    if[n < 2 || byte_of[p +% n -% 1] != 121] {
        return 0;
    };
    if[zm_vowel[byte_of[p +% n -% 2]] == 1] {
        return 0;
    };
    return 1;
}

// ends with a sibilant: s z x ch sh
export func zm_sibilant[p: i64, n: i64] return[i64] {
    if[n < 1] {
        return 0;
    };
    expr c = byte_of[p +% n -% 1];
    if[c == 115 || c == 122 || c == 120] {
        return 1;
    };
    if[zm_ends[p, n, "ch"] == 1 || zm_ends[p, n, "sh"] == 1] {
        return 1;
    };
    return 0;
}

// does a one-syllable word end consonant-vowel-consonant (run, stop, fit)?
// its last consonant doubles before -ed and -ing
export func zm_doubles[p: i64, n: i64] return[i64] {
    if[n < 3] {
        return 0;
    };
    expr last = byte_of[p +% n -% 1];
    if[zm_vowel[last] == 1 || last == 119 || last == 120 || last == 121 || zm_vowel[byte_of[p +% n -% 2]] == 0 || zm_vowel[byte_of[p +% n -% 3]] == 1] {
        return 0;
    };
    // one vowel only: "visit" and "open" keep a single consonant
    mut vowels: i64 = 0;
    mut i: i64      = 0;
    limit[i < n][i +%= 1] {
        set vowels +%= zm_vowel[byte_of[p +% i]];
    };
    return (vowels == 1) as i64;
}

// append the n bytes at p minus the last k, then the C string tail
export func zm_stem[b: i64, p: i64, n: i64, k: i64, tail_text: cstr] {
    buf_mem[b, p, n -% k];
    buf_cstr[b, tail_text];
}

// append the regular form (ZF_*) of the word at p, n bytes, to buffer b
export func zork_inflect[b: i64, p: i64, n: i64, form: i64] {
    if[n == 0 || form == ZF_BASE] {
        buf_mem[b, p, n];
        return;
    };
    expr last = byte_of[p +% n -% 1];
    if[form == ZF_PL || form == ZF_3S] {
        if[zm_cons_y[p, n] == 1] {
            zm_stem[b, p, n, 1, "ies"];
        } elif[zm_sibilant[p, n] == 1 || (form == ZF_3S && last == 111)] {
            zm_stem[b, p, n, 0, "es"];
        } else {
            zm_stem[b, p, n, 0, "s"];
        };
        return;
    };
    if[form == ZF_PAST || form == ZF_PART] {
        if[last == 101] {
            zm_stem[b, p, n, 0, "d"];
        } elif[zm_doubles[p, n] == 1] {
            buf_mem[b, p, n];
            buf_byte[b, last];
            buf_cstr[b, "ed"];
        } elif[zm_cons_y[p, n] == 1] {
            zm_stem[b, p, n, 1, "ied"];
        } else {
            zm_stem[b, p, n, 0, "ed"];
        };
        return;
    };
    // ZF_ING
    if[zm_ends[p, n, "ie"] == 1] {
        zm_stem[b, p, n, 2, "ying"];
    } elif[zm_doubles[p, n] == 1] {
        buf_mem[b, p, n];
        buf_byte[b, last];
        buf_cstr[b, "ing"];
    } elif[last == 101 && n >= 2 && byte_of[p +% n -% 2] != 105 && byte_of[p +% n -% 2] != 121 && byte_of[p +% n -% 2] != 101 && byte_of[p +% n -% 2] != 111] {
        zm_stem[b, p, n, 1, "ing"];
    } else {
        zm_stem[b, p, n, 0, "ing"];
    };
}

// a small count as a word ("one" .. "twelve"), else digits; capital 1 starts
// a sentence with it
export func zm_count[b: i64, n: i64, capital: i64] {
    mut w: cstr = null;
    if[n == 1] { set w = "one"; }
    elif[n == 2] { set w = "two"; }
    elif[n == 3] { set w = "three"; }
    elif[n == 4] { set w = "four"; }
    elif[n == 5] { set w = "five"; }
    elif[n == 6] { set w = "six"; }
    elif[n == 7] { set w = "seven"; }
    elif[n == 8] { set w = "eight"; }
    elif[n == 9] { set w = "nine"; }
    elif[n == 10] { set w = "ten"; }
    elif[n == 11] { set w = "eleven"; }
    elif[n == 12] { set w = "twelve"; };
    if[w == null] {
        buf_int[b, n];
        return;
    };
    expr p = cstr_addr[w];
    if[capital == 1] {
        buf_byte[b, byte_of[p] -% 32];
        buf_mem[b, p +% 1, cstr_len[w] -% 1];
    } else {
        buf_cstr[b, w];
    };
}
