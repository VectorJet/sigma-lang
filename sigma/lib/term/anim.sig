/*
 * term/anim — a generic animation / timeline engine (after opentui's Timeline).
 *
 * Nothing here knows about the screen: an Engine owns numeric channels
 * (f64 values the app reads when it draws), timelines that tween channels
 * over time, and a queue of events (start / loop / complete / callback)
 * that the app drains after each update. Time is in milliseconds; the app
 * passes the frame delta (ui.app's `millis[]` difference, or a fixed step in
 * tests), so playback is deterministic.
 *
 *   mut e    = anim::engine_new[];
 *   expr en  = addr[e];
 *   expr x   = en.channel[0.0];
 *   expr tl  = en.timeline[1000.0, false];
 *   en.tween[tl, x, 40.0, 0.0, 500.0, anim::OUT_QUAD];  // x: 0 -> 40 in 0.5 s
 *   en.call[tl, 7, 250.0];                               // EV_CALL tag 7 at 250 ms
 *   en.play[tl];
 *   en.update[16.0];
 *   expr col = en.value[x];
 *   limit[en.poll[]] { if[en.event_kind[] == anim::EV_CALL] { ... }; };
 *
 * Items: tween (to a target value; the start value is captured when the item
 * starts, so tweens chain), call (an event at a time), and sync (a child
 * timeline started at a time of the parent and driven by it). A tween can
 * loop N times (0: forever), wait between loops, alternate direction, and
 * be `once` (dropped when done).
 */
mode[functional];
use[max from std::core::order];
use[std::core::math];
use[Block, alloc, fput, fword, grow, next_cap, put, release, word from term::heapbuf];

// easing curves (opentui's set)
const LINEAR: i64       = 0;
const IN_QUAD: i64      = 1;
const OUT_QUAD: i64     = 2;
const IN_OUT_QUAD: i64  = 3;
const IN_EXPO: i64      = 4;
const OUT_EXPO: i64     = 5;
const IN_OUT_SINE: i64  = 6;
const OUT_BOUNCE: i64   = 7;
const OUT_ELASTIC: i64  = 8;
const IN_BOUNCE: i64    = 9;
const IN_CIRC: i64      = 10;
const OUT_CIRC: i64     = 11;
const IN_OUT_CIRC: i64  = 12;
const IN_BACK: i64      = 13;
const OUT_BACK: i64     = 14;
const IN_OUT_BACK: i64  = 15;
const IN_CUBIC: i64     = 16;
const OUT_CUBIC: i64    = 17;
const IN_OUT_CUBIC: i64 = 18;
const STEPS: i64        = 19; // jumps: 0 until the end, then 1

// event kinds
const EV_START: i64    = 1; // a tween began (its start value is captured)
const EV_LOOP: i64     = 2; // a tween finished a loop that is not its last
const EV_COMPLETE: i64 = 3; // a tween finished
const EV_CALL: i64     = 4; // a call item's time was reached
const EV_DONE: i64     = 5; // a non-looping timeline reached its end
const EV_PAUSE: i64    = 6; // a timeline was paused

// undrained events beyond this many are dropped (counted by events_dropped)
const EVENT_LIMIT: i64 = 1048576;

private const K_TWEEN: i64 = 1;
private const K_CALL: i64  = 2;
private const K_SYNC: i64  = 3;

// item words (f64 values stored in the same 8-byte slots)
private const I_KIND: i64    = 0;
private const I_TL: i64      = 1;
private const I_START: i64   = 2; // f64
private const I_CH: i64      = 3; // channel, or the child timeline for sync
private const I_FROM: i64    = 4; // f64, captured at start
private const I_TO: i64      = 5; // f64
private const I_DUR: i64     = 6; // f64
private const I_EASE: i64    = 7;
private const I_LOOPS: i64   = 8; // 1 = play once, 0 = forever
private const I_DELAY: i64   = 9; // f64
private const I_ALT: i64     = 10;
private const I_ONCE: i64    = 11;
private const I_STARTED: i64 = 12;
private const I_DONE: i64    = 13;
private const I_CYCLE: i64   = 14;
private const I_TAG: i64     = 15;
private const I_ALIVE: i64   = 16;
private const I_WORDS: i64   = 17;

