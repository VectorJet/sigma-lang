/*
 * std/text/regex/dfa — a deterministic automaton built while it runs (after
 * RE2 and the Rust regex crate's lazy DFA).
 *
 * A state is the ordered list of program positions a backtracking matcher
 * could be at, most preferred first, so one pass over the text follows every
 * attempt at once: one table load a byte, however the pattern nests. States
 * and transitions are made when first needed; a table that outgrows
 * MAX_STATES is dropped and started again, so time stays linear in the text
 * and memory bounded.
 *
 * Two automata find a match (regex.search): one runs forward from any start
 * and stops at the end of the leftmost, preferred match; the other, over the
 * reversed pattern, runs back from that end to the furthest start.
 *
 * Assertions (^ $ \b \B) look at the byte on both sides, so they are decided
 * when the next byte is known: a list holds positions before its assertions,
 * a state remembers what they need of the byte before, and a match is seen
 * one byte after its end (EDGE is the byte past the text).
 */
mode[functional];

use[std::alloc::heap];
use[std::collections::vector];
use[raw_at from std::core::memory];
use[std::text::regex::program];
use[std::text::regex::literal];

// a table entry is the next state's row (its number times ROW), or:
const HOME: i64      = 536870912;  // added: only attempts from the next byte are left
const SEEN: i64      = 1073741824; // added: a match ended before this byte
const DEAD: i64      = 2147483647; // no attempt is left
const DEAD_SEEN: i64 = 2147483646; // the same, and a match ended before this byte
const UNKNOWN: i64   = 4294967295; // not made yet

const ROW: i64        = 258;  // every byte, EDGE, and one unused
const ROW_BYTES: i64  = 1032; // a multiple of 8
const MAX_STATES: i64 = 2000;

// a state's context: what its assertions need of the byte before it
const AT_EDGE: i64    = 1;
const AT_NEWLINE: i64 = 2;
const AT_WORD: i64    = 4;
// and: new attempts still start at every byte (until one has matched)
const RETRY: i64 = 8;

store dfa {
    mut prog:   vector::vector[i64]; // not owned, like cls
    mut cls:    vector::vector[i64];
    mut flags:  i64;
    mut ctx:    i64;                 // the AT_ bits its assertions ask about
    mut first:  bool;                // leftmost-first from any start; else the longest from one
    mut retry:  i64;                 // RETRY if an attempt may start at any byte, else 0
    mut table:  vector::vector[u8];  // ROW u32 entries a state
    mut lists:  vector::vector[i64]; // every state's [context, pc ...]
    mut offs:   vector::vector[i64]; // where each state's list starts, and the end
    mut index:  vector::vector[i64]; // hash table: state + 1, or 0
    mut starts: vector::vector[i64]; // the start row for each context, or -1
    mut next:   vector::vector[i64]; // the list being made
    mut stack:  vector::vector[i64];
    mut seen:   vector::vector[i64]; // per pc: the last step that followed it
    mut added:  vector::vector[i64]; // per pc: the last step that listed it
    mut gen:    i64;
    mut home:   i64;                 // where an attempt begins
    mut lit:    literal::needle;     // a text every match holds (forward only)

    op states[self: dfa] return[i64] {
        return self.offs.count[] - 1;
    }

    op deinit[self: dfa] {
        self.table.deinit[];
        self.lists.deinit[];
        self.offs.deinit[];
        self.index.deinit[];
        self.starts.deinit[];
        self.next.deinit[];
        self.stack.deinit[];
        self.seen.deinit[];
        self.added.deinit[];
        self.lit.deinit[];
    }
}

func words[] return[vector::vector[i64]] {
    return vector::vector_new[i64][heap::default_allocator[]];
}

// n times x
func fill[v: vector::vector[i64], n: i64, x: i64] {
    reserve[v, n];
    @unsafe {
        over[i = 0 until n] {
            set deref[raw_at[v.data +% i *% 8], i64] = x;
        };
    };
    set v.len = n;
}

