/*
 * std/comp/tree — a match finder that tells, for each position, the nearest
 * match of every length there is one of. For the encoders that weigh all of
 * them against each other; std/comp/matcher is for those that take what looks
 * best.
 *
 * The positions with the same four bytes are in a binary tree, sorted by what
 * follows them, the latest one on top. Looking for a new position splits the
 * tree in two on the way down, what is less and what is greater, and these
 * become its children. Two small tables have the latest position with the
 * same two and three bytes.
 *
 * All of it is in one slice of u32 the caller owns:
 *
 *   by two bytes | by three | by four | children, two for each of the window
 *
 * Positions are stored + 1; 0 is none.
 */

mode[functional];

use[std::core::integers];
use[fetch_row from std::comp::rows];
use[if_less, peek32, peek64 from std::comp::wire];
use[raw_at from std::core::memory];

private const PAIRS_LOG: i64   = 10;
private const TRIPLES_LOG: i64 = 15;
private const MIN_LOG: i64     = 12;

// how many positions ahead memory is asked for
private const FAR_AHEAD: i64 = 10;
private const AHEAD: i64     = 4;

// the longest match told of, and so the most matches at one position
const MOST: i64 = 273;

store Tree {
    src:       slice[u8];
    pairs:     mut slice[u32];
    triples:   mut slice[u32];
    heads:     mut slice[u32];
    children:  mut slice[u32];
    log:       i64;             // the window's
    head_log:  i64;
    nice:      i64;             // matches are followed this far
    depth:     i64;             // and trees this deep
    mut next:  i64;             // the first position not in a tree yet
    mut count: i64;             // of the matches at the last one ...
    mut lens:  array[u32, 280]; // ... longer and
    mut dists: array[u32, 280]; // farther each time
}

/*
 * Find the matches at `next` and put it in its tree. With T u8
 * it is only put there.
 */
internal func tree_step[T][tree: Tree] {
    expr at        = tree.next;
    expr n         = tree.src.len as i64;
    set tree.count = 0;
    set tree.next  = at + 1;
    expr stop      = if_less[n - at, tree.nice];
    if[at < 0 || stop < 4] { return; };
    @unsafe {
        expr src_at   = bitcast[addr[tree.src[0]], i64];
        expr child_at = bitcast[addr[tree.children[0]], i64];
        expr lens_at  = bitcast[addr[tree.lens[0]], i64];
        expr dists_at = bitcast[addr[tree.dists[0]], i64];
        expr here     = src_at +% at;
        expr window   = (1 as i64) << tree.log;
        expr mask     = window -% 1;
        expr word     = peek32[here];
        expr slot2 = raw_at[bitcast[
            addr[tree.pairs[0]],
            i64,
        ] +% ((((word << 16) *% 0x9e3779b1) >> ((32 - PAIRS_LOG) as u32)) as i64) *% 4];
        expr slot3 = raw_at[bitcast[
            addr[tree.triples[0]],
            i64,
        ] +% ((((word << 8) *% 0x9e3779b1) >> ((32 - TRIPLES_LOG) as u32)) as i64) *% 4];
        expr slot4 = raw_at[bitcast[
            addr[tree.heads[0]],
            i64,
        ] +% (((word *% 0x9e3779b1) >> ((32 -% tree.head_log) as u32)) as i64) *% 4];
        expr mark             = ((at +% 1) & 0xffffffff) as u32;
        mut near              = at +% 1 -% (deref[slot2, u32] as i64);
        expr near3            = at +% 1 -% (deref[slot3, u32] as i64);
        mut other             = deref[slot4, u32] as i64;
        set deref[slot2, u32] = mark;
        set deref[slot3, u32] = mark;
        set deref[slot4, u32] = mark;
        if[at +% FAR_AHEAD +% 4 <= n] {
            // the trees of the positions after this one: first the way in,
            // later the node on top and the bytes it stands for
            expr heads_at = bitcast[addr[tree.heads[0]], i64];
            expr by       = (32 -% tree.head_log) as u32;
            expr later    = heads_at +% (((peek32[here +% FAR_AHEAD] *% 0x9e3779b1) >> by) as i64) *% 4;
            expr top = deref[
                raw_at[heads_at +% (((peek32[here +% AHEAD] *% 0x9e3779b1) >> by) as i64) *% 4],
                u32,
            ] as i64;
            expr triple = bitcast[
                addr[tree.triples[0]],
                i64,
            ] +% ((((peek32[here +% FAR_AHEAD] << 8) *% 0x9e3779b1) >> ((32 - TRIPLES_LOG) as u32)) as i64) *% 4;
            fetch_row[triple, later, later];
            fetch_row[later, child_at +% (((top -% 1) & mask) << 3), src_at +% top];
        };
        mut best: i64  = 1;
        mut count: i64 = 0;
        if[T != u8] {
            expr far = if_less[at, mask]; // no match is farther back
            if[near <= far && ((peek32[here -% near] ^^ word) & 0xffff) == 0] {
                set best                         = 2;
                set deref[raw_at[lens_at], u32]  = 2;
                set deref[raw_at[dists_at], u32] = near as u32;
                set count                        = 1;
            };
            if[near3 != near && near3 <= far && ((peek32[here -% near3] ^^ word) & 0xffffff) == 0] {
                set best                                         = 3;
                set near                                         = near3;
                set deref[raw_at[lens_at +% (count << 2)], u32]  = 3;
                set deref[raw_at[dists_at +% (count << 2)], u32] = near3 as u32;
                set count                                        = count +% 1;
            };
            if[count > 0] {
                // it may go on
                limit[best < stop && deref[raw_at[here +% best], u8] == deref[raw_at[here +% best -% near], u8]] { set best = best +% 1; };
                set deref[raw_at[lens_at +% ((count -% 1) << 2)], u32] = best as u32;
            };
            if[best < 3] { set best = 3; };
        };

        expr mine         = child_at +% ((at & mask) << 3);
        mut less          = mine;      // where what sorts before goes
        mut more          = mine +% 4; // and what sorts after
        mut less_len: i64 = 0;         // at least this much of it is equal
        mut more_len: i64 = 0;
        // so far a whole word can be read, and what is past `stop` does not count
        expr safe   = if_less[n -% at, stop +% 8];
        mut tries   = tree.depth;
        expr limit_ = if_less[at +% 1, window]; // of the distance
        limit {
            expr d = at +% 1 -% other;
            if[d >= limit_ || tries == 0] {
                set deref[raw_at[less], u32] = 0;
                set deref[raw_at[more], u32] = 0;
                break;
            };
            set tries = tries -% 1;
            expr pair = child_at +% (((other -% 1) & mask) << 3);
            mut len   = less_len;
            if[more_len < len] { set len = more_len; };
            expr there = here -% d;
            // eight at a time while there are as many
            limit {
                if[len +% 8 > safe] {
                    limit[len < stop && deref[raw_at[there +% len], u8] == deref[raw_at[here +% len], u8]] { set len = len +% 1; };
                    break;
                };
                expr diff = peek64[there +% len] ^^ peek64[here +% len];
                if[diff != 0] {
                    set len = len +% (integers::ctz[diff] >> 3);
                    break;
                };
                set len = len +% 8;
                if[len >= stop] { break; };
            };
            if[len > stop] { set len = stop; };
            if[T != u8 && len > best] {
                set best                                         = len;
                set deref[raw_at[lens_at +% (count << 2)], u32]  = len as u32;
                set deref[raw_at[dists_at +% (count << 2)], u32] = d as u32;
                set count                                        = count +% 1;
            };
            if[len == stop] {
                set deref[raw_at[less], u32] = deref[raw_at[pair], u32];
                set deref[raw_at[more], u32] = deref[raw_at[pair +% 4], u32];
                break;
            };
            if[deref[raw_at[there +% len], u8] < deref[raw_at[here +% len], u8]] {
                set deref[raw_at[less], u32] = (other & 0xffffffff) as u32;
                set less                     = pair +% 4;
                set other                    = deref[raw_at[less], u32] as i64;
                set less_len                 = len;
            } else {
                set deref[raw_at[more], u32] = (other & 0xffffffff) as u32;
                set more                     = pair;
                set other                    = deref[raw_at[more], u32] as i64;
                set more_len                 = len;
            };
        };
        set tree.count = count;
    };
}