// timeline words
private const T_TIME: i64     = 0; // f64
private const T_DUR: i64      = 1; // f64
private const T_LOOP: i64     = 2;
private const T_PLAYING: i64  = 3;
private const T_COMPLETE: i64 = 4;
private const T_SYNCED: i64   = 5;
private const T_ALIVE: i64    = 6;
private const T_WORDS: i64    = 7;

// event words
private const E_KIND: i64  = 0;
private const E_TL: i64    = 1;
private const E_ITEM: i64  = 2;
private const E_TAG: i64   = 3;
private const E_WORDS: i64 = 4;

private func clamp01[t: f64] return[f64] {
    if[t < 0.0] { return 0.0; };
    if[t > 1.0] { return 1.0; };
    return t;
}

private func bounce_out[t0: f64] return[f64] {
    expr n1 = 7.5625;
    expr d1 = 2.75;
    mut t   = t0;
    if[t < 1.0 / d1] { return n1 * t * t; };
    if[t < 2.0 / d1] { set t = t - 1.5 / d1; return n1 * t * t + 0.75; };
    if[t < 2.5 / d1] { set t = t - 2.25 / d1; return n1 * t * t + 0.9375; };
    set t = t - 2.625 / d1;
    return n1 * t * t + 0.984375;
}

// The eased value of progress t (0..1) on curve `kind`; unknown kinds are linear.
func ease[kind: i64, t: f64] return[f64] {
    expr s = 1.70158;
    if[kind == IN_QUAD] { return t * t; };
    if[kind == OUT_QUAD] { return t * (2.0 - t); };
    if[kind == IN_OUT_QUAD] {
        if[t < 0.5] { return 2.0 * t * t; };
        return 0.0 - 1.0 + (4.0 - 2.0 * t) * t;
    };
    if[kind == IN_CUBIC] { return t * t * t; };
    if[kind == OUT_CUBIC] { expr u = t - 1.0; return u * u * u + 1.0; };
    if[kind == IN_OUT_CUBIC] {
        if[t < 0.5] { return 4.0 * t * t * t; };
        expr u = 2.0 * t - 2.0;
        return 0.5 * u * u * u + 1.0;
    };
    if[kind == IN_EXPO] {
        if[t == 0.0] { return 0.0; };
        return math::pow[2.0, 10.0 * (t - 1.0)];
    };
    if[kind == OUT_EXPO] {
        if[t == 1.0] { return 1.0; };
        return 1.0 - math::pow[2.0, 0.0 - 10.0 * t];
    };
    if[kind == IN_OUT_SINE] { return (1.0 - math::cos[math::PI * t]) / 2.0; };
    if[kind == OUT_BOUNCE] { return bounce_out[t]; };
    if[kind == IN_BOUNCE] { return 1.0 - bounce_out[1.0 - t]; };
    if[kind == OUT_ELASTIC] {
        if[t == 0.0] { return 0.0; };
        if[t == 1.0] { return 1.0; };
        expr c4 = (2.0 * math::PI) / 3.0;
        return math::pow[2.0, 0.0 - 10.0 * t] * math::sin[(t * 10.0 - 0.75) * c4] + 1.0;
    };
    if[kind == IN_CIRC] { return 1.0 - math::sqrt[1.0 - t * t]; };
    if[kind == OUT_CIRC] { expr u = t - 1.0; return math::sqrt[1.0 - u * u]; };
    if[kind == IN_OUT_CIRC] {
        expr u = t * 2.0;
        if[u < 1.0] { return 0.0 - 0.5 * (math::sqrt[1.0 - u * u] - 1.0); };
        expr v = u - 2.0;
        return 0.5 * (math::sqrt[1.0 - v * v] + 1.0);
    };
    if[kind == IN_BACK] { return t * t * ((s + 1.0) * t - s); };
    if[kind == OUT_BACK] { expr u = t - 1.0; return u * u * ((s + 1.0) * u + s) + 1.0; };
    if[kind == IN_OUT_BACK] {
        expr s2 = s * 1.525;
        expr u  = t * 2.0;
        if[u < 1.0] { return 0.5 * (u * u * ((s2 + 1.0) * u - s2)); };
        expr v = u - 2.0;
        return 0.5 * (v * v * ((s2 + 1.0) * v + s2) + 2.0);
    };
    if[kind == STEPS] {
        if[t >= 1.0] { return 1.0; };
        return 0.0;
    };
    return t;
}

