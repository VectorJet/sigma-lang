/*
 * std/comp/lzma/optimal — the parse of the LZMA encoder's higher levels: of
 * all the ways through the next stretch of the input the one that takes the
 * fewest bits, going by what the coder's probabilities are right now.
 *
 * Every position of the stretch is a node, and has the cheapest way to it
 * found so far. Going from node to node in order, each one offers the nodes
 * after it what it can reach: by a literal, by the last four distances at
 * every length they work for, and by the nearest match of every length. The
 * state of the coder at a node follows from the way there, so it is only
 * known for the cheapest. To make up for that, a match or a literal that is
 * followed by the latest distance once more is offered as one step as well.
 *
 * Prices are in 16ths of a bit.
 */

mode[functional];

use[std::comp::lzma];
use[Tree, no_tree, tree_new, tree_step from std::comp::tree];
use[if_less, match_len from std::comp::wire];
use[std::core::integers];
use[raw_at from std::core::memory];

const NODES: i64             = 4096;
private const LAST_NODE: i64 = 3500; // no step is longer than 2 * 273 + 1
private const NODE: i64      = 40;   // bytes of one, see `at_`

// a node, ten words: the price, then the step that leads here ...
private const AT_LEN: i64   = 4;  // ... a literal if 1 and ...
private const AT_DIST: i64  = 8;  // ... this is 0
private const AT_AGAIN: i64 = 12; // then a literal and so much at the latest distance, if not 0
private const AT_STATE: i64 = 16; // what the coder's would be here
private const AT_REPS: i64  = 20; // and the four distances
private const NO_WAY: u32   = 0x3fffffff;

// the prices are worked out anew after so many symbols
private const STALE: i64 = 400;

// nodes, and the way through them in pairs of length and distance
const PARSER_WORK: i64 = 51200;

