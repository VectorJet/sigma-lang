/*
 * std/zork/prose/words — English word forms: inflection and articles.
 *
 * Nothing here allocates. A form is returned as a Word, up to four pieces
 * spelled one after another: word_form["stop", F_PAST] is "stop" + "p" + "ed".
 *
 *   plural      consonant + y -> ies   s z x ch sh -> +es   else +s
 *   3rd person  consonant + y -> ies   s z x ch sh o -> +es  else +s
 *   past        e -> +d                consonant + y -> ied  else +ed
 *   participle  the past, unless the verb is irregular
 *   ing         ie -> ying             e (not after i y e o) -> drop e   else +ing
 *   doubling    a one-vowel word ending consonant-vowel-consonant (not w x y)
 *               doubles its last consonant: run -> running, stop -> stopped
 *
 * The rules are SimpleNLG's (MorphologyRules), the same as the compiler's
 * Zork (sigma/zork/morph.sig). Irregular verbs come from the table below; a
 * phrasal verb ("carry out") inflects its first word.
 *
 * article[s] is "a" or "an" for the noun phrase s: by sound, not spelling,
 * for the common cases ("an hour", "a unit", "an SSA value", "a UTF-8 string").
 */

mode[functional];

use[std::core::strings];
use[std::zork::prose];

const F_BASE: i64   = 0;
const F_PLURAL: i64 = 1;
const F_PAST: i64   = 2;
const F_PART: i64   = 3;
const F_ING: i64    = 4;
const F_S3: i64     = 5;

// a word form: a, b, c, then d (the rest of a phrasal verb)
store Word {
    mut a: str;
    mut b: str;
    mut c: str;
    mut d: str;
}

func word1[a: str] return[Word from a] {
    return Word[a = a, b = "", c = "", d = ""];
}

func word2[a: str, c: str] return[Word from a, c] {
    return Word[a = a, b = "", c = c, d = ""];
}

// irregular verbs: base, past, participle (triples)
expr IRREGULAR_COUNT: i64 = 72;
expr IRREGULAR: array[str, 216] = [
    "be",
    "was",
    "been",
    "become",
    "became",
    "become",
    "begin",
    "began",
    "begun",
    "bind",
    "bound",
    "bound",
    "break",
    "broke",
    "broken",
    "bring",
    "brought",
    "brought",
    "build",
    "built",
    "built",
    "buy",
    "bought",
    "bought",
    "catch",
    "caught",
    "caught",
    "choose",
    "chose",
    "chosen",
    "come",
    "came",
    "come",
    "cut",
    "cut",
    "cut",
    "do",
    "did",
    "done",
    "draw",
    "drew",
    "drawn",
    "drink",
    "drank",
    "drunk",
    "drive",
    "drove",
    "driven",
    "eat",
    "ate",
    "eaten",
    "fall",
    "fell",
    "fallen",
    "feel",
    "felt",
    "felt",
    "fight",
    "fought",
    "fought",
    "find",
    "found",
    "found",
    "fit",
    "fit",
    "fit",
    "fly",
    "flew",
    "flown",
    "forget",
    "forgot",
    "forgotten",
    "get",
    "got",
    "got",
    "give",
    "gave",
    "given",
    "go",
    "went",
    "gone",
    "grow",
    "grew",
    "grown",
    "have",
    "had",
    "had",
    "hear",
    "heard",
    "heard",
    "hide",
    "hid",
    "hidden",
    "hit",
    "hit",
    "hit",
    "hold",
    "held",
    "held",
    "keep",
    "kept",
    "kept",
    "know",
    "knew",
    "known",
    "lay",
    "laid",
    "laid",
    "lead",
    "led",
    "led",
    "leave",
    "left",
    "left",
    "lend",
    "lent",
    "lent",
    "let",
    "let",
    "let",
    "lie",
    "lay",
    "lain",
    "lose",
    "lost",
    "lost",
    "make",
    "made",
    "made",
    "mean",
    "meant",
    "meant",
    "meet",
    "met",
    "met",
    "pay",
    "paid",
    "paid",
    "put",
    "put",
    "put",
    "read",
    "read",
    "read",
    "ride",
    "rode",
    "ridden",
    "ring",
    "rang",
    "rung",
    "rise",
    "rose",
    "risen",
    "run",
    "ran",
    "run",
    "say",
    "said",
    "said",
    "see",
    "saw",
    "seen",
    "seek",
    "sought",
    "sought",
    "sell",
    "sold",
    "sold",
    "send",
    "sent",
    "sent",
    "set",
    "set",
    "set",
    "shake",
    "shook",
    "shaken",
    "shine",
    "shone",
    "shone",
    "shoot",
    "shot",
    "shot",
    "show",
    "showed",
    "shown",
    "shut",
    "shut",
    "shut",
    "sing",
    "sang",
    "sung",
    "sit",
    "sat",
    "sat",
    "sleep",
    "slept",
    "slept",
    "speak",
    "spoke",
    "spoken",
    "spend",
    "spent",
    "spent",
    "stand",
    "stood",
    "stood",
    "steal",
    "stole",
    "stolen",
    "swim",
    "swam",
    "swum",
    "take",
    "took",
    "taken",
];