// a + (b - a) * t
func lerp[a: f64, b: f64, t: f64] return[f64] {
    return a + (b - a) * t;
}

// The nearest whole number to v, for placing things on cells.
func cell_of[v: f64] return[i64] {
    return math::floor[v + 0.5] as i64;
}

store Engine {
    mut items:    Block;
    mut n_items:  i64;
    mut tls:      Block;
    mut n_tls:    i64;
    mut chans:    Block;
    mut n_chans:  i64;
    mut evs:      Block;
    mut ev_head:  i64;
    mut ev_count: i64;
    mut dropped:  i64;
    mut cur:      i64; // the event poll[] last took
    mut item_cap: i64;
    mut tl_cap:   i64;
    mut chan_cap: i64;
    mut ev_cap:   i64;

    // A new channel holding `v`.
    op channel[self: noescape ptr[Engine], v: f64] return[i64] {
        if[self.n_chans >= self.chan_cap] {
            expr cc           = next_cap[self.chan_cap, self.n_chans + 1];
            set self.chans    = grow[self.chans, self.chan_cap * 8, cc * 8];
            set self.chan_cap = cc;
        };
        expr c = self.n_chans;
        set self.n_chans += 1;
        fput[self.chans, c, v];
        return c;
    }

    op value[self: noescape ptr[Engine], ch: i64] return[f64] {
        if[ch < 0 || ch >= self.n_chans] { return 0.0; };
        return fword[self.chans, ch];
    }

    op set_value[self: noescape ptr[Engine], ch: i64, v: f64] {
        if[ch >= 0 && ch < self.n_chans] { fput[self.chans, ch, v]; };
    }

    // The channel rounded to a cell.
    op cell[self: noescape ptr[Engine], ch: i64] return[i64] {
        return cell_of[self.value[ch]];
    }

    // A new timeline `duration` ms long (0: open-ended, for one-off tweens), paused.
    op timeline[self: noescape ptr[Engine], duration: f64, looping: bool] return[i64] {
        if[self.n_tls >= self.tl_cap] {
            expr tc         = next_cap[self.tl_cap, self.n_tls + 1];
            set self.tls    = grow[self.tls, self.tl_cap * T_WORDS * 8, tc * T_WORDS * 8];
            set self.tl_cap = tc;
        };
        expr t = self.n_tls;
        set self.n_tls += 1;
        expr at = self.tls.from[t * T_WORDS * 8];
        fput[at, T_TIME, 0.0];
        fput[at, T_DUR, duration];
        put[at, T_LOOP, looping as i64];
        put[at, T_PLAYING, 0];
        put[at, T_COMPLETE, 0];
        put[at, T_SYNCED, 0 - 1];
        put[at, T_ALIVE, 1];
        return t;
    }

    /*
     * Tween channel `ch` to `to` over `dur` ms starting at `start` ms on
     * timeline `tl`. Returns the item (to refine with loop[] / alternate[] /
     * tag[]), or -1.
     */
    op tween[self: noescape ptr[Engine], tl: i64, ch: i64, to: f64, start: f64, dur: f64, curve: i64] return[i64] {
        expr i = new_item[self, tl, K_TWEEN, start];
        if[i < 0] { return i; };
        expr at = self.items.from[i * I_WORDS * 8];
        put[at, I_CH, ch];
        fput[at, I_TO, to];
        fput[at, I_DUR, max_f[dur, 0.0]];
        put[at, I_EASE, curve];
        return i;
    }

    // A tween that starts now on `tl` and is dropped when it finishes.
    op once[self: noescape ptr[Engine], tl: i64, ch: i64, to: f64, dur: f64, curve: i64] return[i64] {
        expr i = self.tween[tl, ch, to, self.time[tl], dur, curve];
        if[i >= 0] { put[self.items.from[i * I_WORDS * 8], I_ONCE, 1]; };
        return i;
    }

    // An EV_CALL event with `tag` when `tl` reaches `start`.
    op call[self: noescape ptr[Engine], tl: i64, tag: i64, start: f64] return[i64] {
        expr i = new_item[self, tl, K_CALL, start];
        if[i >= 0] { put[self.items.from[i * I_WORDS * 8], I_TAG, tag]; };
        return i;
    }

    // Drive `child` from `tl`, starting it at `start` ms. A timeline syncs to one parent.
    op sync[self: noescape ptr[Engine], tl: i64, child: i64, start: f64] return[i64] {
        if[!valid_tl[self, child] || child == tl] { return 0 - 1; };
        expr ct = self.tls.from[child * T_WORDS * 8];
        if[word[ct, T_SYNCED] >= 0] { return 0 - 1; };
        expr i = new_item[self, tl, K_SYNC, start];
        if[i < 0] { return i; };
        put[self.items.from[i * I_WORDS * 8], I_CH, child];
        put[ct, T_SYNCED, tl];
        put[ct, T_PLAYING, 0];
        return i;
    }

    // Play `n` loops (0: forever) with `delay` ms between them.
    op loop[self: noescape ptr[Engine], item: i64, n: i64, delay: f64] {
        if[valid_item[self, item]] {
            expr at = self.items.from[item * I_WORDS * 8];
            put[at, I_LOOPS, max[n, 0]];
            fput[at, I_DELAY, max_f[delay, 0.0]];
        };
    }

    // Every other loop runs backwards.
    op alternate[self: noescape ptr[Engine], item: i64] {
        if[valid_item[self, item]] { put[self.items.from[item * I_WORDS * 8], I_ALT, 1]; };
    }

    // The tag reported with this item's events.
    op tag[self: noescape ptr[Engine], item: i64, tag: i64] {
        if[valid_item[self, item]] { put[self.items.from[item * I_WORDS * 8], I_TAG, tag]; };
    }

    // Remove an item (its channel keeps its current value).
    op remove[self: noescape ptr[Engine], item: i64] {
        if[valid_item[self, item]] { put[self.items.from[item * I_WORDS * 8], I_ALIVE, 0]; };
    }

    op play[self: noescape ptr[Engine], tl: i64] {
        if[!valid_tl[self, tl]] { return; };
        expr at = self.tls.from[tl * T_WORDS * 8];
        if[word[at, T_COMPLETE] != 0] { self.restart[tl]; return; };
        mut i: i64 = 0;
        limit[i < self.n_items][i += 1] {
            expr it = self.items.from[i * I_WORDS * 8];
            if[word[it, I_ALIVE] != 0 && word[it, I_TL] == tl && word[it, I_KIND] == K_SYNC && word[it, I_STARTED] != 0] {
                self.play[word[it, I_CH]];
            };
        };
        put[at, T_PLAYING, 1];
    }

    op pause[self: noescape ptr[Engine], tl: i64] {
        if[!valid_tl[self, tl]] { return; };
        mut i: i64 = 0;
        limit[i < self.n_items][i += 1] {
            expr it = self.items.from[i * I_WORDS * 8];
            if[word[it, I_ALIVE] != 0 && word[it, I_TL] == tl && word[it, I_KIND] == K_SYNC] {
                self.pause[word[it, I_CH]];
            };
        };
        put[self.tls.from[tl * T_WORDS * 8], T_PLAYING, 0];
        push_event[self, EV_PAUSE, tl, 0 - 1, 0];
    }

    // Back to time 0 and playing; items start over (channels keep their values).
    op restart[self: noescape ptr[Engine], tl: i64] {
        if[!valid_tl[self, tl]] { return; };
        expr at = self.tls.from[tl * T_WORDS * 8];
        put[at, T_COMPLETE, 0];
        fput[at, T_TIME, 0.0];
        put[at, T_PLAYING, 1];
        reset_items[self, tl];
    }

    op time[self: noescape ptr[Engine], tl: i64] return[f64] {
        if[!valid_tl[self, tl]] { return 0.0; };
        return fword[self.tls.from[tl * T_WORDS * 8], T_TIME];
    }

    op playing[self: noescape ptr[Engine], tl: i64] return[bool] {
        if[!valid_tl[self, tl]] { return false; };
        return word[self.tls.from[tl * T_WORDS * 8], T_PLAYING] != 0;
    }

    op complete[self: noescape ptr[Engine], tl: i64] return[bool] {
        if[!valid_tl[self, tl]] { return false; };
        return word[self.tls.from[tl * T_WORDS * 8], T_COMPLETE] != 0;
    }

    // True while any top-level timeline plays: the app should keep drawing frames.
    op busy[self: noescape ptr[Engine]] return[bool] {
        mut t: i64 = 0;
        limit[t < self.n_tls][t += 1] {
            expr at = self.tls.from[t * T_WORDS * 8];
            if[word[at, T_ALIVE] != 0 && word[at, T_SYNCED] < 0 && word[at, T_PLAYING] != 0] { return true; };
        };
        return false;
    }

    // Advance every top-level timeline by `dt` ms (synced ones follow their parent).
    op update[self: noescape ptr[Engine], dt: f64] {
        mut t: i64 = 0;
        limit[t < self.n_tls][t += 1] {
            expr at = self.tls.from[t * T_WORDS * 8];
            if[word[at, T_ALIVE] != 0 && word[at, T_SYNCED] < 0] { update_tl[self, t, dt]; };
        };
    }

    // Advance one timeline by `dt` ms.
    op advance[self: noescape ptr[Engine], tl: i64, dt: f64] {
        if[valid_tl[self, tl]] { update_tl[self, tl, dt]; };
    }

    // Take the next event; then read it with event_kind/tl/item/tag.
    op poll[self: noescape ptr[Engine]] return[bool] {
        if[self.ev_count == 0] { return false; };
        set self.cur     = self.ev_head;
        set self.ev_head = (self.ev_head + 1) % self.ev_cap;
        set self.ev_count -= 1;
        return true;
    }

    op event_kind[self: noescape ptr[Engine]] return[i64] { return word[self.evs, self.cur * E_WORDS + E_KIND]; }
    op event_tl[self: noescape ptr[Engine]] return[i64] { return word[self.evs, self.cur * E_WORDS + E_TL]; }
    op event_item[self: noescape ptr[Engine]] return[i64] { return word[self.evs, self.cur * E_WORDS + E_ITEM]; }
    op event_tag[self: noescape ptr[Engine]] return[i64] { return word[self.evs, self.cur * E_WORDS + E_TAG]; }
    op pending[self: noescape ptr[Engine]] return[i64] { return self.ev_count; }
    op events_dropped[self: noescape ptr[Engine]] return[i64] { return self.dropped; }
}