store Parser {
    tree:          Tree;
    nodes:         mut slice[u32];
    way:           mut slice[u32];
    mut first:     i64;              // the pairs of `way` still to be coded
    mut last:      i64;
    sure:          u32;              // how much cheaper than a node the next has to be for no steps from it to be looked for
    mut age:       i64;              // symbols since the prices were worked out
    mut bit_price: array[u32, 128];  // of a bit by its probability / 16
    mut lens:      array[u32, 1088]; // of a match length - 2: 272 a position
    mut rep_lens:  array[u32, 1088];
    mut slots:     array[u32, 256];  // of a distance slot by length class
    mut near:      array[u32, 512];  // of a distance - 1 under 128, the same
    mut align:     array[u32, 16];

    // the price of a bit
    private op bit[self: Parser, p: u16, b: i64] return[u32] {
        if[b == 0] { return self.bit_price[(p >> 4) as i64]; };
        return self.bit_price[((2047 - p) >> 4) as i64];
    }

    private op refresh_lens[self: Parser, prob: slice[u16], base_at: i64, repeated: bool] {
        mut high: array[u32, 512];
        over[m = 1 until 256] {
            over[b = 0 until 2] { set high[m * 2 + b] = high[m] + self.bit[prob[base_at + LENGTH_HIGH + m], b]; };
        };
        over[ps = 0 until 4] {
            mut out: array[u32, 272];
            expr low    = self.bit[prob[base_at], 0];
            expr middle = self.bit[prob[base_at], 1] + self.bit[prob[base_at + 1], 0];
            expr long   = self.bit[prob[base_at], 1] + self.bit[prob[base_at + 1], 1];
            mut a: array[u32, 16];
            mut c: array[u32, 16];
            over[m = 1 until 8] {
                over[b = 0 until 2] {
                    set a[m * 2 + b] = a[m] + self.bit[prob[base_at + LENGTH_LOW + ps * 8 + m], b];
                    set c[m * 2 + b] = c[m] + self.bit[prob[base_at + LENGTH_MIDDLE + ps * 8 + m], b];
                };
            };
            over[k = 0 until 8] {
                set out[k]     = low + a[8 + k];
                set out[8 + k] = middle + c[8 + k];
            };
            over[k = 0 until 256] { set out[16 + k] = long + high[256 + k]; };
            if[repeated] {
                over[k = 0 until 272] { set self.rep_lens[ps * 272 + k] = out[k]; };
            } else {
                over[k = 0 until 272] { set self.lens[ps * 272 + k] = out[k]; };
            };
        };
    }

    private op refresh[self: Parser, prob: slice[u16]] {
        self.refresh_lens[prob, LENGTH, false];
        self.refresh_lens[prob, REP_LENGTH, true];
        over[k = 0 until 16] {
            mut m: i64     = 1;
            mut price: u32 = 0;
            over[i = 0 until 4] {
                expr b = (k >> i) & 1;
                set price += self.bit[prob[ALIGN + m], b];
                set m = m * 2 + b;
            };
            set self.align[k] = price;
        };
        // the low bits of middling distances, the same for all classes
        mut low: array[u32, 128];
        over[d = 4 until 128] {
            expr high      = 63 - integers::clz[d as u64];
            expr slot      = high * 2 + ((d >> (high - 1)) & 1);
            expr n         = high - 1;
            expr first     = (2 | (slot & 1)) << n;
            mut m: i64     = 1;
            mut price: u32 = 0;
            over[i = 0 until n] {
                expr b = ((d - first) >> i) & 1;
                set price += self.bit[prob[SPECIAL + first - slot + m], b];
                set m = m * 2 + b;
            };
            set low[d] = price;
        };
        over[class = 0 until 4] {
            mut tree: array[u32, 128];
            over[m = 1 until 64] {
                over[b = 0 until 2] { set tree[m * 2 + b] = tree[m] + self.bit[prob[SLOT + class * 64 + m], b]; };
            };
            over[d = 0 until 128] {
                mut slot = d;
                if[d >= 4] {
                    expr high = 63 - integers::clz[d as u64];
                    set slot  = high * 2 + ((d >> (high - 1)) & 1);
                };
                set self.near[class * 128 + d] = tree[64 + slot] + low[d];
            };
            // those above have bits that cost one each, too
            over[slot = 0 until 64] {
                mut price = tree[64 + slot];
                if[slot >= 14] { set price += (((slot >> 1) - 5) * 16) as u32; };
                set self.slots[class * 64 + slot] = price;
            };
        };
        set self.age = 0;
    }

    /*
     * Find the way through the next stretch, from src[start] on, where the
     * coder has this state, these last distances and these probabilities.
     * `way` has at least one step then.
     */
    op plan[self: Parser, prob: slice[u16], state: i64, reps: array[i64, 4], start: i64] {
        if[self.age >= STALE] { self.refresh[prob]; };
        expr src   = self.tree.src;
        expr total = src.len as i64;
        if[(prob.len as i64) < MODEL_SIZE || start < 0 || start >= total || state < 0 || state > 11 || (self.nodes.len as i64) < NODES * 10] { halt; };
        over[k = 0 until 4] { if[reps[k] < 1 || reps[k] > 0x7fffffff] { halt; }; };
        mut i: i64         = 0; // the node looked at
        mut end: i64       = 0; // the last one reached
        mut last_len: i64  = 0; // a step so long that nothing else is worth a look
        mut last_dist: i64 = 0;
        @unsafe {
            expr src_at                                 = bitcast[addr[src[0]], i64];
            expr node_at                                = bitcast[addr[self.nodes[0]], i64];
            expr prob_at                                = bitcast[addr[prob[0]], i64];
            expr bits_at                                = bitcast[addr[self.bit_price[0]], i64];
            expr lens_at                                = bitcast[addr[self.lens[0]], i64];
            expr reps_at                                = bitcast[addr[self.rep_lens[0]], i64];
            expr found_at                               = bitcast[addr[self.tree.lens[0]], i64];
            expr dists_at                               = bitcast[addr[self.tree.dists[0]], i64];
            set deref[raw_at[node_at], u32]             = 0;
            set deref[raw_at[node_at +% AT_STATE], u32] = state as u32;
            over[k = 0 until 4] { set deref[
                raw_at[node_at +% AT_REPS +% k *% 4],
                u32,
            ] = (reps[k] & 0xffffffff) as u32; };
            limit {
                expr node = node_at +% i *% NODE;
                if[i > 0] {
                    if[i == end || i >= LAST_NODE] { break; };
                    arrive[node];
                };
                expr at    = start +% i;
                expr here  = src_at +% at;
                expr room  = total -% at;
                expr s     = deref[raw_at[node +% AT_STATE], u32] as i64;
                expr price = deref[raw_at[node], u32];
                expr ps    = at & 3;
                if[i < end && deref[raw_at[node +% NODE], u32] +% self.sure <= price] {
                    // the way on is as good as free: nothing better starts here
                    tree_step[u8][self.tree];
                    set i = i +% 1;
                    continue;
                };
                tree_step[u16][self.tree];
                expr count = self.tree.count;
                expr nice  = self.tree.nice;

                // a long match is taken as it is
                mut longest: i64 = 0;
                if[count > 0] { set longest = deref[raw_at[found_at +% ((count -% 1) << 2)], u32] as i64; };
                mut rep_len: array[i64, 4];
                mut two: u16 = 0; // the next two bytes
                if[room >= 2] { set two = deref[raw_at[here], u16]; };
                mut best_rep: i64 = 0;
                expr stop         = at +% if_less[room, MAX_MATCH];
                over[k = 0 until 4] {
                    expr d     = deref[raw_at[node +% AT_REPS +% k *% 4], u32] as i64;
                    mut l: i64 = 0;
                    if[d <= at && room >= 2 && deref[raw_at[here -% d], u16] == two] {
                        set l = match_len[src, at -% d, at, stop];
                    };
                    set rep_len[k] = l;
                    if[l > rep_len[best_rep]] { set best_rep = k; };
                };
                if[rep_len[best_rep] >= nice] {
                    set last_len  = rep_len[best_rep];
                    set last_dist = deref[raw_at[node +% AT_REPS +% best_rep *% 4], u32] as i64;
                    break;
                };
                if[longest >= nice] {
                    set last_dist = deref[raw_at[dists_at +% ((count -% 1) << 2)], u32] as i64;
                    set last_len  = match_len[src, at -% last_dist, at, stop];
                    break;
                };

                // the nodes a step from here can reach
                mut reach = longest;
                if[rep_len[best_rep] > reach] { set reach = rep_len[best_rep]; };
                set reach = if_less[i +% if_less[reach +% 1, room], NODES -% 1];
                if[reach < i +% 1] { set reach = i +% 1; };
                limit[end < reach] {
                    set end                                        = end +% 1;
                    set deref[raw_at[node_at +% end *% NODE], u32] = NO_WAY;
                };

                // one byte
                expr r0        = deref[raw_at[node +% AT_REPS], u32] as i64;
                expr c         = deref[raw_at[here], u8] as i64;
                mut other: i64 = 0 - 1;
                if[r0 <= at] { set other = deref[raw_at[here -% r0], u8] as i64; };
                expr match_p    = deref[raw_at[prob_at +% ((IS_MATCH +% s *% 16 +% ps) << 1)], u16] as i64;
                expr rep_p      = deref[raw_at[prob_at +% ((IS_REP +% s) << 1)], u16] as i64;
                expr rep0_p     = deref[raw_at[prob_at +% ((IS_REP0 +% s) << 1)], u16] as i64;
                expr long_p     = deref[raw_at[prob_at +% ((REP0_LONG +% s *% 16 +% ps) << 1)], u16] as i64;
                expr matched    = price +% deref[raw_at[bits_at +% (((2047 -% match_p) >> 4) << 2)], u32];
                expr repeated   = matched +% deref[raw_at[bits_at +% (((2047 -% rep_p) >> 4) << 2)], u32];
                expr by_rep0    = repeated +% deref[raw_at[bits_at +% ((rep0_p >> 4) << 2)], u32];
                mut before: i64 = 0;
                if[at > 0] { set before = deref[raw_at[here -% 1], u8] as i64; };
                expr plain = price +% deref[raw_at[bits_at +% ((match_p >> 4) << 2)], u32] +%
                    literal_price[prob_at, bits_at, before, c, other, s];
                expr beyond = node +% NODE;
                if[plain < deref[raw_at[beyond], u32]] { offer[beyond, plain, 1, 0, 0]; };
                if[other == c] {
                    expr short = by_rep0 +% deref[raw_at[bits_at +% ((long_p >> 4) << 2)], u32];
                    if[short < deref[raw_at[beyond], u32]] { offer[beyond, short, 1, r0, 0]; };
                } elif[other >= 0 && room > 2] {
                    // a literal, then the latest distance
                    expr more = self.again[prob_at, at +% 1, r0, after_literal[s]];
                    if[more != 0] {
                        expr l = more & 0xffff;
                        expr t = i +% 1 +% l;
                        limit[end < t] {
                            set end                                        = end +% 1;
                            set deref[raw_at[node_at +% end *% NODE], u32] = NO_WAY;
                        };
                        expr sum = plain +% ((more >> 16) as u32);
                        if[sum < deref[raw_at[node_at +% t *% NODE], u32]] { offer[
                            node_at +% t *% NODE,
                            sum,
                            0,
                            0,
                            l,
                        ]; };
                    };
                };
                if[room < 2] {
                    set i = i +% 1;
                    continue;
                };

                // The last four distances, then new ones; each length by the
                // cheapest that has it.
                mut done: i64 = 1; // new ones of up to this length are not worth it
                over[k = 0 until 4] {
                    expr top = if_less[rep_len[k], NODES -% 1 -% i];
                    if[top >= 2] {
                        expr d   = deref[raw_at[node +% AT_REPS +% k *% 4], u32] as i64;
                        mut base = by_rep0 +% deref[raw_at[bits_at +% (((2047 -% long_p) >> 4) << 2)], u32];
                        if[k > 0] {
                            expr p1  = deref[raw_at[prob_at +% ((IS_REP1 +% s) << 1)], u16] as i64;
                            expr p2  = deref[raw_at[prob_at +% ((IS_REP2 +% s) << 1)], u16] as i64;
                            set base = repeated +% deref[raw_at[bits_at +% (((2047 -% rep0_p) >> 4) << 2)], u32];
                            if[k == 1] {
                                set base = base +% deref[raw_at[bits_at +% ((p1 >> 4) << 2)], u32];
                            } else {
                                set base = base +% deref[raw_at[bits_at +% (((2047 -% p1) >> 4) << 2)], u32];
                                if[k == 2] {
                                    set base = base +% deref[raw_at[bits_at +% ((p2 >> 4) << 2)], u32];
                                } else {
                                    set base = base +% deref[raw_at[bits_at +% (((2047 -% p2) >> 4) << 2)], u32];
                                };
                            };
                        } else {
                            set done = top;
                        };
                        expr row = reps_at +% ps *% 1088 -% 8;
                        mut to   = node +% NODE *% 2;
                        over[l = 2 until top + 1] {
                            expr sum = base +% deref[raw_at[row +% (l << 2)], u32];
                            if[sum < deref[raw_at[to], u32]] { offer[to, sum, l, d, 0]; };
                            set to = to +% NODE;
                        };
                        if[rep_len[k] == top] {
                            expr sum = base +% deref[raw_at[row +% (top << 2)], u32];
                            set end  = self.beyond[prob_at, node, end, i, at, sum, top, d, after_match[s, 1]];
                        };
                    };
                };
                if[longest > done] {
                    expr base  = matched +% deref[raw_at[bits_at +% ((rep_p >> 4) << 2)], u32];
                    expr row   = lens_at +% ps *% 1088 -% 8;
                    expr align = bitcast[addr[self.align[0]], i64];
                    expr slots = bitcast[addr[self.slots[0]], i64];
                    expr near  = bitcast[addr[self.near[0]], i64];
                    mut l      = done +% 1;
                    over[k = 0 until count] {
                        expr top = if_less[deref[raw_at[found_at +% (k << 2)], u32] as i64, NODES -% 1 -% i];
                        if[top >= l] {
                            expr d        = deref[raw_at[dists_at +% (k << 2)], u32] as i64;
                            expr v        = d -% 1;
                            mut far: u32  = 0;
                            mut slot: i64 = 0;
                            if[v >= 128] {
                                expr high = 63 -% integers::clz[v as u64];
                                set slot  = high *% 2 +% ((v >> (high -% 1)) & 1);
                                set far   = deref[raw_at[align +% ((v & 15) << 2)], u32];
                            };
                            mut sum: u32 = 0;
                            limit[l <= top] {
                                expr class = if_less[l -% 2, 3];
                                set sum    = base +% deref[raw_at[row +% (l << 2)], u32];
                                if[v < 128] {
                                    set sum = sum +% deref[raw_at[near +% ((class *% 128 +% v) << 2)], u32];
                                } else {
                                    set sum = sum +% far +% deref[raw_at[slots +% ((class *% 64 +% slot) << 2)], u32];
                                };
                                expr to = node +% l *% NODE;
                                if[sum < deref[raw_at[to], u32]] { offer[to, sum, l, d, 0]; };
                                set l = l +% 1;
                            };
                            set end = self.beyond[prob_at, node, end, i, at, sum, top, d, after_match[s, 0]];
                        };
                    };
                };
                set i = i +% 1;
            };

            // back from node i to the first, the steps from the last to the first
            expr way_at   = bitcast[addr[self.way[0]], i64];
            mut out       = (self.way.len as i64) / 2;
            set self.last = out;
            if[last_len > 0] {
                set out                                           = out - 1;
                set deref[raw_at[way_at +% (out << 3)], u32]      = last_len as u32;
                set deref[raw_at[way_at +% (out << 3) +% 4], u32] = last_dist as u32;
            };
            limit[i > 0] {
                expr node  = node_at +% i *% NODE;
                expr len   = deref[raw_at[node +% AT_LEN], u32] as i64;
                expr d     = deref[raw_at[node +% AT_DIST], u32] as i64;
                expr again = deref[raw_at[node +% AT_AGAIN], u32] as i64;
                if[again > 0] {
                    set i                                        = i - again;
                    set out                                      = out - 1;
                    set deref[raw_at[way_at +% (out << 3)], u32] = again as u32;
                    // the latest distance: of this very step, or of the node before
                    if[len > 0] {
                        set deref[raw_at[way_at +% (out << 3) +% 4], u32] = d as u32;
                    } else {
                        set deref[
                            raw_at[way_at +% (out << 3) +% 4],
                            u32,
                        ] = deref[raw_at[node_at +% (i -% 1) *% NODE +% AT_REPS], u32];
                    };
                    set i                                             = i - 1;
                    set out                                           = out - 1;
                    set deref[raw_at[way_at +% (out << 3)], u32]      = 1;
                    set deref[raw_at[way_at +% (out << 3) +% 4], u32] = 0;
                };
                if[len > 0] {
                    set i                                             = i - len;
                    set out                                           = out - 1;
                    set deref[raw_at[way_at +% (out << 3)], u32]      = len as u32;
                    set deref[raw_at[way_at +% (out << 3) +% 4], u32] = d as u32;
                };
            };
            set self.first = out;
        };
        set self.age += self.last - self.first;
        // the match at the end was not walked through
        over[k = 1 until last_len] { tree_step[u8][self.tree]; };
    }

    /*
     * What it takes to go on at src[at] with the latest distance d right after
     * a literal that leaves the coder in this state: how far that goes, and
     * from bit 16 on the price; 0 if it does not.
     */
    // unsafe: prob_at must be that of a whole model
    private @unsafe op again[self: Parser, prob_at: i64, at: i64, d: i64, s: i64] return[i64] {
        expr src  = self.tree.src;
        expr stop = at +% if_less[(src.len as i64) -% at, self.tree.nice];
        if[at +% 2 > stop || d > at] { return 0; };
        expr l = match_len[src, at -% d, at, stop];
        if[l < 2] { return 0; };
        expr ps = at & 3;
        mut sum = self.bit[deref[raw_at[prob_at +% ((IS_MATCH +% s *% 16 +% ps) << 1)], u16], 1];
        set sum = sum +% self.bit[deref[raw_at[prob_at +% ((IS_REP +% s) << 1)], u16], 1];
        set sum = sum +% self.bit[deref[raw_at[prob_at +% ((IS_REP0 +% s) << 1)], u16], 0];
        set sum = sum +% self.bit[deref[raw_at[prob_at +% ((REP0_LONG +% s *% 16 +% ps) << 1)], u16], 1];
        set sum = sum +% self.rep_lens[ps * 272 + l - 2];
        return l | ((sum as i64) << 16);
    }

    /*
     * Offer what is reached from node i, that of src[at], by a match of l at
     * distance d, which makes for price `sum` so far and leaves the coder in
     * state s, then a literal, and then distance d again. Returns the last
     * node reached.
     */
    // unsafe: node must be that of i, with at least all of the match inside src, and prob_at that of a whole model
    private @unsafe op beyond[
        self: Parser,
        prob_at: i64,
        node: i64,
        last: i64,
        i: i64,
        at: i64,
        sum: u32,
        l: i64,
        d: i64,
        s: i64,
    ] return[i64] {
        expr src  = self.tree.src;
        expr next = at +% l; // the literal
        if[next +% 3 > (src.len as i64)] { return last; };
        expr src_at = bitcast[addr[src[0]], i64];
        // most often that is all there is to see
        if[deref[raw_at[src_at +% next +% 1], u8] != deref[raw_at[src_at +% next +% 1 -% d], u8]] { return last; };
        expr more = self.again[prob_at, next +% 1, d, after_literal[s]];
        if[more == 0] { return last; };
        expr t = i +% l +% 1 +% (more & 0xffff);
        if[t >= NODES] { return last; };
        expr ps = next & 3;
        expr literal = literal_price[
            prob_at,
            bitcast[addr[self.bit_price[0]], i64],
            deref[raw_at[src_at +% next -% 1], u8] as i64,
            deref[raw_at[src_at +% next], u8] as i64,
            deref[raw_at[src_at +% next -% d], u8] as i64,
            s,
        ];
        expr all = sum +% literal +% self.bit[
            deref[raw_at[prob_at +% ((IS_MATCH +% s *% 16 +% ps) << 1)], u16],
            0,
        ] +% ((more >> 16) as u32);
        mut end = last;
        limit[end < t] {
            set end                                            = end +% 1;
            set deref[raw_at[node +% (end -% i) *% NODE], u32] = NO_WAY;
        };
        expr to = node +% (t -% i) *% NODE;
        if[all < deref[raw_at[to], u32]] { offer[to, all, l, d, more & 0xffff]; };
        return end;
    }
}

