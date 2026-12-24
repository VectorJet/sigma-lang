/*
 * std/comp/brotli/tables — the constants of RFC 7932 that both directions
 * use: length and count codes, literal contexts, and the word transforms.
 */

mode[functional];

use[std::comp::brotli];
use[SLOW_NINE from std::comp::matcher];
use[copy_near from std::comp::wire];

const COMMAND_CODES: i64   = 704;
const COUNT_CODES: i64     = 26;
const MAX_WINDOW_LOG: i64  = 24;
const WINDOW_GAP: i64      = 16; // a window is this much short of a power of two
const MAX_CODE_LENGTH: i64 = 15;

// The encoder's settings by level: the matcher's level, how long a match at the next byte by the latest
// distance has to be to do without a search (0 for never), and how many of the
// contexts are looked at one by one when they are grouped.
expr SEARCH: array[i64, 10] = [2, 2, 3, 3, 4, 7, 8, 9, SLOW_NINE, SLOW_NINE];
expr EAGER: array[i64, 10]  = [0, 0, 0, 0, 8, 8, 12, 12, 0, 0];
expr TRIES: array[i64, 10]  = [0, 0, 12, 12, 4, 18, 24, 64, 64, 64];
// plain bytes in a meta-block, META_MAX at most
expr META_LEN: array[i64, 10] = [262144, 262144, 262144, 131072, 262144, 262144, 262144, 262144, 262144, 262144];
expr FEW: array[i64, 10]      = [0, 0, 0, 0, 0, 0, 0, 0, 5, 9];

expr INSERT_BASE: array[
    u32,
    24,
] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26, 34, 50, 66, 98, 130, 194, 322, 578, 1090, 2114, 6210, 22594];
expr INSERT_BITS: array[u8, 24] = [0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24];
expr COPY_BASE: array[
    u32,
    24,
] = [2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18, 22, 30, 38, 54, 70, 102, 134, 198, 326, 582, 1094, 2118];
expr COPY_BITS: array[u8, 24] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24];
expr COUNT_BASE: array[
    u32,
    26,
] = [
    1,
    5,
    9,
    13,
    17,
    25,
    33,
    41,
    49,
    65,
    81,
    97,
    113,
    145,
    177,
    209,
    241,
    305,
    369,
    497,
    753,
    1265,
    2289,
    4337,
    8433,
    16625,
];
expr COUNT_BITS: array[u8, 26] = [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 7, 8, 9, 10, 11, 12, 13, 24];

// An insert-and-copy code is a cell of 64: these are the cell's first insert
// and copy codes. The first two cells repeat the last distance unsaid.
expr CELL_INSERT: array[u8, 11] = [0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16];
expr CELL_COPY: array[u8, 11]   = [0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16];

// the order in which the lengths of the code length code come
expr LENGTH_ORDER: array[u8, 18] = [1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15];

// ---- literal contexts ---------------------------------------------------------

const CONTEXT_LSB6: i64   = 0;
const CONTEXT_MSB6: i64   = 1;
const CONTEXT_UTF8: i64   = 2;
const CONTEXT_SIGNED: i64 = 3;

// what an ASCII byte says about the one after it
expr ASCII_LAST: array[u8, 128] = [
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    4,
    4,
    0,
    0,
    4,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    8,
    12,
    16,
    12,
    12,
    20,
    12,
    16,
    24,
    28,
    12,
    12,
    32,
    12,
    36,
    12,
    44,
    44,
    44,
    44,
    44,
    44,
    44,
    44,
    44,
    44,
    32,
    32,
    24,
    40,
    28,
    12,
    12,
    48,
    52,
    52,
    52,
    48,
    52,
    52,
    52,
    48,
    52,
    52,
    52,
    52,
    52,
    48,
    52,
    52,
    52,
    52,
    52,
    48,
    52,
    52,
    52,
    52,
    52,
    24,
    12,
    28,
    12,
    12,
    12,
    56,
    60,
    60,
    60,
    56,
    60,
    60,
    60,
    56,
    60,
    60,
    60,
    60,
    60,
    56,
    60,
    60,
    60,
    60,
    60,
    56,
    60,
    60,
    60,
    60,
    60,
    24,
    12,
    28,
    12,
    0,
];