func engine_new[] return[Engine] {
    return Engine[
        items = alloc[32 * I_WORDS * 8],
        item_cap = 32,
        tl_cap = 8,
        chan_cap = 32,
        ev_cap = 64,
        n_items = 0,
        tls = alloc[8 * T_WORDS * 8],
        n_tls = 0,
        chans = alloc[32 * 8],
        n_chans = 0,
        evs = alloc[64 * E_WORDS * 8],
        ev_head = 0,
        ev_count = 0,
        dropped = 0,
        cur = 0,
    ];
}

private func max_f[a: f64, b: f64] return[f64] {
    if[a > b] { return a; };
    return b;
}

private func valid_tl[e: noescape ptr[Engine], tl: i64] return[bool] {
    return tl >= 0 && tl < e.n_tls;
}

private func valid_item[e: noescape ptr[Engine], i: i64] return[bool] {
    return i >= 0 && i < e.n_items;
}

private func new_item[e: noescape ptr[Engine], tl: i64, kind: i64, start: f64] return[i64] {
    if[!valid_tl[e, tl]] { return 0 - 1; };
    // reuse a dropped slot first
    mut i: i64 = 0;
    limit[i < e.n_items][i += 1] {
        if[word[e.items.from[i * I_WORDS * 8], I_ALIVE] == 0] { break; };
    };
    if[i == e.n_items] {
        if[e.n_items >= e.item_cap] {
            expr ic        = next_cap[e.item_cap, e.n_items + 1];
            set e.items    = grow[e.items, e.item_cap * I_WORDS * 8, ic * I_WORDS * 8];
            set e.item_cap = ic;
        };
        set e.n_items += 1;
    };
    expr at    = e.items.from[i * I_WORDS * 8];
    mut k: i64 = 0;
    limit[k < I_WORDS][k += 1] { put[at, k, 0]; };
    put[at, I_KIND, kind];
    put[at, I_TL, tl];
    fput[at, I_START, max_f[start, 0.0]];
    fput[at, I_FROM, 0.0];
    fput[at, I_TO, 0.0];
    fput[at, I_DUR, 0.0];
    fput[at, I_DELAY, 0.0];
    put[at, I_LOOPS, 1];
    put[at, I_ALIVE, 1];
    return i;
}