func reserve[v: vector::vector[i64], n: i64] {
    match v.reserve[n] {
        Ok[c] => {},
        Err[e] => { panic["regex: out of memory"]; },
    };
}

// v.push[x], with the common case (there is room) done here
func add[v: vector::vector[i64], x: i64] {
    @unsafe {
        if[v.len < v.cap] {
            set deref[raw_at[v.data +% v.len *% 8], i64] = x;
            set v.len                                    = v.len +% 1;
            return;
        };
    };
    match v.push[x] {
        Ok[i] => {},
        Err[e] => { panic["regex: out of memory"]; },
    };
}

// an automaton not made yet: it holds no memory
func blank[] return[dfa] {
    return dfa[
        prog = words[],
        cls = words[],
        flags = 0,
        ctx = 0,
        first = false,
        retry = 0,
        table = vector::vector_new[u8][heap::default_allocator[]],
        lists = words[],
        offs = words[],
        index = words[],
        starts = words[],
        next = words[],
        stack = words[],
        seen = words[],
        added = words[],
        gen = 0,
        home = 0,
        lit = literal::none[],
    ];
}

// an automaton for prog; it borrows both vectors
func dfa_new[prog: vector::vector[i64], cls: vector::vector[i64], flags: i64, first: bool] return[dfa] {
    expr n  = prog.count[] / 3;
    mut ctx = 0;
    over[pc = 0 until n] {
        expr o = prog.get[pc * 3];
        if[o == program::OP_BOL] {
            set ctx = ctx | AT_EDGE;
            if[(flags & program::MULTILINE) != 0] {
                set ctx = ctx | AT_NEWLINE;
            };
        } elif[o == program::OP_WORDB || o == program::OP_NWORD] {
            set ctx = ctx | AT_WORD;
        };
    };
    // ^... without MULTILINE matches at the start of the text or not at all
    expr anchored = prog.get[0] == program::OP_BOL && (flags & program::MULTILINE) == 0;
    mut retry     = 0;
    if[first && !anchored] {
        set retry = RETRY;
    };
    mut d       = blank[];
    set d.prog  = prog;
    set d.cls   = cls;
    set d.flags = flags;
    set d.ctx   = ctx;
    set d.first = first;
    set d.retry = retry;
    set d.home  = settle[prog, 0];
    if[retry != 0] {
        set d.lit = literal::required[prog, cls, flags, words[], words[]];
    };
    fill[d.seen, n, 0];
    fill[d.added, n, 0];
    reset[d];
    return d;
}

// forget every state
func reset[d: dfa] {
    d.table.clear[];
    d.lists.clear[];
    d.offs.clear[];
    add[d.offs, 0];
    fill[d.index, 64, 0];
    fill[d.starts, 8, 0 - 1];
}

// the AT_ bits of byte c that this automaton's assertions ask about
func context[d: dfa, c: i64] return[i64] {
    mut x = 0;
    if[c == program::EDGE] {
        set x = AT_EDGE;
    } elif[c == program::NEWLINE] {
        set x = AT_NEWLINE;
    } elif[(d.ctx & AT_WORD) != 0 && program::is_word[c]] {
        set x = AT_WORD;
    };
    return x & d.ctx;
}

// a byte that looks to an assertion like the one a context came from
func context_byte[x: i64] return[i64] {
    if[x == AT_EDGE] { return program::EDGE; };
    if[x == AT_NEWLINE] { return program::NEWLINE; };
    if[x == AT_WORD] { return 97; };
    return 32;
}

// ---- states -------------------------------------------------------------

// the hash of the list in d.next
func hash_next[d: dfa] return[i64] {
    mut h: u64 = 14695981039346656037;
    over[i = 0 until d.next.count[]] {
        set h = (h ^^ (d.next.get[i] as[truncate, u64])) *% 1099511628211;
    };
    return ((h ^^ (h >> 29)) & 4611686018427387903) as i64;
}

