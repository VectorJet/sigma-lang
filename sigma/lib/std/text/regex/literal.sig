/*
 * std/text/regex/literal — the text every match of a pattern must contain,
 * and where it lets a search start.
 *
 * Every match of [a-zA-Z]+ing holds "ing", and only letters. So no match can
 * start before the word that has the next "ing" in it: the search finds the
 * literal (eight bytes at a step), walks back over the bytes a match may
 * hold, and starts there.
 */
mode[functional];

use[std::alloc::heap];
use[std::collections::vector];
use[std::core::integers];
use[std::text::regex::program];
use[raw_at from std::core::memory];

const ONES: u64  = 72340172838076673;   // 0x0101...
const HIGHS: u64 = 9259542123273814144; // 0x8080...

// the target loads a word from any address
const UNALIGNED: bool = @ctx[].target == "amd64" || @ctx[].target == "arm64";

store needle {
    mut text: vector::vector[i64]; // its bytes; none: the pattern has no such literal
    mut body: vector::vector[i64]; // a bit for each byte some match may hold
    mut lead: bool;                // every match starts with it
    mut far:  i64;                 // the second byte looked for is this far from the first

    op deinit[self: needle] {
        self.text.deinit[];
        self.body.deinit[];
    }
}

// no literal
func none[] return[needle] {
    return needle[
        text = vector::vector_new[i64][heap::default_allocator[]],
        body = vector::vector_new[i64][heap::default_allocator[]],
        lead = false,
        far = 0,
    ];
}

// the bytes instruction pc consumes, added to set
func add_bytes[set_of: vector::vector[i64], prog: vector::vector[i64], cls: vector::vector[i64], flags: i64, pc: i64] {
    expr o = prog.get[pc * 3];
    expr x = prog.get[pc * 3 + 1];
    over[w = 0 until 4] {
        mut bits = 0;
        if[o == program::OP_CLASS] {
            set bits = cls.get[x * 4 + w];
        } elif[o == program::OP_ANY] {
            set bits = 0 - 1;
            if[w == 0 && (flags & program::DOTALL) == 0] {
                set bits = ~(1 << program::NEWLINE);
            };
        } elif[o == program::OP_CHAR && x >> 6 == w] {
            set bits = 1 << (x & 63);
        };
        set_of.put[w, set_of.get[w] | bits];
    };
}

// The longest literal (two bytes or more) on every way through prog: a run of
// single bytes that no split or jump passes over.
func required[
    prog: vector::vector[i64],
    cls: vector::vector[i64],
    flags: i64,
    text: vector::vector[i64],
    body: vector::vector[i64],
] return[needle] {
    expr np      = prog.count[] / 3;
    mut best     = 0 - 1; // its first instruction
    mut best_len = 1;
    mut run      = 0;
    mut run_len  = 0;
    mut free     = 0; // instructions before this one may be passed over
    mut eats     = 0; // the first instruction that consumes
    over[w = 0 until 4] {
        body.push[0];
    };
    set eats = np;
    over[pc = 0 until np] {
        expr o = prog.get[pc * 3];
        expr x = prog.get[pc * 3 + 1];
        if[o == program::OP_SPLIT || o == program::OP_JMP] {
            mut to = pc + x;
            if[o == program::OP_SPLIT && pc + prog.get[pc * 3 + 2] > to] {
                set to = pc + prog.get[pc * 3 + 2];
            };
            if[to > free] {
                set free = to;
            };
            set run_len = 0;
            if[eats == np] {
                set eats = pc; // a way around: no lead past here
            };
            continue;
        };
        if[o > program::OP_CLASS] {
            continue; // consumes nothing: the bytes around it are neighbours
        };
        add_bytes[body, prog, cls, flags, pc];
        if[eats == np] {
            set eats = pc;
        };
        if[o != program::OP_CHAR || pc < free] {
            set run_len = 0;
            continue;
        };
        if[run_len == 0] {
            set run = pc;
        };
        set run_len += 1;
        if[run_len > best_len] {
            set best     = run;
            set best_len = run_len;
        };
    };
    mut lead = false;
    mut far  = 0;
    if[best >= 0] {
        set lead = best == eats;
        mut pc   = best;
        limit[text.count[] < best_len][pc += 1] {
            if[prog.get[pc * 3] == program::OP_CHAR] {
                text.push[prog.get[pc * 3 + 1]];
            };
        };
        set far = best_len - 1;
        if[far > 7] {
            set far = 7;
        };
    };
    return needle[text = text, body = body, lead = lead, far = far];
}