// unsafe: `to` must be a node
private @unsafe func offer[to: i64, price: u32, len: i64, d: i64, again: i64] {
    set deref[raw_at[to], u32]             = price;
    set deref[raw_at[to +% AT_LEN], u32]   = (len & 0xffffffff) as u32;
    set deref[raw_at[to +% AT_DIST], u32]  = (d & 0xffffffff) as u32;
    set deref[raw_at[to +% AT_AGAIN], u32] = (again & 0xffffffff) as u32;
}

// Work out the state and the distances at a node from the step that leads there.
// unsafe: it must be a node with a way to it, and so the one before
private @unsafe func arrive[node: i64] {
    expr len   = deref[raw_at[node +% AT_LEN], u32] as i64;
    expr d     = deref[raw_at[node +% AT_DIST], u32] as i64;
    expr again = deref[raw_at[node +% AT_AGAIN], u32] as i64;
    mut back   = len;
    if[again > 0] { set back = back +% again +% 1; };
    expr from_ = node -% back *% NODE;
    mut s      = deref[raw_at[from_ +% AT_STATE], u32] as i64;
    mut r0     = deref[raw_at[from_ +% AT_REPS], u32];
    mut r1     = deref[raw_at[from_ +% AT_REPS +% 4], u32];
    mut r2     = deref[raw_at[from_ +% AT_REPS +% 8], u32];
    mut r3     = deref[raw_at[from_ +% AT_REPS +% 12], u32];
    if[len == 1] {
        if[d == 0] { set s = after_literal[s]; } else { set s = after_match[s, 2]; };
    } elif[len > 1] {
        expr r = d as u32;
        if[r == r0] {
            set s = after_match[s, 1];
        } elif[r == r1] {
            set s  = after_match[s, 1];
            set r1 = r0;
        } elif[r == r2] {
            set s  = after_match[s, 1];
            set r2 = r1;
            set r1 = r0;
        } else {
            if[r == r3] { set s = after_match[s, 1]; } else { set s = after_match[s, 0]; };
            set r3 = r2;
            set r2 = r1;
            set r1 = r0;
        };
        set r0 = r;
    };
    if[again > 0] { set s = after_match[after_literal[s], 1]; };
    set deref[raw_at[node +% AT_STATE], u32]      = s as u32;
    set deref[raw_at[node +% AT_REPS], u32]       = r0;
    set deref[raw_at[node +% AT_REPS +% 4], u32]  = r1;
    set deref[raw_at[node +% AT_REPS +% 8], u32]  = r2;
    set deref[raw_at[node +% AT_REPS +% 12], u32] = r3;
}