func same_list[d: dfa, st: i64] return[bool] {
    expr a = d.offs.get[st];
    expr n = d.offs.get[st + 1] - a;
    if[n != d.next.count[]] {
        return false;
    };
    over[i = 0 until n] {
        if[d.lists.get[a + i] != d.next.get[i]] {
            return false;
        };
    };
    return true;
}

// where state st (or the free slot for hash h) is in the index
func probe[d: dfa, h: i64] return[i64] {
    expr mask = d.index.count[] - 1;
    mut i     = h & mask;
    limit[d.index.get[i] != 0 && !same_list[d, d.index.get[i] - 1]] {
        set i = (i + 1) & mask;
    };
    return i;
}

func grow_index[d: dfa] {
    expr old    = d.index;
    set d.index = words[];
    fill[d.index, old.count[] * 2, 0];
    expr mask = d.index.count[] - 1;
    over[st = 0 until d.states[]] {
        // the hash of a listed state: read it back through d.next's form
        mut h: u64 = 14695981039346656037;
        over[k = d.offs.get[st] until d.offs.get[st + 1]] {
            set h = (h ^^ (d.lists.get[k] as[truncate, u64])) *% 1099511628211;
        };
        mut i = ((h ^^ (h >> 29)) & 4611686018427387903) as i64 & mask;
        limit[d.index.get[i] != 0] {
            set i = (i + 1) & mask;
        };
        d.index.put[i, st + 1];
    };
    old.deinit[];
}

// the row of the state whose list is d.next, made if it is new
func intern[d: dfa] return[i64] {
    mut at = probe[d, hash_next[d]];
    if[d.index.get[at] != 0] {
        return (d.index.get[at] - 1) * ROW;
    };
    if[d.states[] >= MAX_STATES] {
        reset[d];
        set at = probe[d, hash_next[d]];
    };
    expr st = d.states[];
    over[i = 0 until d.next.count[]] {
        add[d.lists, d.next.get[i]];
    };
    add[d.offs, d.lists.count[]];
    d.index.put[at, st + 1];
    match d.table.reserve[(st + 1) * ROW_BYTES] {
        Ok[n] => {},
        Err[e] => { panic["regex: out of memory"]; },
    };
    set d.table.len = (st + 1) * ROW_BYTES;
    @unsafe {
        expr row = d.table.data + st * ROW_BYTES;
        // two entries at a step
        over[c = 0 until ROW / 2] {
            set deref[raw_at[row +% c *% 8], i64] = 0 - 1;
        };
    };
    if[(st + 1) * 2 > d.index.count[]] {
        grow_index[d];
    };
    return st * ROW;
}

// the first position from pc on that is not a jump or a save
func settle[prog: vector::vector[i64], pc0: i64] return[i64] {
    mut pc = pc0;
    limit {
        expr o = prog.get[pc * 3];
        if[o == program::OP_JMP] {
            set pc += prog.get[pc * 3 + 1];
        } elif[o == program::OP_SAVE] {
            set pc += 1;
        } else {
            break;
        };
    };
    return pc;
}

// list position pc in d.next, once a step
func list[d: dfa, pc0: i64] {
    expr pc = settle[d.prog, pc0];
    if[d.added.get[pc] != d.gen] {
        d.added.put[pc, d.gen];
        add[d.next, pc];
    };
}

// the row to start in after byte prev
func start_row[d: dfa, prev: i64] return[i64] {
    expr x   = context[d, prev];
    expr old = d.starts.get[x];
    if[old >= 0] {
        return old;
    };
    set d.gen += 1;
    d.next.clear[];
    add[d.next, x | d.retry];
    list[d, 0];
    expr row = intern[d];
    d.starts.put[x, row];
    return row;
}