private func push_event[e: noescape ptr[Engine], kind: i64, tl: i64, item: i64, tag: i64] {
    if[e.ev_count >= EVENT_LIMIT] { set e.dropped += 1; return; };
    if[e.ev_count >= e.ev_cap] {
        // unroll the ring into a block twice the size
        expr nc    = e.ev_cap * 2;
        expr fresh = alloc[nc * E_WORDS * 8];
        mut k: i64 = 0;
        limit[k < e.ev_count][k += 1] {
            expr from  = (e.ev_head + k) % e.ev_cap;
            mut f: i64 = 0;
            limit[f < E_WORDS][f += 1] { put[fresh, k * E_WORDS + f, word[e.evs, from * E_WORDS + f]]; };
        };
        release[e.evs];
        set e.evs     = fresh;
        set e.ev_head = 0;
        set e.ev_cap  = nc;
    };
    expr slot = (e.ev_head + e.ev_count) % e.ev_cap;
    set e.ev_count += 1;
    put[e.evs, slot * E_WORDS + E_KIND, kind];
    put[e.evs, slot * E_WORDS + E_TL, tl];
    put[e.evs, slot * E_WORDS + E_ITEM, item];
    put[e.evs, slot * E_WORDS + E_TAG, tag];
}

private func reset_items[e: noescape ptr[Engine], tl: i64] {
    mut i: i64 = 0;
    limit[i < e.n_items][i += 1] {
        expr at = e.items.from[i * I_WORDS * 8];
        if[word[at, I_ALIVE] == 0 || word[at, I_TL] != tl] { continue; };
        put[at, I_STARTED, 0];
        put[at, I_DONE, 0];
        put[at, I_CYCLE, 0];
        if[word[at, I_KIND] == K_SYNC] {
            expr child = word[at, I_CH];
            e.restart[child];
            put[e.tls.from[child * T_WORDS * 8], T_PLAYING, 0];
        };
    };
}