// what a window of 2^log takes
private func tree_need[log: i64] return[i64] {
    return (1 << PAIRS_LOG) + (1 << TRIPLES_LOG) + (1 << (log - 1)) + (2 << log);
}

// the work that lets a tree look back over all of n bytes, 2^max_log at most
func tree_work[n: i64, max_log: i64] return[i64] {
    mut log = MIN_LOG;
    limit[log < max_log && (1 << log) < n] { set log += 1; };
    return tree_need[log];
}

// The window work has room for, as a power of two; 0 if it has for none.
func tree_log[work: i64, n: i64, max_log: i64] return[i64] {
    if[tree_need[MIN_LOG] > work] { return 0; };
    mut log = MIN_LOG;
    limit[log < max_log && (1 << log) < n && tree_need[log + 1] <= work] { set log += 1; };
    return log;
}

// work must hold tree_work's entries for 2^log bytes
func tree_new[src: slice[u8], work: mut slice[u32], log: i64, nice: i64, depth: i64] return[Tree from src, work] {
    expr a = 1 << PAIRS_LOG;
    expr b = a + (1 << TRIPLES_LOG);
    expr c = b + (1 << (log - 1));
    expr d = c + (2 << log);
    // the children are written before they are read
    over[i = 0 until c] { set work[i] = 0; };
    return Tree[
        src = src,
        pairs = work[0 until a],
        triples = work[a until b],
        heads = work[b until c],
        children = work[c until d],
        log = log,
        head_log = log - 1,
        nice = if_less[nice, MOST],
        depth = depth,
        next = 0,
        count = 0,
    ];
}

// one that finds nothing
func no_tree[src: slice[u8], work: mut slice[u32]] return[Tree from src, work] {
    return Tree[
        src = src,
        pairs = work[0 until 0],
        triples = work[0 until 0],
        heads = work[0 until 0],
        children = work[0 until 0],
        log = 0,
        head_log = 0,
        nice = 0,
        depth = 0,
        next = 0,
        count = 0,
    ];
}