// The price of the byte c after `before`, in state s, where the latest
// distance has `other`.
// unsafe: prob_at must be that of a whole model and bits_at that of the prices
private @unsafe func literal_price[prob_at: i64, bits_at: i64, before: i64, c: i64, other: i64, s: i64] return[u32] {
    expr base_at   = prob_at +% ((LITERAL +% 768 *% (before >> 5)) << 1);
    mut price: u32 = 0;
    mut m          = c | 256;
    if[s < FIRST_MATCH_STATE || other < 0] {
        limit[m > 1] {
            expr b    = m & 1;
            set m     = m >> 1;
            expr p    = deref[raw_at[base_at +% (m << 1)], u16] as i64;
            set price = price +% deref[raw_at[bits_at +% (((p ^^ (2047 & (0 -% b))) >> 4) << 2)], u32];
        };
        return price;
    };
    // as long as the bits agree with the other byte, that chooses too
    mut offset: i64 = 256;
    mut there       = other;
    set m           = 1;
    over[k = 0 until 8] {
        set there = there << 1;
        expr want = there & offset;
        expr b    = (c >> (7 - k)) & 1;
        expr p    = deref[raw_at[base_at +% ((offset +% want +% m) << 1)], u16] as i64;
        set price = price +% deref[raw_at[bits_at +% (((p ^^ (2047 & (0 -% b))) >> 4) << 2)], u32];
        set m     = (m << 1) | b;
        // once they differ there is no telling any more
        if[b == 0] { set offset = offset & ~want; } else { set offset = offset & want; };
    };
    return price;
}