// Fill in what each byte contributes to the context in `how`: out[b] as the
// last byte, out[256 + b] as the one before it. The context is the two ORed.
internal func fill_contexts[how: i64, out: mut slice[u8]] {
    over[b = 0 until 256] {
        mut last: i64   = 0;
        mut second: i64 = 0;
        if[how == CONTEXT_LSB6] {
            set last = b & 63;
        } elif[how == CONTEXT_MSB6] {
            set last = b >> 2;
        } elif[how == CONTEXT_UTF8] {
            if[b < 128] {
                set last = ASCII_LAST[b] as i64;
                // punctuation, then digits and capitals, then small letters
                if[b > 96 && b < 123] {
                    set second = 3;
                } elif[(b > 47 && b < 58) || (b > 64 && b < 91)] {
                    set second = 2;
                } elif[b > 32 && b < 127] {
                    set second = 1;
                };
            } else {
                set last = b & 1;
                if[b >= 192] { set last += 2; };
                if[b >= 224] { set second = 2; };
            };
        } else {
            set second = signed_class[b];
            set last   = second << 3;
        };
        set out[b]       = last as u8;
        set out[256 + b] = second as u8;
    };
}

// the magnitude of a signed byte, in eight classes
private func signed_class[b: i64] return[i64] {
    if[b == 0] { return 0; };
    if[b < 16] { return 1; };
    if[b < 64] { return 2; };
    if[b < 128] { return 3; };
    if[b < 192] { return 4; };
    if[b < 240] { return 5; };
    if[b < 255] { return 6; };
    return 7;
}

// ---- dictionary words ---------------------------------------------------------

const MIN_WORD: i64 = 4;
const MAX_WORD: i64 = 24;

// how many words there are of each length, and where in WORDS they start
expr WORD_BITS: array[u8, 25] = [0, 0, 0, 0, 10, 10, 11, 11, 10, 10, 10, 10, 10, 9, 9, 8, 7, 7, 8, 7, 7, 6, 6, 5, 5];
expr WORD_START: array[
    u32,
    25,
] = [
    0,
    0,
    0,
    0,
    0,
    4096,
    9216,
    21504,
    35840,
    44032,
    53248,
    63488,
    74752,
    87040,
    93696,
    100864,
    104704,
    106752,
    108928,
    113536,
    115968,
    118528,
    119872,
    121280,
    122016,
];

const TRANSFORMS: i64 = 121;

const OMIT_LAST_9: i64     = 9; // 1 to 9: leave out that many at the end
const UPPERCASE_FIRST: i64 = 10;
const UPPERCASE_ALL: i64   = 11;
const OMIT_FIRST_1: i64    = 12; // to 20: leave out 1 to 9 at the start

// what goes before and after a word, each with its length in front
expr AFFIXES: str = "\x01 \x02, \x08 of the \x04 of \x02s \x01.\x05 and \x04 in \x01\"\x04 to \x02\">\x01\n\x02. \x01]\x05 for \x03 a \x06 that \x01'\x06 with \x06 from \x04 by \x01(\x06. The \x04 on \x04 as \x04 is \x04ing \x02\n\t\x01:\x03ed \x02=\"\x04 at \x03ly \x01,\x02='\x05.com/\x07. This \x05 not \x03er \x03al \x04ful \x04ive \x05less \x04est \x04ize \x02\xc2\xa0\x04ous \x05 the \x02e \x00";
expr AFFIX_START: array[
    u8,
    50,
] = [
    0,
    2,
    5,
    14,
    19,
    22,
    24,
    30,
    35,
    37,
    42,
    45,
    47,
    50,
    52,
    58,
    62,
    69,
    71,
    78,
    85,
    90,
    92,
    99,
    104,
    109,
    114,
    119,
    122,
    124,
    128,
    131,
    136,
    140,
    142,
    145,
    151,
    159,
    165,
    169,
    173,
    178,
    183,
    189,
    194,
    199,
    202,
    207,
    213,
    216,
];