private func apply_at[e: noescape ptr[Engine], at: Block, progress: f64, reversed: bool] {
    mut p = ease[word[at, I_EASE], clamp01[progress]];
    if[reversed] { set p = 1.0 - p; };
    e.set_value[word[at, I_CH], lerp[fword[at, I_FROM], fword[at, I_TO], p]];
}

private func finish_tween[e: noescape ptr[Engine], at: Block, i: i64, reversed: bool] {
    apply_at[e, at, 1.0, reversed];
    put[at, I_DONE, 1];
    push_event[e, EV_COMPLETE, word[at, I_TL], i, word[at, I_TAG]];
}

private func eval_tween[e: noescape ptr[Engine], i: i64, now: f64] {
    expr at    = e.items.from[i * I_WORDS * 8];
    expr start = fword[at, I_START];
    if[now < start || word[at, I_DONE] != 0] { return; };
    if[word[at, I_STARTED] == 0] {
        fput[at, I_FROM, e.value[word[at, I_CH]]];
        put[at, I_STARTED, 1];
        push_event[e, EV_START, word[at, I_TL], i, word[at, I_TAG]];
    };
    expr dur = fword[at, I_DUR];
    if[dur <= 0.0] { finish_tween[e, at, i, false]; return; };
    expr loops    = word[at, I_LOOPS];
    expr alt      = word[at, I_ALT] != 0;
    expr cycle_ms = dur + fword[at, I_DELAY];
    expr elapsed  = now - start;
    mut cycle     = math::floor[elapsed / cycle_ms] as i64;
    mut in_cycle  = elapsed - (cycle as f64) * cycle_ms;
    if[cycle > word[at, I_CYCLE] && (loops == 0 || cycle < loops)] {
        push_event[e, EV_LOOP, word[at, I_TL], i, word[at, I_TAG]];
    };
    put[at, I_CYCLE, cycle];
    if[loops != 0 && cycle >= loops - 1 && (cycle > loops - 1 || in_cycle >= dur)] {
        finish_tween[e, at, i, alt && (loops - 1) % 2 == 1];
        return;
    };
    // exactly on a cycle boundary: the previous cycle's end, not the next's start
    if[in_cycle == 0.0 && elapsed > 0.0] { set cycle -= 1; set in_cycle = cycle_ms; };
    expr reversed = alt && cycle % 2 == 1;
    if[in_cycle >= dur] { apply_at[e, at, 1.0, reversed]; return; };
    apply_at[e, at, in_cycle / dur, reversed];
}