// A parser with a window of 2^log; with a log of 0 it is only there to fill
// its place. A match of `nice` is taken as it is, and `depth` is how many are
// looked at.
internal func parser_new[
    src: slice[u8],
    work: mut slice[u32],
    log: i64,
    nice: i64,
    depth: i64,
    sure: i64,
] return[Parser from src, work] {
    expr n = work.len as i64;
    if[log == 0] { return Parser[
        tree = no_tree[src, work],
        nodes = work[0 until 0],
        way = work[0 until 0],
        first = 0,
        last = 0,
        sure = (sure & 255) as u32,
        age = 0,
    ]; };
    mut parser = Parser[
        tree = tree_new[src, work[PARSER_WORK until n], log, nice, depth],
        nodes = work[0 until NODES * 10],
        way = work[NODES * 10 until PARSER_WORK],
        first = 0,
        last = 0,
        sure = (sure & 255) as u32,
        age = STALE,
    ];
    // log2 by squaring four times, a bit each
    over[k = 0 until 128] {
        mut w: i64    = k * 16 + 8;
        mut bits: i64 = 0;
        over[i = 0 until 4] {
            set w    = w * w;
            set bits = bits * 2;
            limit[w >= 65536] {
                set w = w >> 1;
                set bits += 1;
            };
        };
        set parser.bit_price[k] = (176 - 15 - bits) as u32;
    };
    return parser;
}