// Make the entry for byte c in row: follow every position of the state, in
// order, over byte c.
func step[d: dfa, row: i64, c: i64] return[i64] {
    expr st   = row / ROW;
    expr from = d.offs.get[st];
    expr end  = d.offs.get[st + 1];
    expr head = d.lists.get[from];
    expr prev = context_byte[head & ~RETRY];
    set d.gen += 1;
    d.next.clear[];
    add[d.next, context[d, c]];
    mut matched = false;
    mut k       = from + 1;
    limit[k < end && !(matched && d.first)][k += 1] {
        d.stack.clear[];
        add[d.stack, d.lists.get[k]];
        limit[d.stack.count[] > 0] {
            expr pc = d.stack.pop[];
            if[d.seen.get[pc] == d.gen] {
                continue;
            };
            d.seen.put[pc, d.gen];
            expr o = d.prog.get[pc * 3];
            expr x = d.prog.get[pc * 3 + 1];
            if[o == program::OP_SPLIT] {
                add[d.stack, pc + d.prog.get[pc * 3 + 2]];
                add[d.stack, pc + x];
            } elif[o == program::OP_JMP] {
                add[d.stack, pc + x];
            } elif[o == program::OP_SAVE] {
                add[d.stack, pc + 1];
            } elif[o == program::OP_MATCH] {
                set matched = true;
                if[d.first] {
                    break; // every attempt after this one is less preferred
                };
            } elif[o >= program::OP_BOL && o <= program::OP_NWORD] {
                if[program::holds[o, prev, c, d.flags]] {
                    add[d.stack, pc + 1];
                };
            } elif[takes[d, o, x, c]] {
                list[d, pc + 1];
            };
        };
    };
    if[(head & RETRY) != 0 && !matched && c != program::EDGE] {
        list[d, 0];
        d.next.put[0, d.next.get[0] | RETRY];
    };
    mut to = DEAD;
    if[d.next.count[] > 1] {
        expr before = d.states[];
        set to      = intern[d];
        if[matched] {
            set to = to | SEEN;
        } elif[d.next.count[] == 2 && d.next.get[0] >= RETRY && d.next.get[1] == d.home && d.lit.text.count[] > 0] {
            set to = to | HOME;
        };
        if[d.states[] < before] {
            return to; // the table was dropped, row with it
        };
    } elif[matched] {
        set to = DEAD_SEEN;
    };
    @unsafe {
        set deref[raw_at[d.table.data + (row + c) * 4], u32] = to as u32;
    };
    return to;
}

// does instruction [o, x] consume byte c?
func takes[d: dfa, o: i64, x: i64, c: i64] return[bool] {
    if[c == program::EDGE] {
        return false;
    };
    if[o == program::OP_CHAR] {
        return c == x;
    };
    if[o == program::OP_ANY] {
        return c != program::NEWLINE || (d.flags & program::DOTALL) != 0;
    };
    return ((d.cls.get[x * 4 + (c >> 6)] >> (c & 63)) & 1) == 1;
}

// the entry for byte c in row
func entry[d: dfa, row: i64, c: i64] return[i64] {
    @unsafe {
        expr to = deref[raw_at[d.table.data + (row + c) * 4], u32] as i64;
        if[to != UNKNOWN] {
            return to;
        };
    };
    return step[d, row, c];
}

// ---- running ------------------------------------------------------------

// the entry of row for the byte at address at, in the table at tab
// unsafe: row must be a row of the table and at the address of a readable byte
private isolated @unsafe func follow[tab: i64, row: i64, at: i64] return[i64] {
    return deref[raw_at[tab +% (row +% deref[raw_at[at], u8] as i64) *% 4], u32] as i64;
}