// irregular verbs past the first table (the array literal above is kept to
// one size); same layout
expr IRREGULAR2_COUNT: i64 = 12;
expr IRREGULAR2: array[str, 36] = [
    "teach",
    "taught",
    "taught",
    "tell",
    "told",
    "told",
    "think",
    "thought",
    "thought",
    "throw",
    "threw",
    "thrown",
    "understand",
    "understood",
    "understood",
    "wake",
    "woke",
    "woken",
    "wear",
    "wore",
    "worn",
    "win",
    "won",
    "won",
    "write",
    "wrote",
    "written",
    "split",
    "split",
    "split",
    "spread",
    "spread",
    "spread",
    "upset",
    "upset",
    "upset",
];

// the irregular past (k = 1) or participle (k = 2) of verb w, or ""
func irregular[w: str, k: i64] return[str] {
    over[i = 0 until IRREGULAR_COUNT] {
        if[strings::equal[IRREGULAR[i * 3], w]] {
            return IRREGULAR[i * 3 + k];
        };
    };
    over[i = 0 until IRREGULAR2_COUNT] {
        if[strings::equal[IRREGULAR2[i * 3], w]] {
            return IRREGULAR2[i * 3 + k];
        };
    };
    return "";
}

func is_vowel[c: u8] return[bool] {
    expr l = strings::to_lower[c];
    return l == 'a' as u8 || l == 'e' as u8 || l == 'i' as u8 || l == 'o' as u8 || l == 'u' as u8;
}

func ends[w: str, s: str] return[bool] {
    return strings::ends_with[w, s];
}

// consonant + y
func cons_y[w: str] return[bool] {
    expr n = strings::len[w];
    return n >= 2 && w[n - 1] == 'y' as u8 && !is_vowel[w[n - 2]];
}

func sibilant[w: str] return[bool] {
    return ends[w, "s"] || ends[w, "z"] || ends[w, "x"] || ends[w, "ch"] || ends[w, "sh"];
}

// does a one-syllable word end consonant-vowel-consonant (run, stop, fit)?
func doubles[w: str] return[bool] {
    expr n = strings::len[w];
    if[n < 3] {
        return false;
    };
    expr last = w[n - 1];
    if[is_vowel[last] || last == 'w' as u8 || last == 'x' as u8 || last == 'y' as u8 || !is_vowel[w[n - 2]] || is_vowel[w[n - 3]]] {
        return false;
    };
    mut vowels = 0;
    over[i = 0 until n] {
        if[is_vowel[w[i]]] {
            set vowels += 1;
        };
    };
    return vowels == 1;
}

