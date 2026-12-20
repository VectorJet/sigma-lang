/*
 * std/text/regex/capture — matching by trial, with the groups.
 *
 * Follows the program from a start, most preferred way first, and takes no
 * choice at the same byte twice: a way that failed there fails again. So the
 * work is at most the program's length times the text's, whatever the
 * pattern. The stack is explicit, so a long match cannot overflow the
 * caller's.
 *
 * It fills in the groups of a match whose bounds the automata found, and
 * does the whole search in short texts, where they would not pay.
 */
mode[functional];

use[std::collections::vector];
use[std::text::regex::program];
use[std::text::regex::dfa];
use[raw_at from std::core::memory];

store tracer {
    mut visited: vector::vector[i64]; // a bit for each (byte, split)
    mut stack:   vector::vector[i64]; // pairs: [pc, byte], or [-1 - slot, old value]

    op deinit[self: tracer] {
        self.visited.deinit[];
        self.stack.deinit[];
    }
}

func tracer_new[] return[tracer] {
    return tracer[visited = dfa::words[], stack = dfa::words[]];
}

/*
 * The end of the preferred match of s[..end] that starts at `start`, with the
 * capture slots set, or -1 with the slots untouched. whole: it must end at
 * `end`. t remembers what failed since `base`, where it was last cleared
 * (clear), so one scan can try start after start.
 */
func trace[
    t: tracer,
    prog: vector::vector[i64],
    cls: vector::vector[i64],
    flags: i64,
    s: str,
    base: i64,
    start: i64,
    end: i64,
    whole: bool,
    caps: vector::vector[i64],
] return[i64] {
    expr np = prog.count[] / 3;
    mut sp  = start;
    mut pc  = 0;
    t.stack.clear[];
    // pc stays in prog (its jumps do), x in cls and caps: no checks needed
    @unsafe {
        expr code = prog.data;
        expr text = bitcast[s.data, i64];
        limit {
            expr at = code +% pc *% 24;
            expr o  = deref[raw_at[at], i64];
            expr x  = deref[raw_at[at +% 8], i64];
            mut ok  = true;
            if[o <= program::OP_CLASS] {
                set ok = false;
                if[sp < end] {
                    expr c = deref[raw_at[text +% sp], u8] as i64;
                    if[o == program::OP_CHAR] {
                        set ok = c == x;
                    } elif[o == program::OP_ANY] {
                        set ok = c != program::NEWLINE || (flags & program::DOTALL) != 0;
                    } else {
                        set ok = ((deref[raw_at[cls.data +% (x *% 4 +% (c >> 6)) *% 8], i64] >> (c & 63)) & 1) == 1;
                    };
                    set sp = sp +% 1;
                    set pc = pc +% 1;
                };
            } elif[o == program::OP_SPLIT] {
                expr bit  = (sp -% base) *% np +% pc;
                expr word = t.visited.data +% (bit >> 6) *% 8;
                expr w    = deref[raw_at[word], i64];
                expr b    = 1 << (bit & 63);
                if[(w & b) != 0] {
                    set ok = false;
                } else {
                    set deref[raw_at[word], i64] = w | b;
                    dfa::add[t.stack, pc +% deref[raw_at[at +% 16], i64]];
                    dfa::add[t.stack, sp];
                    set pc = pc +% x;
                };
            } elif[o == program::OP_JMP] {
                set pc = pc +% x;
            } elif[o == program::OP_SAVE] {
                expr slot = raw_at[caps.data +% x *% 8];
                dfa::add[t.stack, 0 -% 1 -% x];
                dfa::add[t.stack, deref[slot, i64]];
                set deref[slot, i64] = sp;
                set pc               = pc +% 1;
            } elif[o == program::OP_MATCH] {
                if[!whole || sp == end] {
                    return sp;
                };
                set ok = false;
            } else {
                set ok = program::holds[o, byte_or_edge[s, sp - 1], byte_or_edge[s, sp], flags];
                set pc = pc +% 1;
            };
            // back to the last choice, undoing the saves since
            limit[!ok] {
                if[t.stack.len == 0] {
                    return 0 - 1;
                };
                set t.stack.len = t.stack.len -% 2;
                expr top        = t.stack.data +% t.stack.len *% 8;
                set pc          = deref[raw_at[top], i64];
                set sp          = deref[raw_at[top +% 8], i64];
                if[pc >= 0] {
                    set ok = true;
                } else {
                    set deref[raw_at[caps.data +% (0 -% 1 -% pc) *% 8], i64] = sp;
                };
            };
        };
    };
    return 0 - 1;
}

// forget what failed: the next traces are of len bytes from their base on
func clear[t: tracer, prog: vector::vector[i64], len: i64] {
    dfa::fill[t.visited, (prog.count[] / 3 * (len + 1) + 63) / 64, 0];
}

func byte_or_edge[s: str, i: i64] return[i64] {
    if[i < 0 || i >= s.len as i64] {
        return program::EDGE;
    };
    return s[i] as i64;
}