// per transform: the affix before, what happens to the word, the affix after
expr TRANSFORM: array[u8, 363] = [
    49,
    0,
    49,
    49,
    0,
    0,
    0,
    0,
    0,
    49,
    12,
    49,
    49,
    10,
    0,
    49,
    0,
    47,
    0,
    0,
    49,
    4,
    0,
    0,
    49,
    0,
    3,
    49,
    10,
    49,
    49,
    0,
    6,
    49,
    13,
    49,
    49,
    1,
    49,
    1,
    0,
    0,
    49,
    0,
    1,
    0,
    10,
    0,
    49,
    0,
    7,
    49,
    0,
    9,
    48,
    0,
    0,
    49,
    0,
    8,
    49,
    0,
    5,
    49,
    0,
    10,
    49,
    0,
    11,
    49,
    3,
    49,
    49,
    0,
    13,
    49,
    0,
    14,
    49,
    14,
    49,
    49,
    2,
    49,
    49,
    0,
    15,
    49,
    0,
    16,
    0,
    10,
    49,
    49,
    0,
    12,
    5,
    0,
    49,
    0,
    0,
    1,
    49,
    15,
    49,
    49,
    0,
    18,
    49,
    0,
    17,
    49,
    0,
    19,
    49,
    0,
    20,
    49,
    16,
    49,
    49,
    17,
    49,
    47,
    0,
    49,
    49,
    4,
    49,
    49,
    0,
    22,
    49,
    11,
    49,
    49,
    0,
    23,
    49,
    0,
    24,
    49,
    0,
    25,
    49,
    7,
    49,
    49,
    1,
    26,
    49,
    0,
    27,
    49,
    0,
    28,
    0,
    0,
    12,
    49,
    0,
    29,
    49,
    20,
    49,
    49,
    18,
    49,
    49,
    6,
    49,
    49,
    0,
    21,
    49,
    10,
    1,
    49,
    8,
    49,
    49,
    0,
    31,
    49,
    0,
    32,
    47,
    0,
    3,
    49,
    5,
    49,
    49,
    9,
    49,
    0,
    10,
    1,
    49,
    10,
    8,
    5,
    0,
    21,
    49,
    11,
    0,
    49,
    10,
    10,
    49,
    0,
    30,
    0,
    0,
    5,
    35,
    0,
    49,
    47,
    0,
    2,
    49,
    10,
    17,
    49,
    0,
    36,
    49,
    0,
    33,
    5,
    0,
    0,
    49,
    10,
    21,
    49,
    10,
    5,
    49,
    0,
    37,
    0,
    0,
    30,
    49,
    0,
    38,
    0,
    11,
    0,
    49,
    0,
    39,
    0,
    11,
    49,
    49,
    0,
    34,
    49,
    11,
    8,
    49,
    10,
    12,
    0,
    0,
    21,
    49,
    0,
    40,
    0,
    10,
    12,
    49,
    0,
    41,
    49,
    0,
    42,
    49,
    11,
    17,
    49,
    0,
    43,
    0,
    10,
    5,
    49,
    11,
    10,
    0,
    0,
    34,
    49,
    10,
    33,
    49,
    0,
    44,
    49,
    11,
    5,
    45,
    0,
    49,
    0,
    0,
    33,
    49,
    10,
    30,
    49,
    11,
    30,
    49,
    0,
    46,
    49,
    11,
    1,
    49,
    10,
    34,
    0,
    10,
    33,
    0,
    11,
    30,
    0,
    11,
    1,
    49,
    11,
    33,
    49,
    11,
    21,
    49,
    11,
    12,
    0,
    11,
    5,
    49,
    11,
    34,
    0,
    11,
    12,
    0,
    10,
    30,
    0,
    11,
    34,
    0,
    10,
    34,
];

/*
 * Word number `word` of the given length, as transform number `how` changes
 * it, into out (which holds the longest, 13 bytes over MAX_WORD). Returns its
 * length.
 */
internal func dictionary_word[length: i64, word: i64, how: i64, out: mut slice[u8]] return[i64] {
    expr words  = WORDS as slice[u8];
    expr change = TRANSFORM[how * 3 + 1] as i64;
    mut first   = (WORD_START[length] as i64) + word * length;
    mut n       = length;
    if[change <= OMIT_LAST_9] {
        set n -= change;
    } elif[change >= OMIT_FIRST_1] {
        expr skip = change - OMIT_FIRST_1 + 1;
        set first += skip;
        set n -= skip;
    };
    expr start = put_affix[TRANSFORM[how * 3] as i64, out, 0];
    mut at     = start;
    if[n > 0] {
        copy_near[out, at, words, first, n, out.len as i64];
        set at += n;
    };
    // a character cut off by the end of the word changes only the bytes it has
    if[change == UPPERCASE_FIRST || change == UPPERCASE_ALL] {
        mut p = start;
        limit[p < at] {
            expr c   = out[p];
            mut len  = 1;
            mut flip = 0;
            if[c >= 97 && c <= 122] { set flip = 32; };
            if[c >= 224] {
                set len  = 3;
                set flip = 5;
            } elif[c >= 192] {
                set len  = 2;
                set flip = 32;
            };
            if[p + len <= at] { set out[p + len - 1] = out[p + len - 1] ^^ (flip as u8); };
            set p += len;
            if[change == UPPERCASE_FIRST] { set p = at; };
        };
    };
    return put_affix[TRANSFORM[how * 3 + 2] as i64, out, at];
}

private func put_affix[which: i64, out: mut slice[u8], at: i64] return[i64] {
    expr all   = AFFIXES as slice[u8];
    expr start = AFFIX_START[which] as i64;
    expr n     = all[start] as i64;
    over[k = 0 until n] { set out[at + k] = all[start + 1 + k]; };
    return at + n;
}