// the regular form of one word
func regular[w: str, form: i64] return[Word from w] {
    expr n = strings::len[w];
    if[n == 0 || form == F_BASE] {
        return word1[w];
    };
    expr last = w[n - 1];
    if[form == F_PLURAL || form == F_S3] {
        if[cons_y[w]] {
            return word2[w[0 until n - 1] as str, "ies"];
        };
        if[sibilant[w] || (form == F_S3 && last == 'o' as u8)] {
            return word2[w, "es"];
        };
        return word2[w, "s"];
    };
    if[form == F_PAST || form == F_PART] {
        if[last == 'e' as u8] {
            return word2[w, "d"];
        };
        if[cons_y[w]] {
            return word2[w[0 until n - 1] as str, "ied"];
        };
        if[doubles[w]] {
            return Word[a = w, b = w[n - 1 until n] as str, c = "ed", d = ""];
        };
        return word2[w, "ed"];
    };
    // F_ING
    if[ends[w, "ie"]] {
        return word2[w[0 until n - 2] as str, "ying"];
    };
    if[doubles[w]] {
        return Word[a = w, b = w[n - 1 until n] as str, c = "ing", d = ""];
    };
    if[last == 'e' as u8 && n >= 2] {
        expr p = w[n - 2];
        if[p != 'i' as u8 && p != 'y' as u8 && p != 'e' as u8 && p != 'o' as u8] {
            return word2[w[0 until n - 1] as str, "ing"];
        };
    };
    return word2[w, "ing"];
}

// the form of the verb or noun w; a phrasal verb inflects its first word,
// and the rest follows in c
func word_form[w: str, form: i64] return[Word from w] {
    expr sp = strings::find_byte[w, ' ' as u8];
    if[sp > 0 && form != F_BASE] {
        expr head = word_form[w[0 until sp] as str, form];
        return Word[a = head.a, b = head.b, c = head.c, d = w[sp until strings::len[w]] as str];
    };
    if[form == F_S3 && strings::equal[w, "have"]] {
        return word1["has"];
    };
    if[form == F_PAST || form == F_PART] {
        mut k = 1;
        if[form == F_PART] {
            set k = 2;
        };
        expr irr = irregular[w, k];
        if[strings::len[irr] > 0] {
            return word1[irr];
        };
    };
    if[form == F_ING && strings::equal[w, "be"]] {
        return word1["being"];
    };
    return regular[w, form];
}

// ── articles ────────────────────────────────────────────────────────────

// does s start with t, the first letter in either case?
func starts_fold[s: str, t: str] return[bool] {
    expr m = strings::len[t];
    if[strings::len[s] < m] {
        return false;
    };
    over[i = 0 until m] {
        mut c = s[i];
        if[i == 0] {
            set c = strings::to_lower[c];
        };
        if[c != t[i]] {
            return false;
        };
    };
    return true;
}

// a vowel said like a consonant ("a unit", "a euro", "a one"), or a silent h
// ("an hour"): 1 for a consonant sound, -1 for a vowel sound, 0 by spelling
func sound[s: str] return[i64] {
    if[starts_fold[s, "uni"] || starts_fold[s, "use"] || starts_fold[s, "usu"] || starts_fold[s, "uu"] || starts_fold[s, "one"] || starts_fold[s, "eu"]] {
        return 1;
    };
    if[starts_fold[s, "hour"] || starts_fold[s, "honest"] || starts_fold[s, "honor"] || starts_fold[s, "heir"]] {
        return -1;
    };
    return 0;
}

// is the capitals run that s starts with a word said whole (NUL, RAM), not
// letter by letter (SSA, UTF)?
func said_whole[s: str] return[bool] {
    mut k = 0;
    limit[k < strings::len[s] && strings::is_upper[s[k]]] {
        set k += 1;
    };
    return k == 3 && !is_vowel[s[0]] && is_vowel[s[1]] && !is_vowel[s[2]];
}

// "a" or "an" before the noun phrase s
func article[s0: str] return[str] {
    mut s = s0;
    if[strings::len[s] > 0 && s[0] == 39 as u8] {
        set s = s[1 until strings::len[s]] as str; // a leading quote: 'x'
    };
    if[strings::len[s] == 0] {
        return "a";
    };
    expr c = s[0];
    // an acronym is read letter by letter: the letter's name decides
    if[strings::len[s] >= 2 && strings::is_upper[c] && strings::is_upper[s[1]] && !said_whole[s]] {
        if[strings::find_byte["AEFHILMNORSX", c] >= 0] {
            return "an";
        };
        return "a";
    };
    expr snd = sound[s];
    if[snd == 1] {
        return "a";
    };
    if[snd == -1 || is_vowel[c]] {
        return "an";
    };
    return "a";
}