// Sixteen places at a time from at, while none of them has byte a with byte b
// far on; the first that may, or a place after last.
// unsafe: the 32 bytes at each place up to last must be readable
private isolated @unsafe func skip[at: i64, last: i64, far: i64, a: u64, b: u64] return[i64] {
    mut p = at;
    limit[p <= last][p = p +% 16] {
        // words, not vectors: sigc run --interp has no vectors
        expr q = p +% far;
        expr x = (deref[raw_at[p], u64] ^^ a) | (deref[raw_at[q], u64] ^^ b);
        expr y = (deref[raw_at[p +% 8], u64] ^^ a) | (deref[raw_at[q +% 8], u64] ^^ b);
        if[((((x -% ONES) & ~x) | ((y -% ONES) & ~y)) & HIGHS) != 0] {
            break;
        };
    };
    return p;
}

// where the literal first is in [from, n) of the bytes at text, or -1
// unsafe: text must be the address of n readable bytes
internal @unsafe func find[k: needle, text: i64, n: i64, from: i64] return[i64] {
    expr last = text +% n -% k.text.count[]; // the last place it fits
    mut at    = text +% from;
    // the words below are loaded from aligned addresses where they must be
    limit[!UNALIGNED && at <= last && (at & 7) != 0][at = at +% 1] {
        if[is_at[k, at]] {
            return at - text;
        };
    };
    expr a     = (k.text.get[0] as u64) *% ONES;
    expr b     = (k.text.get[k.far] as u64) *% ONES;
    expr down  = (k.far * 8) as u64;
    expr up    = (64 - k.far * 8) as u64;
    expr whole = text +% n -% 16;
    if[at <= whole] {
        if[UNALIGNED] {
            set at = skip[at, whole -% 16, k.far, a, b];
        };
        mut next = at +% 16; // where to skip from again
        mut w    = deref[raw_at[at], u64];
        limit[at <= whole] {
            // a byte of x is 0 where both bytes looked for are
            expr w2 = deref[raw_at[at +% 8], u64];
            expr x  = (w ^^ a) | (((w >> down) | (w2 << up)) ^^ b);
            mut hit = (x -% ONES) & ~x & HIGHS;
            limit[hit != 0] {
                expr p = at +% (integers::ctz[hit] >> 3);
                if[p <= last && is_at[k, p]] {
                    return p - text;
                };
                set hit = hit & (hit -% 1);
            };
            set w  = w2;
            set at = at +% 8;
            if[UNALIGNED && at == next && at <= whole] {
                // on to the next 16 bytes with a candidate in them
                set at   = skip[at, whole -% 16, k.far, a, b];
                set next = at +% 16;
                set w    = deref[raw_at[at], u64];
            };
        };
    };
    limit[at <= last][at = at +% 1] {
        if[is_at[k, at]] {
            return at - text;
        };
    };
    return 0 - 1;
}

// unsafe: the literal's length in bytes must be readable at address at
private @unsafe func is_at[k: needle, at: i64] return[bool] {
    over[i = 0 until k.text.count[]] {
        if[deref[raw_at[at +% i], u8] as i64 != k.text.get[i]] {
            return false;
        };
    };
    return true;
}

// the earliest start, not before `from`, of a match that holds the literal at
// `hit`, its first place from there on
// unsafe: text must be the address of at least hit readable bytes
internal @unsafe func earliest[k: needle, text: i64, from: i64, hit: i64] return[i64] {
    mut at = hit;
    if[k.lead] {
        return at;
    };
    limit[at > from] {
        expr c = deref[raw_at[text +% at -% 1], u8] as i64;
        if[((k.body.get[c >> 6] >> (c & 63)) & 1) == 0] {
            break;
        };
        set at -= 1;
    };
    return at;
}
