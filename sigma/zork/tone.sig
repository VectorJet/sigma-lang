/*
 * zork/tone — the voice Zork's English narrative is written in.
 *
 * The banner, location, snippet and code of a diagnostic never change: tools
 * and tests read them. A tone only changes the prose the grammar engine
 * produces (the explanation lines), so it is safe to switch at any time.
 * plain is the default and the only tone the book documents; the others are
 * easter eggs, picked with zork_set_tone["pirate"].
 */

use[cstr_eq from rt];

const TONE_PLAIN: i64  = 0;
const TONE_PIRATE: i64 = 1;

mut G_tone: i64 = 0;

// select a tone by name: 1 when the name is known, else 0 (tone unchanged)
export func zork_set_tone[name: i64] return[i64] {
    if[cstr_eq[name, "plain"] == 1] {
        set G_tone = TONE_PLAIN;
        return 1;
    };
    if[cstr_eq[name, "pirate"] == 1] {
        set G_tone = TONE_PIRATE;
        return 1;
    };
    return 0;
}

export func zork_tone[] return[i64] {
    return G_tone;
}