private func update_tl[e: noescape ptr[Engine], tl: i64, dt: f64] {
    expr at = e.tls.from[tl * T_WORDS * 8];
    // synced children advance with the parent's clock, even while it is paused
    expr ahead = fword[at, T_TIME] + dt;
    mut i: i64 = 0;
    limit[i < e.n_items][i += 1] {
        expr it = e.items.from[i * I_WORDS * 8];
        if[word[it, I_ALIVE] == 0 || word[it, I_TL] != tl || word[it, I_KIND] != K_SYNC] { continue; };
        expr start = fword[it, I_START];
        if[ahead < start] { continue; };
        expr child = word[it, I_CH];
        if[word[it, I_STARTED] == 0] {
            put[it, I_STARTED, 1];
            e.play[child];
            update_tl[e, child, ahead - start];
        } else {
            update_tl[e, child, dt];
        };
    };
    if[word[at, T_PLAYING] == 0] { return; };
    expr now = fword[at, T_TIME] + dt;
    fput[at, T_TIME, now];
    set i = 0;
    limit[i < e.n_items][i += 1] {
        expr it = e.items.from[i * I_WORDS * 8];
        if[word[it, I_ALIVE] == 0 || word[it, I_TL] != tl] { continue; };
        expr kind = word[it, I_KIND];
        if[kind == K_TWEEN] {
            eval_tween[e, i, now];
            if[word[it, I_ONCE] != 0 && word[it, I_DONE] != 0] { put[it, I_ALIVE, 0]; };
        } elif[kind == K_CALL] {
            if[word[it, I_DONE] == 0 && now >= fword[it, I_START]] {
                put[it, I_DONE, 1];
                push_event[e, EV_CALL, tl, i, word[it, I_TAG]];
            };
        };
    };
    expr dur = fword[at, T_DUR];
    if[now < dur || dur <= 0.0] { return; }; // 0: open-ended, runs until paused
    if[word[at, T_LOOP] != 0] {
        expr rest = now - dur; // what is past the end plays into the next pass (and the ones after)
        reset_items[e, tl];
        fput[at, T_TIME, 0.0];
        if[rest > 0.0] { update_tl[e, tl, rest]; };
    } else {
        fput[at, T_TIME, dur];
        put[at, T_PLAYING, 0];
        put[at, T_COMPLETE, 1];
        push_event[e, EV_DONE, tl, 0 - 1, 0];
    };
}
