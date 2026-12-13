// meta/types/word/family — the word family: text and character data (book 1.6).
//
// str, cstr and char. byte is raw memory and is deliberately outside word.

use[MF_WORD, TY_CHAR, TY_CSTR, TY_STR from defs];

export func word_family_of[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_STR || k == TY_CSTR || k == TY_CHAR] {
            return MF_WORD;
        };
        return 0;
    };
}