// The end of the leftmost, preferred match that starts at or after `from` in
// the n bytes at text, or -1.
// unsafe: text must be the address of n readable bytes
internal @unsafe func find_end[d: dfa, text: i64, n: i64, from: i64] return[i64] {
    mut at     = from;
    mut hit    = 0 - 1; // the first place of the literal, not before an earlier `at`
    mut lead   = from;  // and the earliest start of a match that holds it
    mut end    = 0 - 1;
    expr skips = d.lit.text.count[] > 0;
    if[skips] {
        set hit = literal::find[d.lit, text, n, at];
        if[hit < 0] {
            return end;
        };
        set lead = literal::earliest[d.lit, text, at, hit];
        set at   = lead;
    };
    mut row = start_row[d, byte_at[text, n, at - 1]];
    mut tab = d.table.data;
    limit[at < n] {
        // four bytes a turn while all they do is lead from state to state
        limit[at +% 4 <= n] {
            expr a = follow[tab, row, text +% at];
            if[a >= HOME] {
                break;
            };
            expr b = follow[tab, a, text +% at +% 1];
            if[b >= HOME] {
                set row = a;
                set at  = at +% 1;
                break;
            };
            expr c = follow[tab, b, text +% at +% 2];
            if[c >= HOME] {
                set row = b;
                set at  = at +% 2;
                break;
            };
            expr e = follow[tab, c, text +% at +% 3];
            if[e >= HOME] {
                set row = c;
                set at  = at +% 3;
                break;
            };
            set row = e;
            set at  = at +% 4;
        };
        if[at == n] {
            break;
        };
        expr c   = deref[raw_at[text +% at], u8] as i64;
        mut next = deref[raw_at[tab +% (row +% c) *% 4], u32] as i64;
        if[next >= HOME] {
            if[next == UNKNOWN] {
                set next = step[d, row, c];
                set tab  = d.table.data;
            };
            if[next == DEAD] {
                return end;
            };
            if[next == DEAD_SEEN] {
                return at;
            };
            if[next >= SEEN] {
                set end  = at;
                set next = next - SEEN;
            } elif[next >= HOME] {
                set next = next - HOME;
                // no attempt is open: skip to where the next match can start
                expr to = at +% 1;
                if[hit < to] {
                    set hit = literal::find[d.lit, text, n, to];
                    if[hit < 0] {
                        return end;
                    };
                    set lead = literal::earliest[d.lit, text, to, hit];
                };
                if[lead > to] {
                    set at  = lead;
                    set row = start_row[d, byte_at[text, n, at - 1]];
                    set tab = d.table.data;
                    continue;
                };
            };
        };
        set row = next;
        set at  = at +% 1;
    };
    expr last = entry[d, row, program::EDGE];
    if[last != DEAD && last >= SEEN] {
        return n;
    };
    return end;
}

// The furthest start, not before `from`, of a match that ends at `end`: d is
// the automaton of the reversed pattern. -1 if there is none.
// unsafe: text must be the address of n readable bytes
internal @unsafe func find_start[d: dfa, text: i64, n: i64, from: i64, end: i64] return[i64] {
    mut row   = start_row[d, byte_at[text, n, end]];
    mut start = 0 - 1;
    mut at    = end;
    limit[at > from] {
        mut to = follow[d.table.data, row, text +% at -% 1];
        if[to < HOME] {
            set row = to;
            set at  = at -% 1;
            continue;
        };
        if[to == UNKNOWN] {
            set to = step[d, row, deref[raw_at[text +% at -% 1], u8] as i64];
        };
        if[to == DEAD] {
            return start;
        };
        if[to == DEAD_SEEN] {
            return at;
        };
        if[to >= SEEN] {
            set start = at;
            set row   = to - SEEN;
        } else {
            set row = to;
        };
        set at -= 1;
    };
    expr to = entry[d, row, byte_at[text, n, from - 1]];
    if[to != DEAD && to >= SEEN] {
        return from;
    };
    return start;
}

// byte i of the text, or EDGE outside it
// unsafe: text must be the address of n readable bytes
internal @unsafe func byte_at[text: i64, n: i64, i: i64] return[i64] {
    if[i < 0 || i >= n] {
        return program::EDGE;
    };
    return deref[raw_at[text + i], u8] as i64;
}
