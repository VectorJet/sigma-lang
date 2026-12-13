/*
 * term/input — the terminal-to-application byte stream as key, mouse, paste,
 * focus and reply events. A port of opentui's native input parser
 * (opentui/packages/native/src/input-parser.zig, docs/input-parser.md
 * there): the same state machine, the same event records, the same timeout
 * rules, so its vectors apply unchanged (tests/integration/term/input_*).
 *
 * Allocation-free while parsing and clock-free: the host passes the time
 * (monotonic nanoseconds) with every feed, and calls feed with no bytes at
 * deadline[] so a lone ESC becomes the Escape key.
 *
 *   mut p = input::parser_new[];
 *   mut s = input::sink_new[64, 65536];
 *   expr pp = addr[p];
 *   expr sp = addr[s];
 *   sp.clear[];
 *   expr used = pp.feed[buf, n, now, sp];       // may stop early when the sink is full
 *   limit[i < sp.count][i += 1] { ... sp.kind[i], sp.code[i], sp.mods[i] ... };
 *
 * Key codes are Unicode scalars; functional keys use the Kitty keyboard
 * protocol's codes (KEY_UP, KEY_F1 + n - 1, ...); Escape, Enter, Tab and
 * Backspace are 27, 13, 9 and 127. Modifiers are Kitty's bits (MOD_*).
 */

mode[functional];

use[alloc, put, put_byte, word from term::heapbuf];

// ---- limits ---------------------------------------------------------------------------------------------

const TIMEOUT_NS: i64       = 20000000;
const UNIT_MAX: i64         = 4096;
const SEQUENCE_MAX: i64     = 256;
const REPLY_PREFIX_MAX: i64 = 8;
const PARAMS_MAX: i64       = 16;
const SUBPARAMS_MAX: i64    = 8;
const EVENTS_PER_BYTE: i64  = 4;
const PAYLOAD_PER_BYTE: i64 = 4384; // UNIT_MAX + SEQUENCE_MAX + 32

// ---- what the host expects (set_expect) ------------------------------------------------------------------

const EXPECT_REPLIES: i64         = 1;
const EXPECT_KITTY_KEYBOARD: i64  = 2;
const EXPECT_CURSOR_POSITION: i64 = 4;
const EXPECT_SENTINEL: i64        = 8;  // waiting for the DA1 reply that ends a query batch
const EXPECT_ESCAPE_PREFIX: i64   = 16; // Kitty disambiguate confirmed: a raw ESC is a key at the read's end
const EXPECT_KITTY_QUERY: i64     = 32; // a Kitty keyboard push's CSI ? u is unanswered

// ---- events ---------------------------------------------------------------------------------------------

const KIND_KEY: i64   = 1;
const KIND_MOUSE: i64 = 2;
const KIND_PASTE: i64 = 3;
const KIND_FOCUS: i64 = 4;
const KIND_REPLY: i64 = 5;

const KEY_PRESS: i64   = 1;
const KEY_REPEAT: i64  = 2;
const KEY_RELEASE: i64 = 3;

const MOUSE_DOWN: i64   = 1;
const MOUSE_UP: i64     = 2;
const MOUSE_MOVE: i64   = 3;
const MOUSE_DRAG: i64   = 4;
const MOUSE_SCROLL: i64 = 5;
const MOUSE_NONE: i64   = 255; // no button (motion)

// a reply's code: what introduced it
const PROTO_CSI: i64 = 1;
const PROTO_SS3: i64 = 2;
const PROTO_OSC: i64 = 3;
const PROTO_DCS: i64 = 4;
const PROTO_APC: i64 = 5;

// modifiers: Kitty's layout, the wire parameter minus one
const MOD_SHIFT: i64 = 1;
const MOD_ALT: i64   = 2;
const MOD_CTRL: i64  = 4;
const MOD_SUPER: i64 = 8;
const MOD_HYPER: i64 = 16;
const MOD_META: i64  = 32;
const MOD_CAPS: i64  = 64;
const MOD_NUM: i64   = 128;

// event flags
const FLAG_KEY_KITTY: i64      = 1;
const FLAG_KEY_TRUNCATED: i64  = 2;
const FLAG_KEY_TYPED: i64      = 4; // the key types its text
const FLAG_KEY_LINEFEED: i64   = 8; // Enter sent as a line feed (Ctrl+J in raw mode); set by term::session
const FLAG_PASTE_START: i64    = 1;
const FLAG_PASTE_END: i64      = 2;
const FLAG_REPLY_FRAGMENT: i64 = 1; // cut short: not a complete sequence
const FLAG_REPLY_CURSOR: i64   = 2; // a cursor position report

// key codes
const KEY_ESCAPE: i64           = 27;
const KEY_ENTER: i64            = 13;
const KEY_TAB: i64              = 9;
const KEY_BACKSPACE: i64        = 127;
const KEY_INSERT: i64           = 57348;
const KEY_DELETE: i64           = 57349;
const KEY_LEFT: i64             = 57350;
const KEY_RIGHT: i64            = 57351;
const KEY_UP: i64               = 57352;
const KEY_DOWN: i64             = 57353;
const KEY_PAGE_UP: i64          = 57354;
const KEY_PAGE_DOWN: i64        = 57355;
const KEY_HOME: i64             = 57356;
const KEY_END: i64              = 57357;
const KEY_MENU: i64             = 57363;
const KEY_F1: i64               = 57364; // F n is KEY_F1 + n - 1, up to F35
const KEY_KP_0: i64             = 57399;
const KEY_KP_BEGIN: i64         = 57427;
const KEY_FUNCTIONAL_FIRST: i64 = 57344;
const KEY_FUNCTIONAL_LAST: i64  = 57454;

// ---- bytes ----------------------------------------------------------------------------------------------

const ESC: i64 = 27;
const BEL: i64 = 7;

private func at[a: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[a + i, rawptr], u8] as i64;
    };
}

private func is_digit[b: i64] return[bool] {
    return b >= 48 && b <= 57;
}

private func all_digits[a: i64, n: i64] return[bool] {
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        if[!is_digit[at[a, i]]] {
            return false;
        };
    };
    return true;
}

// every byte of a[0 until n] is one of set
private func all_of[a: i64, n: i64, chars: str] return[bool] {
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        if[!in_set[at[a, i], chars]] {
            return false;
        };
    };
    return true;
}

private func in_set[b: i64, chars: str] return[bool] {
    mut i: i64 = 0;
    limit[i < (chars.len as i64)][i += 1] {
        if[(chars[i] as i64) == b] {
            return true;
        };
    };
    return false;
}

// saturating at u32's maximum
private func parse_digits[a: i64, n: i64] return[i64] {
    mut v: i64 = 0;
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set v = sat32[v * 10 + at[a, i] - 48];
    };
    return v;
}

private func sat32[v: i64] return[i64] {
    if[v > 4294967295] {
        return 4294967295;
    };
    return v;
}

private func is_scalar[cp: i64] return[bool] {
    return cp >= 0 && cp <= 1114111 && !(cp >= 55296 && cp <= 57343);
}

private func is_control[cp: i64] return[bool] {
    return cp < 32 || (cp >= 127 && cp < 160);
}

// the index of the lowest set bit of a nonzero v
private func ctz[v: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < 8 && ((v >> i) & 1) == 0][i += 1] {
    };
    return i;
}

// ---- the sink -------------------------------------------------------------------------------------------

// an event record: 12 words
const E_KIND: i64     = 0;
const E_ACTION: i64   = 1;
const E_MODS: i64     = 2;
const E_FLAGS: i64    = 3;
const E_CODE: i64     = 4;
const E_BASE: i64     = 5;
const E_X: i64        = 6;
const E_Y: i64        = 7;
const E_RAW_OFF: i64  = 8;
const E_RAW_LEN: i64  = 9;
const E_TEXT_OFF: i64 = 10;
const E_TEXT_LEN: i64 = 11;
const E_WORDS: i64    = 12;

// Caller-owned event records and payload bytes that one feed writes into.
// The raw / text views stay valid until the sink is cleared.
store sink {
    mut ev:      i64;
    mut ev_cap:  i64;
    mut pay:     i64;
    mut pay_cap: i64;
    mut count:   i64;
    mut pay_len: i64;

    op clear[self: noescape ptr[sink]] {
        set self.count   = 0;
        set self.pay_len = 0;
    }

    op field[self: noescape ptr[sink], i: i64, f: i64] return[i64] {
        return word[self.ev, i * E_WORDS + f];
    }

    op kind[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_KIND]; }
    op action[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_ACTION]; }
    op mods[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_MODS]; }
    op flags[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_FLAGS]; }
    op code[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_CODE]; }
    op base_code[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_BASE]; }
    op x[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_X]; }
    op y[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_Y]; }

    // the address and length of event i's wire bytes / inserted text in the payload
    op raw_at[self: noescape ptr[sink], i: i64] return[i64] { return self.pay + self.field[i, E_RAW_OFF]; }
    op raw_len[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_RAW_LEN]; }
    op text_at[self: noescape ptr[sink], i: i64] return[i64] { return self.pay + self.field[i, E_TEXT_OFF]; }
    op text_len[self: noescape ptr[sink], i: i64] return[i64] { return self.field[i, E_TEXT_LEN]; }
}

// room for `events` records and `payload` bytes; a feed needs at least
// EVENTS_PER_BYTE records and PAYLOAD_PER_BYTE bytes free to take a byte
func sink_new[events: i64, payload: i64] return[sink] {
    return sink[
        ev = alloc[events * E_WORDS * 8],
        ev_cap = events,
        pay = alloc[payload],
        pay_cap = payload,
        count = 0,
        pay_len = 0,
    ];
}

private func has_room[s: noescape ptr[sink]] return[bool] {
    @unsafe {
        return s.ev_cap - s.count >= EVENTS_PER_BYTE && s.pay_cap - s.pay_len >= PAYLOAD_PER_BYTE;
    };
}

// append a[0 until n] to the payload
private func copy_in[s: noescape ptr[sink], a: i64, n: i64] {
    @unsafe {
        expr dst   = s.pay + s.pay_len;
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            put_byte[dst, i, at[a, i]];
        };
        set s.pay_len += n;
    };
}

private func copy_esc[s: noescape ptr[sink], k: i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < k][i += 1] {
            put_byte[s.pay, s.pay_len, ESC];
            set s.pay_len += 1;
        };
    };
}

// a new record; its address
private func push[
    s: noescape ptr[sink],
    kind: i64,
    action: i64,
    mods: i64,
    code: i64,
    raw_off: i64,
    raw_len: i64,
    text_off: i64,
    text_len: i64,
] return[i64] {
    @unsafe {
        expr r = s.ev + s.count * E_WORDS * 8;
        put[r, E_KIND, kind];
        put[r, E_ACTION, action];
        put[r, E_MODS, mods];
        put[r, E_FLAGS, 0];
        put[r, E_CODE, code];
        put[r, E_BASE, 0];
        put[r, E_X, 0];
        put[r, E_Y, 0];
        put[r, E_RAW_OFF, raw_off];
        put[r, E_RAW_LEN, raw_len];
        put[r, E_TEXT_OFF, text_off];
        put[r, E_TEXT_LEN, text_len];
        set s.count += 1;
        return r;
    };
}

// The paste in progress, or 0: paste state writes only paste records and
// starts with a START record, so a nonempty sink ends with the open paste.
private func open_paste[s: noescape ptr[sink]] return[i64] {
    @unsafe {
        if[s.count == 0] {
            return 0;
        };
        return s.ev + (s.count - 1) * E_WORDS * 8;
    };
}

private func start_paste[s: noescape ptr[sink], start: bool] return[i64] {
    @unsafe {
        expr r = push[s, KIND_PASTE, 0, 0, 0, s.pay_len, 0, s.pay_len, 0];
        if[start] {
            put[r, E_FLAGS, FLAG_PASTE_START];
        };
        return r;
    };
}

private func append_paste[s: noescape ptr[sink], a: i64, n: i64] {
    @unsafe {
        if[n == 0] {
            return;
        };
        mut r = open_paste[s];
        if[r == 0] {
            set r = start_paste[s, false];
        };
        copy_in[s, a, n];
        put[r, E_TEXT_LEN, word[r, E_TEXT_LEN] + n];
    };
}

private func end_paste[s: noescape ptr[sink]] {
    @unsafe {
        mut r = open_paste[s];
        if[r == 0] {
            set r = start_paste[s, false];
        };
        put[r, E_FLAGS, word[r, E_FLAGS] | FLAG_PASTE_END];
    };
}

// a key: its wire bytes are `esc` ESC bytes then raw[0 until rn]
private func emit_key[
    s: noescape ptr[sink],
    esc: i64,
    raw: i64,
    rn: i64,
    code: i64,
    mods: i64,
    action: i64,
    flags: i64,
    base: i64,
    text: i64,
    tn: i64,
] {
    @unsafe {
        expr ro = s.pay_len;
        copy_esc[s, esc];
        copy_in[s, raw, rn];
        expr to = s.pay_len;
        copy_in[s, text, tn];
        expr r = push[s, KIND_KEY, action, mods, code, ro, to - ro, to, tn];
        put[r, E_FLAGS, flags];
        put[r, E_BASE, base];
    };
}

// the plain Escape key (an ESC before a unit that is not a key)
private func emit_escape[s: noescape ptr[sink]] {
    emit_key[s, 1, 0, 0, KEY_ESCAPE, 0, KEY_PRESS, 0, 0, 0, 0];
}

private func emit_reply[s: noescape ptr[sink], raw: i64, n: i64, proto: i64, flags: i64] {
    @unsafe {
        expr ro = s.pay_len;
        copy_in[s, raw, n];
        expr r = push[s, KIND_REPLY, 0, 0, proto, ro, n, s.pay_len, 0];
        put[r, E_FLAGS, flags];
    };
}

// ---- the parser -----------------------------------------------------------------------------------------

// states
const ST_GROUND: i64      = 0;
const ST_EXPIRED: i64     = 1; // right after a lone Escape timed out
const ST_UTF8: i64        = 2;
const ST_ESCAPE: i64      = 3;
const ST_RECOVER: i64     = 4; // the introducer after a timed-out Escape
const ST_RECOVER_SGR: i64 = 5;
const ST_CSI: i64         = 6;
const ST_SS3: i64         = 7;
const ST_X10: i64         = 8;
const ST_STRING: i64      = 9; // OSC, DCS or APC
const ST_DISCARD: i64     = 10;
const ST_PASTE: i64       = 11;

// The parser and its scratch: the pending unit, the CSI fields, the key and
// mouse being decoded. State payload fields not used by a state are 0.
store parser {
    mut state: i64;
    // the state's payload (names after the Zig unions)
    mut alt:          bool;
    mut deferred:     bool;
    mut held:         bool;
    mut recovered:    bool;
    mut expected:     i64;  // utf8: the scalar's byte length
    mut kind:         i64;  // string: PROTO_OSC / DCS / APC
    mut escaped:      bool; // string / discard: an ESC came last
    mut dstring:      bool; // discard: a string, not a sequence
    mut osc:          bool; // discard: BEL also ends it
    mut matched:      i64;  // paste: bytes of the end marker seen
    mut intro:        i64;  // recover: the introducer
    mut expect:       i64;
    mut unit:         i64;  // UNIT_MAX bytes
    mut unit_len:     i64;
    mut since_ns:     i64;  // arrival of the last byte of the pending unit
    mut x10_button:   i64;
    mut buttons_held: i64;  // buttons 0 to 2 pressed and not yet released
    mut discarded:    i64;
    mut batch_left:   i64;  // bytes after the current one in this feed
    mut tmp:          i64;  // 16 bytes for one-byte raw / text
    // CSI fields: values[16][8], present[16], subcounts[16], count
    mut f_vals:    i64;
    mut f_present: i64;
    mut f_sub:     i64;
    mut f_count:   i64;
    // the key being decoded
    mut k_code:   i64;
    mut k_mods:   i64;
    mut k_action: i64;
    mut k_flags:  i64;
    mut k_base:   i64;
    mut k_text:   i64; // SEQUENCE_MAX bytes
    mut k_tlen:   i64;
    // the mouse report being decoded
    mut m_action: i64;
    mut m_button: i64;
    mut m_x:      i64;
    mut m_y:      i64;
    mut m_mods:   i64;

    // Parses n bytes at a that arrived at now_ns; how many it took (it stops
    // when the sink cannot hold one more byte's events). Zero bytes only
    // expires. now_ns must not go backwards.
    op feed[self: noescape ptr[parser], a: i64, n: i64, now_ns: i64, s: noescape ptr[sink]] return[i64] {
        return feed_bytes[self, a, n, now_ns, s];
    }

    // when the host should call feed with zero bytes, or -1
    op deadline[self: noescape ptr[parser]] return[i64] {
        return deadline_ns[self];
    }

    // what the host expects now (EXPECT_* bits); the next feed re-evaluates
    // a deferred unit
    op set_expect[self: noescape ptr[parser], bits: i64] {
        @unsafe {
            set self.expect = bits;
        };
    }

    // Drops the pending unit and mouse state, keeping expectations. With
    // keep_reply, a CSI unit that may begin a reply is kept, deferred.
    op reset[self: noescape ptr[parser], keep_reply: bool] {
        reset_parser[self, keep_reply];
    }
}

func parser_new[] return[parser] {
    return parser[
        state = ST_GROUND,
        alt = false,
        deferred = false,
        held = false,
        recovered = false,
        expected = 0,
        kind = 0,
        escaped = false,
        dstring = false,
        osc = false,
        matched = 0,
        intro = 0,
        expect = 0,
        unit = alloc[UNIT_MAX],
        unit_len = 0,
        since_ns = 0,
        x10_button = 0,
        buttons_held = 0,
        discarded = 0,
        batch_left = 0,
        tmp = alloc[16],
        f_vals = alloc[PARAMS_MAX * SUBPARAMS_MAX * 8],
        f_present = alloc[PARAMS_MAX * 8],
        f_sub = alloc[PARAMS_MAX * 8],
        f_count = 0,
        k_code = 0,
        k_mods = 0,
        k_action = KEY_PRESS,
        k_flags = 0,
        k_base = 0,
        k_text = alloc[SEQUENCE_MAX],
        k_tlen = 0,
        m_action = 0,
        m_button = 0,
        m_x = 0,
        m_y = 0,
        m_mods = 0,
    ];
}

// ---- state transitions ----------------------------------------------------------------------------------

private func go[p: noescape ptr[parser], st: i64] {
    @unsafe {
        set p.state     = st;
        set p.alt       = false;
        set p.deferred  = false;
        set p.held      = false;
        set p.recovered = false;
        set p.expected  = 0;
        set p.kind      = 0;
        set p.escaped   = false;
        set p.dstring   = false;
        set p.osc       = false;
        set p.matched   = 0;
        set p.intro     = 0;
    };
}

private func go_csi[p: noescape ptr[parser], alt: bool, deferred: bool, held: bool, recovered: bool] {
    @unsafe {
        go[p, ST_CSI];
        set p.alt       = alt;
        set p.deferred  = deferred;
        set p.held      = held;
        set p.recovered = recovered;
    };
}

private func go_string[p: noescape ptr[parser], kind: i64, escaped: bool, deferred: bool, recovered: bool] {
    @unsafe {
        go[p, ST_STRING];
        set p.kind      = kind;
        set p.escaped   = escaped;
        set p.deferred  = deferred;
        set p.recovered = recovered;
    };
}

private func go_discard[p: noescape ptr[parser], dstring: bool, escaped: bool, osc: bool] {
    @unsafe {
        go[p, ST_DISCARD];
        set p.dstring = dstring;
        set p.escaped = escaped;
        set p.osc     = osc;
    };
}

private func go_alt[p: noescape ptr[parser], st: i64, alt: bool] {
    @unsafe {
        go[p, st];
        set p.alt = alt;
    };
}

private func go_paste[p: noescape ptr[parser], matched: i64] {
    @unsafe {
        go[p, ST_PASTE];
        set p.matched = matched;
    };
}

// the state that `sentinel` holds for a bare introducer after a timed-out Escape
private func go_held[p: noescape ptr[parser], intro: i64] {
    if[intro == 91] {
        go_csi[p, false, true, true, true];
    } elif[intro == 93] {
        go_string[p, PROTO_OSC, false, true, true];
    } elif[intro == 80] {
        go_string[p, PROTO_DCS, false, true, true];
    } else {
        go_string[p, PROTO_APC, false, true, true];
    };
}

private func append[p: noescape ptr[parser], b: i64] {
    @unsafe {
        put_byte[p.unit, p.unit_len, b];
        set p.unit_len += 1;
    };
}

// ESC introducer, then the state set by the caller (go_* first, then begin)
private func begin[p: noescape ptr[parser], intro: i64] {
    @unsafe {
        put_byte[p.unit, 0, ESC];
        put_byte[p.unit, 1, intro];
        set p.unit_len = 2;
    };
}

private func escape[p: noescape ptr[parser]] {
    @unsafe {
        set p.unit_len = 0;
        go_alt[p, ST_ESCAPE, false];
    };
}

// the pending unit's address
private func unit[p: noescape ptr[parser]] return[i64] {
    @unsafe {
        return p.unit;
    };
}

private func ulen[p: noescape ptr[parser]] return[i64] {
    @unsafe {
        return p.unit_len;
    };
}

private func expects[p: noescape ptr[parser], bit: i64] return[bool] {
    @unsafe {
        return (p.expect & bit) != 0;
    };
}

// a one-byte key typed as itself
private func emit_typed[p: noescape ptr[parser], s: noescape ptr[sink], b: i64] {
    @unsafe {
        put_byte[p.tmp, 0, b];
        emit_key[s, 0, p.tmp, 1, b, 0, KEY_PRESS, FLAG_KEY_TYPED, 0, p.tmp, 1];
    };
}

// ---- feeding ---------------------------------------------------------------------------------------------

func feed_bytes[p: noescape ptr[parser], a: i64, n: i64, now_ns: i64, s: noescape ptr[sink]] return[i64] {
    @unsafe {
        if[!has_room[s]] {
            return 0;
        };
        // a new batch never extends a unit whose deadline already passed
        expire[p, now_ns, s];
        // a deferred paste start continues only into a read that begins with the rest of its marker and more
        if[p.state == ST_CSI && p.deferred && paste_prefix[p]] {
            expr skip = ulen[p] - 2;
            expr rest = 4 - skip;
            if[n > rest && starts_with_tail[a, n, "200~", skip]] {
                go_csi[p, false, false, false, false];
            };
        };
        mut used: i64 = 0;
        limit[used < n] {
            if[!has_room[s]] {
                break;
            };
            expr run = paste_run[p, a + used, n - used, s];
            if[run > 0] {
                append_paste[s, a + used, run];
                set used += run;
                continue;
            };
            set p.batch_left = n - used - 1;
            step[p, at[a, used], s];
            set used += 1;
        };
        if[used > 0] {
            set p.since_ns = now_ns;
        };
        return used;
    };
}

// a[0 until n] starts with lit[skip until lit.len]
private func starts_with_tail[a: i64, n: i64, lit: str, skip: i64] return[bool] {
    mut i = skip;
    limit[i < (lit.len as i64)][i += 1] {
        if[i - skip >= n || at[a, i - skip] != (lit[i] as i64)] {
            return false;
        };
    };
    return true;
}

func deadline_ns[p: noescape ptr[parser]] return[i64] {
    @unsafe {
        expr st = p.state;
        // A raw ESC ends at the read boundary, and the terminal sends Escape and Alt keys as
        // sequences. Due at once: an ESC that ended a read before the flag was set, and a
        // recovered unit once no sentinel holds it.
        if[expects[p, EXPECT_ESCAPE_PREFIX]] {
            mut due = false;
            if[st == ST_ESCAPE] {
                set due = p.batch_left == 0;
            } elif[st == ST_CSI] {
                set due = p.held && p.recovered && !expects[p, EXPECT_SENTINEL];
            } elif[st == ST_STRING] {
                set due = p.recovered && p.deferred && !expects[p, EXPECT_SENTINEL];
            };
            if[due] {
                return p.since_ns;
            };
            return 0 - 1;
        };
        mut waits = true;
        if[st == ST_GROUND || st == ST_EXPIRED || st == ST_PASTE || st == ST_UTF8] {
            set waits = false;
        } elif[st == ST_CSI] {
            set waits = !p.deferred || !deferrable[p];
        } elif[st == ST_STRING] {
            set waits = !expects[p, EXPECT_SENTINEL] || !(p.deferred || awaited_string[p]);
        } elif[st == ST_DISCARD] {
            set waits = !expects[p, EXPECT_SENTINEL] || !(p.dstring && awaited_string[p]);
        };
        if[waits] {
            return p.since_ns + TIMEOUT_NS;
        };
        return 0 - 1;
    };
}

func reset_parser[p: noescape ptr[parser], keep_reply: bool] {
    @unsafe {
        set p.x10_button   = 0;
        set p.buttons_held = 0;
        if[keep_reply && p.state == ST_CSI && (reply_shaped[p] || sentinel_held[p])] {
            // an ESC before the unit was a key pressed before the interruption
            expr held = p.held || sentinel_held[p];
            go_csi[p, false, true, held, false];
            return;
        };
        go[p, ST_GROUND];
        set p.unit_len = 0;
    };
}

// paste bytes without an ESC go straight into the open record
private func paste_run[p: noescape ptr[parser], a: i64, n: i64, s: noescape ptr[sink]] return[i64] {
    @unsafe {
        if[p.state != ST_PASTE || p.matched != 0] {
            return 0;
        };
        mut run: i64 = 0;
        limit[run < n && at[a, run] != ESC][run += 1] {
        };
        expr room = s.pay_cap - s.pay_len - PAYLOAD_PER_BYTE;
        if[room < run] {
            return room;
        };
        return run;
    };
}

private func expire[p: noescape ptr[parser], now_ns: i64, s: noescape ptr[sink]] {
    @unsafe {
        expr deadline = deadline_ns[p];
        if[deadline < 0 || now_ns < deadline] {
            return;
        };
        expr st = p.state;
        if[st == ST_ESCAPE] {
            escape_key[p, p.alt, s];
        } elif[st == ST_RECOVER] {
            expr intro = p.intro;
            if[expects[p, EXPECT_SENTINEL]] {
                go_held[p, intro];
                begin[p, intro];
            } else {
                go[p, ST_GROUND];
                emit_typed[p, s, intro];
            };
        } elif[st == ST_RECOVER_SGR] {
            go[p, ST_GROUND];
            emit_reply[s, unit[p] + 1, ulen[p] - 1, PROTO_CSI, FLAG_REPLY_FRAGMENT];
        } elif[st == ST_CSI] {
            if[!p.deferred && deferrable[p]] {
                expr held = sentinel_held[p] || kitty_held[p];
                go_csi[p, p.alt, true, held, false];
            } else {
                cut_short[p, p.alt, PROTO_CSI, 0, s];
            };
        } elif[st == ST_SS3] {
            cut_short[p, p.alt, PROTO_SS3, 0, s];
        } elif[st == ST_X10] {
            mut start: i64 = 0;
            if[p.recovered] {
                set start = 1;
            };
            cut_short[p, p.alt, PROTO_CSI, start, s];
        } elif[st == ST_STRING] {
            if[expects[p, EXPECT_SENTINEL] && ulen[p] == 2] {
                set p.deferred = true;
            } else {
                cut_short[p, false, p.kind, 0, s];
            };
        } elif[st == ST_DISCARD] {
            // after 20 ms of silence the rest of the garbage is more likely typing
            go[p, ST_GROUND];
        };
    };
}

private func step[p: noescape ptr[parser], byte: i64, s: noescape ptr[sink]] {
    @unsafe {
        mut pending = byte;
        limit[pending >= 0] {
            expr b      = pending;
            set pending = 0 - 1;
            expr st     = p.state;
            if[st == ST_GROUND] {
                ground[p, b, false, false, s];
            } elif[st == ST_EXPIRED] {
                // With escape_prefix the read end was the timeout: a `[` recovers only with its
                // next byte in the read, and a `_` too, as a held Kitty graphics reply.
                if[b == 91 && (p.batch_left > 0 || !expects[p, EXPECT_ESCAPE_PREFIX])] {
                    go[p, ST_RECOVER];
                    set p.intro = b;
                } elif[(expects[p, EXPECT_SENTINEL] || (expects[p, EXPECT_ESCAPE_PREFIX] && b == 95 && p.batch_left > 0)) && in_set[b, "[]P_"]] {
                    if[expects[p, EXPECT_ESCAPE_PREFIX]] {
                        go_held[p, b];
                        begin[p, b];
                    } else {
                        go[p, ST_RECOVER];
                        set p.intro = b;
                    };
                } else {
                    go[p, ST_GROUND];
                    set pending = b;
                };
            } elif[st == ST_UTF8] {
                if[utf8_continues[at[unit[p], 0], ulen[p], b]] {
                    append[p, b];
                    if[ulen[p] == p.expected] {
                        utf8_complete[p, p.alt, s];
                    };
                } else {
                    utf8_fallback[p, p.alt, s];
                    set pending = b;
                };
            } elif[st == ST_ESCAPE] {
                set pending = escape_byte[p, b, p.alt, s];
            } elif[st == ST_RECOVER] {
                expr intro = p.intro;
                expr next  = recovered_state[p, intro, b];
                if[next >= 0] {
                    // the Escape key was already emitted; the unit reinstates its ESC
                    enter_recovered[p, intro, b, next];
                    begin[p, intro];
                    if[next == ST_RECOVER_SGR] {
                        append[p, b];
                    } else {
                        set pending = b;
                    };
                } else {
                    go[p, ST_GROUND];
                    emit_typed[p, s, intro];
                    set pending = b;
                };
            } elif[st == ST_RECOVER_SGR] {
                set pending = recover_sgr_byte[p, b, s];
            } elif[st == ST_CSI] {
                expr alt = p.alt;
                if[!p.deferred] {
                    sequence_byte[p, b, alt, true, s];
                } elif[!continues_deferred[p, b, p.held]] {
                    cut_short[p, alt, PROTO_CSI, 0, s];
                    set pending = b;
                } elif[!p.held && b == 63] {
                    // only a Kitty keyboard reply continues a bare unit with `?`; it stays a reply
                    append[p, b];
                    set p.held = true;
                } elif[!p.held || b == 60 || b == 77] {
                    // a mouse report continues only a bare unit, which then is no longer held
                    go_csi[p, alt, false, false, false];
                    set pending = b;
                } elif[b >= 64] {
                    // the only final bytes that continue a held unit are reply finals
                    append[p, b];
                    go[p, ST_GROUND];
                    dispatch_csi[p, alt, true, s];
                } else {
                    sequence_byte[p, b, alt, true, s];
                };
            } elif[st == ST_SS3] {
                sequence_byte[p, b, p.alt, false, s];
            } elif[st == ST_X10] {
                if[b >= 1 && b <= 31] {
                    // payload bytes are offset by 32 and 0 is xterm's past-end marker,
                    // so another control byte means the report was cut short
                    mut start: i64 = 0;
                    if[p.recovered] {
                        set start = 1;
                    };
                    cut_short[p, p.alt, PROTO_CSI, start, s];
                    ground[p, b, false, false, s];
                } else {
                    append[p, b];
                    if[ulen[p] == 6] {
                        expr alt = p.alt;
                        go[p, ST_GROUND];
                        dispatch_x10[p, alt, s];
                    };
                };
            } elif[st == ST_STRING] {
                // with sentinel, a string whose first byte begins a reply is held
                if[p.deferred || (expects[p, EXPECT_SENTINEL] && ulen[p] == 2 && begins_reply[at[unit[p], 1], b])] {
                    expr c = continues_prefix[at[unit[p], 1], unit[p] + 2, ulen[p] - 2, b];
                    if[c >= 0] {
                        append[p, b];
                        set p.deferred = c == 0;
                    } else {
                        cut_short[p, false, p.kind, 0, s];
                        set pending = b;
                    };
                } else {
                    set pending = string_byte[p, b, p.kind, p.escaped, s];
                };
            } elif[st == ST_DISCARD] {
                set pending = discard_byte[p, b];
            } else {
                paste_byte[p, b, p.matched, s];
            };
        };
        // with escape_prefix, an ESC that ends the read is the Escape key at once
        if[expects[p, EXPECT_ESCAPE_PREFIX] && p.batch_left == 0 && p.state == ST_ESCAPE] {
            escape_key[p, p.alt, s];
        };
    };
}

// the recovered state is set from recovered_state's code (see there)
private func enter_recovered[p: noescape ptr[parser], intro: i64, b: i64, next: i64] {
    if[next == ST_RECOVER_SGR] {
        go[p, ST_RECOVER_SGR];
    } elif[next == ST_X10] {
        go[p, ST_X10];
        @unsafe {
            set p.recovered = true;
        };
    } elif[next == ST_CSI] {
        go_csi[p, false, false, false, true];
    } else {
        go_held[p, intro];
    };
}

// Escape, or Alt+Escape after another ESC; a later unit may still continue
// it, except a timed-out ESC ESC
private func escape_key[p: noescape ptr[parser], alt: bool, s: noescape ptr[sink]] {
    if[alt] {
        emit_key[s, 2, 0, 0, KEY_ESCAPE, MOD_ALT, KEY_PRESS, 0, 0, 0, 0];
    } else {
        emit_key[s, 1, 0, 0, KEY_ESCAPE, 0, KEY_PRESS, 0, 0, 0, 0];
    };
    if[alt && !expects[p, EXPECT_ESCAPE_PREFIX]] {
        go[p, ST_GROUND];
    } else {
        go[p, ST_EXPIRED];
    };
}

// one byte in ground state; `wesc`: its wire form has the ESC of an Alt prefix
private func ground[p: noescape ptr[parser], b: i64, alt: bool, wesc: bool, s: noescape ptr[sink]] {
    @unsafe {
        mut mods: i64 = 0;
        if[alt] {
            set mods = MOD_ALT;
        };
        expr ctrl = mods | MOD_CTRL;
        expr t    = p.tmp;
        put_byte[t, 0, b];
        mut esc: i64 = 0;
        if[wesc] {
            set esc = 1;
        };
        if[b == ESC] {
            escape[p];
        } elif[b == 13 || b == 10] {
            emit_key[s, esc, t, 1, KEY_ENTER, mods, KEY_PRESS, 0, 0, 0, 0];
        } elif[b == 9] {
            emit_key[s, esc, t, 1, KEY_TAB, mods, KEY_PRESS, 0, 0, 0, 0];
        } elif[b == 127 || b == 8] {
            emit_key[s, esc, t, 1, KEY_BACKSPACE, mods, KEY_PRESS, 0, 0, 0, 0];
        } elif[b == 0] {
            emit_key[s, esc, t, 1, 32, ctrl, KEY_PRESS, 0, 0, 0, 0];
        } elif[(b >= 1 && b <= 7) || b == 11 || b == 12 || (b >= 14 && b <= 26)] {
            emit_key[s, esc, t, 1, 97 + b - 1, ctrl, KEY_PRESS, 0, 0, 0, 0];
        } elif[b >= 28 && b <= 31] {
            emit_key[s, esc, t, 1, 92 + b - 28, ctrl, KEY_PRESS, 0, 0, 0, 0];
        } elif[b >= 32 && b <= 126] {
            if[alt] {
                emit_key[s, esc, t, 1, b, mods, KEY_PRESS, FLAG_KEY_TYPED, 0, 0, 0];
            } else {
                // the text is the wire form (no ESC here)
                emit_key[s, esc, t, 1, b, mods, KEY_PRESS, FLAG_KEY_TYPED, 0, t, 1];
            };
        } elif[b >= 194 && b <= 223] {
            begin_utf8[p, b, 2, alt];
        } elif[b >= 224 && b <= 239] {
            begin_utf8[p, b, 3, alt];
        } elif[b >= 240 && b <= 244] {
            begin_utf8[p, b, 4, alt];
        } else {
            eight_bit[p, b, wesc, s];
        };
    };
}

// a byte that is not UTF-8: terminals that set the eighth bit for Alt send Alt+ASCII so
private func eight_bit[p: noescape ptr[parser], b: i64, wesc: bool, s: noescape ptr[sink]] {
    @unsafe {
        expr ascii = b & 127;
        if[ascii == ESC] {
            put_byte[p.tmp, 0, b];
            mut esc: i64 = 0;
            if[wesc] {
                set esc = 1;
            };
            emit_key[s, esc, p.tmp, 1, KEY_ESCAPE, MOD_ALT, KEY_PRESS, 0, 0, 0, 0];
            return;
        };
        // the raw stays the 8-bit byte: ground writes tmp from ascii, so pass it through a wire
        ground_wire[p, ascii, b, wesc, s];
    };
}

// ground[ascii, alt] whose raw is the original byte w
private func ground_wire[p: noescape ptr[parser], ascii: i64, w: i64, wesc: bool, s: noescape ptr[sink]] {
    @unsafe {
        expr before = s.count;
        ground[p, ascii, true, wesc, s];
        // ground wrote tmp = ascii as the raw byte; the wire was w
        if[s.count > before] {
            expr r  = s.ev + before * E_WORDS * 8;
            expr ro = word[r, E_RAW_OFF] + word[r, E_RAW_LEN] - 1;
            put_byte[s.pay, ro, w];
        };
    };
}

private func begin_utf8[p: noescape ptr[parser], lead: i64, n: i64, alt: bool] {
    @unsafe {
        put_byte[p.unit, 0, lead];
        set p.unit_len = 1;
        go_alt[p, ST_UTF8, alt];
        set p.expected = n;
    };
}

private func utf8_complete[p: noescape ptr[parser], alt: bool, s: noescape ptr[sink]] {
    go[p, ST_GROUND];
    expr cp = utf8_decode[unit[p], ulen[p]];
    if[alt] {
        emit_key[s, 1, unit[p], ulen[p], cp, MOD_ALT, KEY_PRESS, FLAG_KEY_TYPED, 0, 0, 0];
    } else {
        emit_key[s, 0, unit[p], ulen[p], cp, 0, KEY_PRESS, FLAG_KEY_TYPED, 0, unit[p], ulen[p]];
    };
}

// not UTF-8 after all: every buffered byte is an eight-bit Alt key
private func utf8_fallback[p: noescape ptr[parser], alt: bool, s: noescape ptr[sink]] {
    @unsafe {
        go[p, ST_GROUND];
        expr n         = ulen[p];
        set p.unit_len = 0;
        // copy out first: eight_bit may begin a unit
        mut bytes: array[i64, 4] = [0, 0, 0, 0];
        mut i: i64               = 0;
        limit[i < n][i += 1] {
            set bytes[i] = at[unit[p], i];
        };
        set i = 0;
        limit[i < n][i += 1] {
            eight_bit[p, bytes[i], alt && i == 0, s];
        };
    };
}

private func utf8_decode[a: i64, n: i64] return[i64] {
    expr b0 = at[a, 0];
    if[n == 2] {
        return ((b0 & 31) << 6) | (at[a, 1] & 63);
    };
    if[n == 3] {
        return ((b0 & 15) << 12) | ((at[a, 1] & 63) << 6) | (at[a, 2] & 63);
    };
    return ((b0 & 7) << 18) | ((at[a, 1] & 63) << 12) | ((at[a, 2] & 63) << 6) | (at[a, 3] & 63);
}

// UTF-8 of cp at a; its length
private func utf8_encode[a: i64, cp: i64] return[i64] {
    if[cp < 128] {
        put_byte[a, 0, cp];
        return 1;
    };
    if[cp < 2048] {
        put_byte[a, 0, 192 | (cp >> 6)];
        put_byte[a, 1, 128 | (cp & 63)];
        return 2;
    };
    if[cp < 65536] {
        put_byte[a, 0, 224 | (cp >> 12)];
        put_byte[a, 1, 128 | ((cp >> 6) & 63)];
        put_byte[a, 2, 128 | (cp & 63)];
        return 3;
    };
    put_byte[a, 0, 240 | (cp >> 18)];
    put_byte[a, 1, 128 | ((cp >> 12) & 63)];
    put_byte[a, 2, 128 | ((cp >> 6) & 63)];
    put_byte[a, 3, 128 | (cp & 63)];
    return 4;
}

// Whether b can follow the `count` bytes of a scalar that starts with lead.
// The second byte's range excludes overlongs, surrogates, and scalars above
// U+10FFFF, so a prefix no byte can complete ends at once.
private func utf8_continues[lead: i64, count: i64, b: i64] return[bool] {
    mut low: i64  = 128;
    mut high: i64 = 191;
    if[count <= 1] {
        if[lead == 224] {
            set low = 160;
        } elif[lead == 237] {
            set high = 159;
        } elif[lead == 240] {
            set low = 144;
        } elif[lead == 244] {
            set high = 143;
        };
    };
    return b >= low && b <= high;
}

// the byte after ESC; returns a byte to reprocess, or -1
private func escape_byte[p: noescape ptr[parser], b: i64, alt: bool, s: noescape ptr[sink]] return[i64] {
    if[alt] {
        // only key sequences take the ESC ESC prefix; otherwise the first Escape is a key
        if[b == 91] {
            go_csi[p, true, false, false, false];
            begin[p, b];
        } elif[b == 79] {
            go_alt[p, ST_SS3, true];
            begin[p, b];
        } elif[b == ESC] {
            emit_escape[s];
        } else {
            emit_escape[s];
            go_alt[p, ST_ESCAPE, false];
            return b;
        };
        return 0 - 1;
    };
    if[b == 91] {
        go_csi[p, false, false, false, false];
        begin[p, b];
    } elif[b == 79] {
        go_alt[p, ST_SS3, false];
        begin[p, b];
    } elif[b == ESC] {
        go_alt[p, ST_ESCAPE, true];
    } elif[b == 93] {
        go_string[p, PROTO_OSC, false, false, false];
        begin[p, b];
    } elif[b == 80] {
        go_string[p, PROTO_DCS, false, false, false];
        begin[p, b];
    } elif[b == 95] {
        go_string[p, PROTO_APC, false, false, false];
        begin[p, b];
    } elif[b == 66 || b == 70] {
        // Terminal.app's old Option+Left and Option+Right
        go[p, ST_GROUND];
        @unsafe {
            put_byte[p.tmp, 0, b];
            mut code = KEY_RIGHT;
            if[b == 66] {
                set code = KEY_LEFT;
            };
            emit_key[s, 1, p.tmp, 1, code, MOD_ALT, KEY_PRESS, 0, 0, 0, 0];
        };
    } else {
        go[p, ST_GROUND];
        ground[p, b, true, true, s];
    };
    return 0 - 1;
}

private func recover_sgr_byte[p: noescape ptr[parser], b: i64, s: noescape ptr[sink]] return[i64] {
    if[(is_digit[b] || b == 59) && ulen[p] < SEQUENCE_MAX] {
        append[p, b];
        return 0 - 1;
    };
    if[b == 77 || b == 109] {
        go[p, ST_GROUND];
        append[p, b];
        expr u = unit[p];
        expr n = ulen[p];
        if[sgr_mouse[p, u + 3, n - 4, b == 77]] {
            emit_mouse[p, s, u, n];
        } else {
            emit_reply[s, u + 1, n - 1, PROTO_CSI, FLAG_REPLY_FRAGMENT];
        };
        return 0 - 1;
    };
    // recovery replies omit the reinstated ESC: raw bytes are reported as received
    go[p, ST_GROUND];
    emit_reply[s, unit[p] + 1, ulen[p] - 1, PROTO_CSI, FLAG_REPLY_FRAGMENT];
    return b;
}

private func sequence_byte[p: noescape ptr[parser], b: i64, alt: bool, csi: bool, s: noescape ptr[sink]] {
    @unsafe {
        mut proto = PROTO_SS3;
        if[csi] {
            set proto = PROTO_CSI;
        };
        if[b == ESC] {
            cut_short[p, alt, proto, 0, s];
            escape[p];
        } elif[b < 32 || b == 127] {
            // a control byte cannot continue a sequence: report the fragment and type the byte
            cut_short[p, alt, proto, 0, s];
            ground[p, b, false, false, s];
        } elif[csi && ulen[p] == 2 && b == 77] {
            append[p, b];
            go_alt[p, ST_X10, alt];
        } elif[csi && ulen[p] == 2 && b == 91] {
            // the Linux console sends F1 through F5 as ESC [ [ A through ESC [ [ E
            append[p, b];
        } elif[(b >= 64 && b <= 126) || (csi && b == 36 && ulen[p] > 2 && all_digits[unit[p] + 2, ulen[p] - 2])] {
            // rxvt ends Shift+Insert and similar keys with `$`, otherwise an intermediate
            append[p, b];
            // a reinstated unit follows an Escape key already emitted: it is never a second key
            expr reply_only = csi && p.recovered;
            go[p, ST_GROUND];
            if[csi] {
                dispatch_csi[p, alt, reply_only, s];
            } else {
                dispatch_ss3[p, alt, s];
            };
        } elif[ulen[p] >= SEQUENCE_MAX] {
            go_discard[p, false, false, false];
            set p.discarded += 1;
        } else {
            append[p, b];
        };
    };
}

private func string_byte[p: noescape ptr[parser], b: i64, kind: i64, escaped: bool, s: noescape ptr[sink]] return[i64] {
    @unsafe {
        if[escaped] {
            if[b == 92] {
                append[p, b];
                go[p, ST_GROUND];
                emit_reply[s, unit[p], ulen[p], kind, 0];
                return 0 - 1;
            };
            // the Escape starts a new unit: report the unterminated string without it
            set p.unit_len -= 1;
            emit_reply[s, unit[p], ulen[p], kind, FLAG_REPLY_FRAGMENT];
            escape[p];
            return b;
        };
        if[b == BEL && kind == PROTO_OSC] {
            // BEL ends only OSC; in DCS and APC it is payload
            go[p, ST_GROUND];
            if[ulen[p] < UNIT_MAX] {
                append[p, b];
                emit_reply[s, unit[p], ulen[p], PROTO_OSC, 0];
            } else {
                set p.discarded += 1;
            };
        } elif[b == ESC] {
            // keep room for the `\` that may complete the terminator
            if[ulen[p] + 2 <= UNIT_MAX] {
                append[p, b];
                go_string[p, kind, true, false, false];
            } else {
                go_discard[p, true, true, kind == PROTO_OSC];
                set p.discarded += 1;
            };
        } elif[ulen[p] >= UNIT_MAX] {
            go_discard[p, true, false, kind == PROTO_OSC];
            set p.discarded += 1;
        } else {
            append[p, b];
        };
        return 0 - 1;
    };
}

private func discard_byte[p: noescape ptr[parser], b: i64] return[i64] {
    @unsafe {
        expr osc = p.osc;
        if[!p.dstring] {
            if[b == ESC] {
                escape[p];
            } elif[b >= 64 && b <= 126] {
                go[p, ST_GROUND];
            };
            return 0 - 1;
        };
        if[p.escaped] {
            if[b == 92] {
                go[p, ST_GROUND];
                return 0 - 1;
            };
            escape[p];
            return b;
        };
        if[b == BEL && osc] {
            go[p, ST_GROUND];
        } elif[b == ESC] {
            go_discard[p, true, true, osc];
        };
        return 0 - 1;
    };
}

// the paste payload is opaque: only the exact end marker ESC [ 2 0 1 ~ ends it
private func paste_byte[p: noescape ptr[parser], b: i64, matched: i64, s: noescape ptr[sink]] {
    expr marker = "\x1b[201~";
    if[b == (marker[matched] as i64)] {
        if[matched + 1 == 6] {
            end_paste[s];
            go[p, ST_GROUND];
        } else {
            go_paste[p, matched + 1];
        };
        return;
    };
    @unsafe {
        append_paste[s, bitcast[marker.data, i64], matched];
        if[b == ESC] {
            go_paste[p, 1];
        } else {
            put_byte[p.tmp, 0, b];
            append_paste[s, p.tmp, 1];
            go_paste[p, 0];
        };
    };
}

/*
 * Reports a unit ended by something other than its terminator as a fragment,
 * from `start` (1 skips an ESC that recovery reinstated). After ESC ESC the
 * first Escape is a key. A recovered unit that matched no reply shape yet was
 * typing after an Escape key already emitted, so its introducer is typed.
 */
private func cut_short[p: noescape ptr[parser], alt: bool, proto: i64, start: i64, s: noescape ptr[sink]] {
    @unsafe {
        mut typed = false;
        if[p.state == ST_CSI] {
            set typed = p.recovered && all_digits[unit[p] + 2, ulen[p] - 2];
        } elif[p.state == ST_STRING] {
            set typed = p.recovered && p.deferred;
        };
        go[p, ST_GROUND];
        if[alt] {
            emit_escape[s];
        };
        if[!typed] {
            emit_reply[s, unit[p] + start, ulen[p] - start, proto, FLAG_REPLY_FRAGMENT];
            return;
        };
        expr intro = at[unit[p], 1];
        emit_key[s, 0, unit[p] + 1, 1, intro, 0, KEY_PRESS, FLAG_KEY_TYPED, 0, unit[p] + 1, 1];
        // with escape_prefix, a recovered APC that matched no Kitty graphics reply is at most G and a key letter: type it
        if[proto == PROTO_APC && expects[p, EXPECT_ESCAPE_PREFIX]] {
            // copy out first: typing a byte may begin a unit (at most G, a letter and =)
            expr n                   = ulen[p];
            mut bytes: array[i64, 8] = [0, 0, 0, 0, 0, 0, 0, 0];
            mut i: i64               = 2;
            limit[i < n && i < 8][i += 1] {
                set bytes[i] = at[unit[p], i];
            };
            set i = 2;
            limit[i < n && i < 8][i += 1] {
                ground[p, bytes[i], false, false, s];
            };
        } elif[ulen[p] > 2] {
            emit_reply[s, unit[p] + 2, ulen[p] - 2, proto, FLAG_REPLY_FRAGMENT];
        };
    };
}

// ---- dispatch -------------------------------------------------------------------------------------------

// reply_only: a held unit, which never decodes as a key
private func dispatch_csi[p: noescape ptr[parser], alt: bool, reply_only: bool, s: noescape ptr[sink]] {
    @unsafe {
        expr u      = unit[p];
        expr n      = ulen[p];
        expr params = u + 2;
        expr pn     = n - 3;
        expr final  = at[u, n - 1];
        if[final == 126 && pn == 3 && at[params, 0] == 50 && at[params, 1] == 48 && at[params, 2] == 48] {
            if[alt] {
                emit_escape[s];
            };
            go_paste[p, 0];
            start_paste[s, true];
            return;
        };
        if[pn == 0 && (final == 73 || final == 79)] {
            if[alt] {
                emit_escape[s];
            };
            expr ro = s.pay_len;
            copy_in[s, u, n];
            mut gained: i64 = 0;
            if[final == 73] {
                set gained = 1;
            };
            push[s, KIND_FOCUS, gained, 0, 0, ro, n, s.pay_len, 0];
            return;
        };
        if[pn > 0 && at[params, 0] == 60] {
            mut mouse = false;
            if[final == 77 || final == 109] {
                set mouse = sgr_mouse[p, params + 1, pn - 1, final == 77];
            };
            if[alt] {
                emit_escape[s];
            };
            if[mouse] {
                emit_mouse[p, s, u, n];
                return;
            };
            emit_reply[s, u, n, PROTO_CSI, 0];
            return;
        };
        mut cursor_report = false;
        mut decoded       = false;
        if[pn > 0 && at[params, 0] == 91] {
            if[!reply_only] {
                set decoded = bracket_key[p, params + 1, pn - 1, final];
            };
        } elif[fields_parse[p, params, pn]] {
            // private-prefixed and intermediate-bearing sequences are never keys
            set cursor_report = final == 82 && p.f_count == 2 && fields_single[
                p,
                0,
            ] >= 0 && fields_single[p, 1] >= 0;
            if[!reply_only] {
                set decoded = csi_key[p, params, pn, final];
            };
        };
        if[decoded] {
            emit_decoded_key[p, s, alt, u, n];
            return;
        };
        if[alt] {
            emit_escape[s];
        };
        mut flags: i64 = 0;
        if[cursor_report] {
            set flags = FLAG_REPLY_CURSOR;
        };
        emit_reply[s, u, n, PROTO_CSI, flags];
    };
}

private func csi_key[p: noescape ptr[parser], params: i64, pn: i64, final: i64] return[bool] {
    @unsafe {
        if[final == 117] {
            return kitty_key[p, params, pn];
        };
        if[final == 126] {
            return tilde_key[p];
        };
        // rxvt marks Shift, Ctrl, and both with $, ^ and @ in place of ~
        if[final == 36 || final == 94 || final == 64] {
            if[p.f_count != 1 || !tilde_key[p]] {
                return false;
            };
            if[final == 36] {
                set p.k_mods = MOD_SHIFT;
            } elif[final == 94] {
                set p.k_mods = MOD_CTRL;
            } else {
                set p.k_mods = MOD_SHIFT | MOD_CTRL;
            };
            return true;
        };
        // F3 shares CSI R and CSI 1 ; N R with replies: Kitty sends F3 as CSI 13 ~, and
        // CSI 1 ; N R is a cursor position report while one is awaited
        if[final == 82] {
            if[expects[p, EXPECT_KITTY_KEYBOARD]] {
                return false;
            };
            if[p.f_count == 0] {
                key_reset[p, KEY_F1 + 2];
                return true;
            };
            if[p.f_count == 2 && !expects[p, EXPECT_CURSOR_POSITION] && fields_single[p, 0] == 1 && fields_single[p, 1] > 1] {
                key_reset[p, KEY_F1 + 2];
                set p.k_mods = mods_from_param[fields_single[p, 1]];
                return true;
            };
            return false;
        };
        if[(final >= 65 && final <= 72) || final == 80 || final == 81 || final == 83 || final == 90 || (final >= 97 && final <= 101)] {
            return letter_key[p, final];
        };
        return false;
    };
}

private func dispatch_ss3[p: noescape ptr[parser], alt: bool, s: noescape ptr[sink]] {
    expr u = unit[p];
    expr n = ulen[p];
    if[ss3_key[p, at[u, n - 1], u + 2, n - 3]] {
        emit_decoded_key[p, s, alt, u, n];
        return;
    };
    if[alt] {
        emit_escape[s];
    };
    emit_reply[s, u, n, PROTO_SS3, 0];
}

private func dispatch_x10[p: noescape ptr[parser], alt: bool, s: noescape ptr[sink]] {
    @unsafe {
        expr u    = unit[p];
        expr code = (at[u, 3] - 32) & 255;
        if[(code & 227) == 3] {
            // X10 reports every release as button 3: assume the last one pressed
            set p.m_action = MOUSE_UP;
            set p.m_button = p.x10_button;
        } else {
            // only a press of button 3 without motion, wheel, or extra bits has no event
            mouse_kind[p, code, false];
        };
        set p.m_mods = mouse_modifiers[code];
        // coordinates are one-based after the offset; xterm's 0 wraps to cell 223
        set p.m_x = (at[u, 4] - 33) & 255;
        set p.m_y = (at[u, 5] - 33) & 255;
        if[alt] {
            emit_escape[s];
        };
        emit_mouse[p, s, u, 6];
    };
}

// emits the decoded mouse event and tracks the buttons it leaves held
private func emit_mouse[p: noescape ptr[parser], s: noescape ptr[sink], raw: i64, n: i64] {
    @unsafe {
        expr action = p.m_action;
        expr button = p.m_button;
        if[button < 3] {
            expr bit = 1 << button;
            if[action == MOUSE_DOWN] {
                set p.buttons_held = p.buttons_held | bit;
            };
            if[action == MOUSE_UP] {
                set p.buttons_held = p.buttons_held & (7 ^^ bit);
            };
        };
        if[action == MOUSE_DOWN] {
            set p.x10_button = button & 255;
        };
        // the next X10 release, which names no button, releases the lowest one still held
        if[action == MOUSE_UP] {
            if[p.buttons_held == 0] {
                set p.x10_button = 0;
            } else {
                set p.x10_button = ctz[p.buttons_held];
            };
        };
        expr ro = s.pay_len;
        copy_in[s, raw, n];
        expr r = push[s, KIND_MOUSE, action, p.m_mods, button, ro, n, s.pay_len, 0];
        put[r, E_X, p.m_x];
        put[r, E_Y, p.m_y];
    };
}

// the decoded key, with the ESC of an Alt prefix
private func emit_decoded_key[p: noescape ptr[parser], s: noescape ptr[sink], alt: bool, u: i64, n: i64] {
    @unsafe {
        mut esc: i64 = 0;
        mut mods     = p.k_mods;
        if[alt] {
            set esc  = 1;
            set mods = mods | MOD_ALT;
        };
        emit_key[
            s,
            esc,
            u,
            n,
            p.k_code,
            mods,
            p.k_action,
            p.k_flags,
            p.k_base,
            p.k_text,
            p.k_tlen,
        ];
    };
}

// ---- deferral -------------------------------------------------------------------------------------------

// Whether a timed-out CSI may still be a mouse report, a Kitty key, or an
// awaited reply, which slow links can split. A bare ESC ESC [ would hold an
// Escape key.
private func deferrable[p: noescape ptr[parser]] return[bool] {
    @unsafe {
        expr params = unit[p] + 2;
        expr pn     = ulen[p] - 2;
        if[sentinel_held[p]] {
            return true;
        };
        if[pn == 0] {
            return !p.alt;
        };
        if[kitty_held[p]] {
            return true;
        };
        if[at[params, 0] == 60] {
            return all_of[params + 1, pn - 1, "0123456789;"];
        };
        return paste_prefix[p] || (expects[
            p,
            EXPECT_REPLIES,
        ] && reply_shaped[p]) || (expects[
            p,
            EXPECT_KITTY_KEYBOARD,
        ] && at[params, 0] != 63 && shape_of[params, pn, true] >= 0);
    };
}

// a CSI that is a cut paste start (ESC [ 2 0 0) owing no Escape key or recovered introducer
private func paste_prefix[p: noescape ptr[parser]] return[bool] {
    @unsafe {
        if[p.alt || p.recovered] {
            return false;
        };
        expr pn = ulen[p] - 2;
        if[pn > 3] {
            return false;
        };
        expr lit   = "200";
        mut i: i64 = 0;
        limit[i < pn][i += 1] {
            if[at[unit[p], 2 + i] != (lit[i] as i64)] {
                return false;
            };
        };
        return true;
    };
}

// whether the CSI parameters may begin a cursor position, pixel size, or private reply
private func reply_shaped[p: noescape ptr[parser]] return[bool] {
    expr params = unit[p] + 2;
    expr pn     = ulen[p] - 2;
    if[pn == 0] {
        return false;
    };
    expr c = at[params, 0];
    if[c == 60] {
        return false;
    };
    if[c == 63] {
        return all_of[params + 1, pn - 1, "0123456789;$"];
    };
    expr sh = shape_of[params, pn, false];
    if[sh < 0] {
        return false;
    };
    return shape_semis[sh] == 1 || (shape_semis[sh] == 2 && shape_first[sh] == 4);
}

// whether a string, or its discarded overflow, begins like a reply to a query the host sends
private func awaited_string[p: noescape ptr[parser]] return[bool] {
    return ulen[p] >= 3 && begins_reply[at[unit[p], 1], at[unit[p], 2]];
}

// a CSI of ? and digits that may be the reply to the current Kitty keyboard push's query
private func kitty_held[p: noescape ptr[parser]] return[bool] {
    return expects[
        p,
        EXPECT_KITTY_QUERY,
    ] && ulen[p] > 2 && at[unit[p], 2] == 63 && all_digits[unit[p] + 3, ulen[p] - 3];
}

// a bare ESC [ or a number that may still begin a reply while the host awaits its sentinel
private func sentinel_held[p: noescape ptr[parser]] return[bool] {
    return expects[p, EXPECT_SENTINEL] && all_digits[unit[p] + 2, ulen[p] - 2];
}

// The state code that a timed-out Escape, its introducer and b resume, or -1:
// ST_RECOVER_SGR, ST_X10 (recovered), ST_CSI (recovered), or ST_STRING for a
// held unit (go_held).
private func recovered_state[p: noescape ptr[parser], intro: i64, b: i64] return[i64] {
    @unsafe {
        if[intro == 91 && b == 60] {
            return ST_RECOVER_SGR;
        };
        // confirmed Kitty terminals send keys, replies, and focus this way, but no SS3 or X10 mouse
        if[expects[p, EXPECT_ESCAPE_PREFIX]] {
            if[in_set[b, "0123456789?>ABCDEFHIOPQS"]] {
                return ST_CSI;
            };
            return 0 - 1;
        };
        if[intro == 91 && b == 77] {
            return ST_X10;
        };
        if[intro == 91 && b == 63 && expects[p, EXPECT_KITTY_QUERY] && p.batch_left >= 2] {
            return ST_STRING;
        };
        if[!expects[p, EXPECT_SENTINEL] || !begins_reply[intro, b]] {
            return 0 - 1;
        };
        return ST_STRING;
    };
}

// Whether b continues a deferred CSI. Final bytes count only where they
// complete it, and with reply_only only reply finals do.
private func continues_deferred[p: noescape ptr[parser], b: i64, reply_only: bool] return[bool] {
    @unsafe {
        expr params = unit[p] + 2;
        expr pn     = ulen[p] - 2;
        expr digit  = is_digit[b];
        expr left   = p.batch_left;
        // a reply prefix continues a bare unit only while the host awaits the sentinel
        if[pn == 0] {
            return (b == 60 && left >= 1) || (b == 77 && left >= 3) || (expects[
                p,
                EXPECT_KITTY_QUERY,
            ] && b == 63 && left >= 2) || (expects[p, EXPECT_SENTINEL] && begins_reply[91, b]);
        };
        // with sentinel, a number continues toward a cursor or pixel size reply
        if[all_digits[params, pn]] {
            return expects[p, EXPECT_SENTINEL] && (digit || b == 59);
        };
        // whether the field being read has a digit; a mode report's $ follows its digits
        mut fe = pn;
        limit[fe > 0 && at[params, fe - 1] == 36][fe -= 1] {
        };
        expr has_digit = fe > 0 && is_digit[at[params, fe - 1]];
        expr c0        = at[params, 0];
        if[c0 == 60] {
            return digit || b == 59 || b == 77 || b == 109;
        };
        if[c0 == 63] {
            if[digit || b == 59 || b == 36] {
                return true;
            };
            if[contains[params, pn, 36]] {
                return has_digit && b == 121;
            };
            if[b == 99] {
                return has_digit || contains[params, pn, 59];
            };
            if[b == 110 || b == 117] {
                return has_digit;
            };
            return false;
        };
        expr kitty = expects[p, EXPECT_KITTY_KEYBOARD] && !reply_only;
        expr sh    = shape_of[params, pn, kitty];
        if[sh < 0] {
            return false;
        };
        if[digit || b == 58 || b == 59] {
            return true;
        };
        if[!has_digit] {
            return false;
        };
        expr kitty_final = b == 117 || (shape_semis[sh] == 1 && shape_segments[sh] > 1 && (b == 126 || (b >= 65 && b <= 90)));
        expr reply_final = (shape_semis[sh] == 1 && b == 82) || (shape_semis[sh] == 2 && shape_first[sh] == 4 && b == 116);
        return (kitty && kitty_final) || (expects[p, EXPECT_REPLIES] && reply_final);
    };
}

private func contains[a: i64, n: i64, b: i64] return[bool] {
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        if[at[a, i] == b] {
            return true;
        };
    };
    return false;
}

// Whether b after an introducer may begin a reply to a query the host sends:
// CSI ? or a digit; OSC digits; DCS > or a digit; APC G
private func begins_reply[intro: i64, b: i64] return[bool] {
    if[intro == 91] {
        return b == 63 || is_digit[b];
    };
    if[intro == 93] {
        return is_digit[b];
    };
    if[intro == 80] {
        return b == 62 || is_digit[b];
    };
    return b == 71;
}

// Whether b extends a held string's payload toward a reply prefix: -1 if it
// cannot, 1 once the prefix is complete, else 0
private func continues_prefix[intro: i64, pay: i64, pn: i64, b: i64] return[i64] {
    if[pn + 1 >= REPLY_PREFIX_MAX] {
        return 0 - 1;
    };
    if[intro == 93] {
        if[all_digits[pay, pn]] {
            if[is_digit[b]] {
                return 0;
            };
            if[b == 59 && pn > 0] {
                return 1;
            };
        };
    } elif[intro == 80] {
        if[pn == 0 && (b == 62 || is_digit[b])] {
            return 0;
        };
        if[pn == 1 && at[pay, 0] == 62 && b == 124] {
            return 1;
        };
        if[pn == 1 && is_digit[at[pay, 0]] && (b == 43 || b == 36)] {
            return 0;
        };
        if[pn == 2 && is_digit[at[pay, 0]] && (at[pay, 1] == 43 || at[pay, 1] == 36) && b == 114] {
            return 1;
        };
    } else {
        if[pn == 0 && b == 71] {
            return 0;
        };
        if[pn == 1 && ((b >= 65 && b <= 90) || (b >= 97 && b <= 122))] {
            return 0;
        };
        if[pn == 2 && b == 61] {
            return 1;
        };
    };
    return 0 - 1;
}

// ---- CSI parameters -------------------------------------------------------------------------------------

// Numeric CSI parameters: up to 16 `;` fields of up to 8 `:` subfields, into
// the parser's scratch. Extra fields and subfields are ignored; values
// saturate. False when the bytes are not only digits, `;` and `:`.
private func fields_parse[p: noescape ptr[parser], a: i64, n: i64] return[bool] {
    @unsafe {
        expr vals  = p.f_vals;
        expr pres  = p.f_present;
        expr subs  = p.f_sub;
        mut i: i64 = 0;
        limit[i < PARAMS_MAX][i += 1] {
            put[pres, i, 0];
            put[subs, i, 0];
        };
        set p.f_count = 0;
        if[n == 0] {
            return true;
        };
        mut field: i64 = 0;
        mut sub: i64   = 0;
        set p.f_count  = 1;
        put[subs, 0, 1];
        set i = 0;
        limit[i < n][i += 1] {
            expr b = at[a, i];
            if[is_digit[b]] {
                if[field < PARAMS_MAX && sub < SUBPARAMS_MAX] {
                    expr bit      = 1 << sub;
                    expr slot     = field * SUBPARAMS_MAX + sub;
                    mut prev: i64 = 0;
                    if[(word[pres, field] & bit) != 0] {
                        set prev = word[vals, slot];
                    };
                    put[vals, slot, sat32[prev * 10 + b - 48]];
                    put[pres, field, word[pres, field] | bit];
                };
            } elif[b == 59] {
                set field += 1;
                set sub = 0;
                if[field < PARAMS_MAX] {
                    set p.f_count += 1;
                    put[subs, field, 1];
                };
            } elif[b == 58] {
                set sub += 1;
                if[field < PARAMS_MAX && sub < SUBPARAMS_MAX] {
                    put[subs, field, word[subs, field] + 1];
                };
            } else {
                return false;
            };
        };
        return true;
    };
}

// field.sub, or -1 when it is absent
private func fields_get[p: noescape ptr[parser], field: i64, sub: i64] return[i64] {
    @unsafe {
        if[field >= p.f_count || sub >= word[p.f_sub, field]] {
            return 0 - 1;
        };
        if[(word[p.f_present, field] & (1 << sub)) == 0] {
            return 0 - 1;
        };
        return word[p.f_vals, field * SUBPARAMS_MAX + sub];
    };
}

// the field's value when it has exactly one subfield, else -1
private func fields_single[p: noescape ptr[parser], field: i64] return[i64] {
    @unsafe {
        if[field >= p.f_count || word[p.f_sub, field] != 1] {
            return 0 - 1;
        };
        return fields_get[p, field, 0];
    };
}

/*
 * The shape of a numeric CSI prefix, packed: semicolons | segments << 8 |
 * (first + 1) << 16, or -1. A number first (or with Kitty, a number with
 * alternate keys after `:`), then one or two more fields of up to three `:`
 * parts where each `:` follows a digit.
 */
private func shape_of[a: i64, n: i64, kitty: bool] return[i64] {
    // the first field
    mut fe: i64 = 0;
    limit[fe < n && at[a, fe] != 59][fe += 1] {
    };
    mut he: i64 = 0;
    limit[he < fe && at[a, he] != 58][he += 1] {
    };
    if[he == 0 || !all_digits[a, he]] {
        return 0 - 1;
    };
    if[he != fe && !(kitty && all_of[a, fe, "0123456789:"])] {
        return 0 - 1;
    };
    expr first        = parse_digits[a, he];
    mut semis: i64    = 0;
    mut segments: i64 = 0;
    mut i             = fe;
    limit[i < n] {
        // at a ';': the next field
        set i += 1;
        set semis += 1;
        if[semis > 2] {
            return 0 - 1;
        };
        mut end = i;
        limit[end < n && at[a, end] != 59][end += 1] {
        };
        mut count: i64 = 0;
        mut ps         = i;
        limit {
            mut pe = ps;
            limit[pe < end && at[a, pe] != 58][pe += 1] {
            };
            set count += 1;
            if[count > 3] {
                return 0 - 1;
            };
            // every part but the last must have a digit
            if[!all_digits[a + ps, pe - ps] || (pe < end && pe == ps)] {
                return 0 - 1;
            };
            if[pe >= end] {
                break;
            };
            set ps = pe + 1;
        };
        set segments = count;
        set i        = end;
    };
    if[semis == 0] {
        return 0 - 1;
    };
    return semis | (segments << 8) | ((sat32[first] + 1) << 16);
}

private func shape_semis[sh: i64] return[i64] {
    return sh & 255;
}

private func shape_segments[sh: i64] return[i64] {
    return (sh >> 8) & 255;
}

private func shape_first[sh: i64] return[i64] {
    return (sh >> 16) - 1;
}

// ---- keys -----------------------------------------------------------------------------------------------

private func key_reset[p: noescape ptr[parser], code: i64] {
    @unsafe {
        set p.k_code   = code;
        set p.k_mods   = 0;
        set p.k_action = KEY_PRESS;
        set p.k_flags  = 0;
        set p.k_base   = 0;
        set p.k_tlen   = 0;
    };
}

private func key_text[p: noescape ptr[parser], cp: i64] {
    @unsafe {
        set p.k_tlen += utf8_encode[p.k_text + p.k_tlen, cp];
    };
}

private func mods_from_param[v: i64] return[i64] {
    if[v <= 0 || v - 1 > 255] {
        return 0;
    };
    return v - 1;
}

// the modifiers and event type of the second parameter, mods[:event]
private func mods_action[p: noescape ptr[parser]] {
    @unsafe {
        mut m = fields_get[p, 1, 0];
        if[m < 0] {
            set m = 1;
        };
        set p.k_mods = mods_from_param[m];
        expr ev      = fields_get[p, 1, 1];
        if[ev == 2] {
            set p.k_action = KEY_REPEAT;
        } elif[ev == 3] {
            set p.k_action = KEY_RELEASE;
        } else {
            set p.k_action = KEY_PRESS;
        };
        if[ev >= 0] {
            set p.k_flags = FLAG_KEY_KITTY;
        };
    };
}

// Kitty's functional codes, with the legacy C0/DEL codes canonical; -1 if none
private func functional_key[code: i64] return[i64] {
    if[code == 27 || code == 57344] {
        return KEY_ESCAPE;
    };
    if[code == 13 || code == 57345] {
        return KEY_ENTER;
    };
    if[code == 9 || code == 57346] {
        return KEY_TAB;
    };
    if[code == 8 || code == 127 || code == 57347] {
        return KEY_BACKSPACE;
    };
    if[code >= 57348 && code <= KEY_FUNCTIONAL_LAST] {
        return code;
    };
    return 0 - 1;
}

// what a printable keypad key inserts, or -1
private func keypad_text[code: i64] return[i64] {
    if[code >= KEY_KP_0 && code <= KEY_KP_0 + 9] {
        return 48 + code - KEY_KP_0;
    };
    if[code == 57409] { return 46; };
    if[code == 57410] { return 47; };
    if[code == 57411] { return 42; };
    if[code == 57412] { return 45; };
    if[code == 57413] { return 43; };
    if[code == 57415] { return 61; };
    if[code == 57416] { return 44; };
    return 0 - 1;
}

// xterm's CSI 27 ; mods ; code ~: a character code, so only the C0/DEL keys are functional
private func code_key[p: noescape ptr[parser], code: i64, mods: i64] return[bool] {
    @unsafe {
        if[code < KEY_FUNCTIONAL_FIRST] {
            expr f = functional_key[code];
            if[f >= 0] {
                key_reset[p, f];
                set p.k_mods = mods;
                return true;
            };
        };
        if[code == 0 || !is_scalar[code] || is_control[code]] {
            return false;
        };
        key_reset[p, code];
        set p.k_mods  = mods;
        set p.k_flags = FLAG_KEY_TYPED;
        key_text[p, code];
        return true;
    };
}

// CSI code[:shifted[:base]] ; mods[:event] ; text[:text...] u
private func kitty_key[p: noescape ptr[parser], params: i64, pn: i64] return[bool] {
    @unsafe {
        expr code = fields_get[p, 0, 0];
        if[code < 0] {
            return false;
        };
        key_reset[p, code];
        mods_action[p];
        set p.k_flags = FLAG_KEY_KITTY;
        // the text's scalars, read from the bytes because they may outnumber the subfields
        mut i: i64    = 0;
        mut semi: i64 = 0;
        limit[i < pn && semi < 2][i += 1] {
            if[at[params, i] == 59] {
                set semi += 1;
            };
        };
        if[semi == 2] {
            mut end = i;
            limit[end < pn && at[params, end] != 59][end += 1] {
            };
            mut ps = i;
            limit[ps <= end] {
                mut pe = ps;
                limit[pe < end && at[params, pe] != 58][pe += 1] {
                };
                expr cp = parse_digits[params + ps, pe - ps];
                if[cp != 0 && is_scalar[cp] && !is_control[cp]] {
                    key_text[p, cp];
                };
                set ps = pe + 1;
            };
        };
        // text without a key, such as input method output
        if[code == 0] {
            return p.k_tlen > 0;
        };
        expr f = functional_key[code];
        if[f >= 0] {
            set p.k_code = f;
            if[p.k_tlen == 0] {
                expr t = keypad_text[f];
                if[t >= 0] {
                    key_text[p, t];
                };
            };
            return true;
        };
        if[!is_scalar[code] || is_control[code]] {
            return false;
        };
        expr base = fields_get[p, 0, 2];
        if[base > 0 && is_scalar[base]] {
            set p.k_base = base;
        };
        if[p.k_tlen == 0] {
            mut cp = code;
            if[(p.k_mods & MOD_SHIFT) != 0] {
                expr shifted = fields_get[p, 0, 1];
                if[shifted > 0 && is_scalar[shifted] && !is_control[shifted]] {
                    set cp = shifted;
                } else {
                    expr up = upper[code];
                    if[up >= 0] {
                        set cp = up;
                    };
                };
            };
            key_text[p, cp];
        };
        return true;
    };
}

// CSI number [; mods[:event]] ~, and xterm's CSI 27 ; mods ; code ~
private func tilde_key[p: noescape ptr[parser]] return[bool] {
    @unsafe {
        expr number = fields_get[p, 0, 0];
        if[number < 0] {
            return false;
        };
        mut code: i64 = 0 - 1;
        if[number == 1 || number == 7] {
            set code = KEY_HOME;
        } elif[number == 2] {
            set code = KEY_INSERT;
        } elif[number == 3] {
            set code = KEY_DELETE;
        } elif[number == 4 || number == 8] {
            set code = KEY_END;
        } elif[number == 5] {
            set code = KEY_PAGE_UP;
        } elif[number == 6] {
            set code = KEY_PAGE_DOWN;
        } elif[number >= 11 && number <= 15] {
            set code = KEY_F1 + number - 11;
        } elif[number >= 17 && number <= 21] {
            set code = KEY_F1 + number - 12;
        } elif[number >= 23 && number <= 26] {
            set code = KEY_F1 + number - 13;
        } elif[number == 28] {
            set code = KEY_F1 + 14;
        } elif[number == 29] {
            // xterm, Kitty and VTE send Menu here; rxvt sends Shift+F6
            set code = KEY_MENU;
        } elif[number >= 31 && number <= 34] {
            set code = KEY_F1 + number - 15;
        } elif[number == 27] {
            expr c = fields_get[p, 2, 0];
            if[c < 0] {
                return false;
            };
            mut m = fields_get[p, 1, 0];
            if[m < 0] {
                set m = 1;
            };
            return code_key[p, c, mods_from_param[m]];
        } elif[number == KEY_KP_BEGIN] {
            set code = KEY_KP_BEGIN;
        } else {
            return false;
        };
        key_reset[p, code];
        mods_action[p];
        return true;
    };
}

// CSI [1 ; mods[:event]] letter, or CSI mods letter from older terminals
private func letter_key[p: noescape ptr[parser], letter: i64] return[bool] {
    @unsafe {
        expr count = p.f_count;
        key_reset[p, 0];
        if[count == 1] {
            mut m = fields_get[p, 0, 0];
            if[m < 0] {
                set m = 1;
            };
            set p.k_mods = mods_from_param[m];
        } elif[count == 2] {
            mut f0 = fields_get[p, 0, 0];
            if[f0 < 0] {
                set f0 = 1;
            };
            if[f0 != 1] {
                return false;
            };
            mods_action[p];
        } elif[count != 0] {
            return false;
        };
        mut code: i64 = 0 - 1;
        if[letter == 65 || letter == 97] {
            set code = KEY_UP;
        } elif[letter == 66 || letter == 98] {
            set code = KEY_DOWN;
        } elif[letter == 67 || letter == 99] {
            set code = KEY_RIGHT;
        } elif[letter == 68 || letter == 100] {
            set code = KEY_LEFT;
        } elif[letter == 69 || letter == 101] {
            set code = KEY_KP_BEGIN;
        } elif[letter == 70] {
            set code = KEY_END;
        } elif[letter == 72] {
            set code = KEY_HOME;
        } elif[letter == 80] {
            set code = KEY_F1;
        } elif[letter == 81] {
            set code = KEY_F1 + 1;
        } elif[letter == 83] {
            set code = KEY_F1 + 3;
        } elif[letter == 90] {
            set code = KEY_TAB;
        } else {
            return false;
        };
        set p.k_code = code;
        // rxvt reports Shift with the arrow letters in lowercase; CSI Z is Shift+Tab
        if[letter == 90 || (letter >= 97 && letter <= 101)] {
            set p.k_mods = p.k_mods | MOD_SHIFT;
        };
        return true;
    };
}

// the Linux console's F1 to F5, CSI [ A to CSI [ E, and PuTTY's CSI [ number ~
private func bracket_key[p: noescape ptr[parser], params: i64, pn: i64, final: i64] return[bool] {
    if[pn == 0 && final >= 65 && final <= 69] {
        key_reset[p, KEY_F1 + final - 65];
        return true;
    };
    if[final != 126] {
        return false;
    };
    if[!fields_parse[p, params, pn]] {
        return false;
    };
    return tilde_key[p];
}

// ESC O [mods] final
private func ss3_key[p: noescape ptr[parser], final: i64, params: i64, pn: i64] return[bool] {
    @unsafe {
        if[!all_digits[params, pn]] {
            return false;
        };
        key_reset[p, 0];
        mut m: i64 = 1;
        if[pn > 0] {
            set m = parse_digits[params, pn];
        };
        set p.k_mods    = mods_from_param[m];
        mut keypad: i64 = 0 - 1;
        if[final == 88] {
            set keypad = 61;
        } elif[final == 106] {
            set keypad = 42;
        } elif[final == 107] {
            set keypad = 43;
        } elif[final == 108] {
            set keypad = 44;
        } elif[final == 109] {
            set keypad = 45;
        } elif[final == 110] {
            set keypad = 46;
        } elif[final == 111] {
            set keypad = 47;
        } elif[final >= 112 && final <= 121] {
            set keypad = 48 + final - 112;
        };
        if[keypad >= 0] {
            set p.k_code = keypad;
            key_text[p, keypad];
            return true;
        };
        mut code: i64 = 0 - 1;
        if[final == 65 || final == 97] {
            set code = KEY_UP;
        } elif[final == 66 || final == 98] {
            set code = KEY_DOWN;
        } elif[final == 67 || final == 99] {
            set code = KEY_RIGHT;
        } elif[final == 68 || final == 100] {
            set code = KEY_LEFT;
        } elif[final == 69 || final == 101] {
            set code = KEY_KP_BEGIN;
        } elif[final == 70] {
            set code = KEY_END;
        } elif[final == 72] {
            set code = KEY_HOME;
        } elif[final == 77] {
            set code = KEY_ENTER;
        } elif[final >= 80 && final <= 83] {
            set code = KEY_F1 + final - 80;
        } else {
            return false;
        };
        set p.k_code = code;
        // rxvt reports Ctrl with the SS3 arrow letters in lowercase
        if[final >= 97 && final <= 101] {
            set p.k_mods = p.k_mods | MOD_CTRL;
        };
        return true;
    };
}

// ---- mouse ----------------------------------------------------------------------------------------------

private func mouse_modifiers[code: i64] return[i64] {
    mut m: i64 = 0;
    if[(code & 4) != 0] {
        set m = m | MOD_SHIFT;
    };
    if[(code & 8) != 0] {
        set m = m | MOD_ALT;
    };
    if[(code & 16) != 0] {
        set m = m | MOD_CTRL;
    };
    return m;
}

// Decodes an xterm button code into m_action / m_button: buttons 0 to 2 (3
// is none), +32 motion, +64 wheel, +128 extra buttons (reported from 8).
// False when it is no event.
private func mouse_kind[p: noescape ptr[parser], code: i64, release: bool] return[bool] {
    @unsafe {
        expr low   = code & 3;
        mut button = low;
        if[(code & 128) != 0] {
            set button = 8 + low;
        } elif[low == 3] {
            set button = MOUSE_NONE;
        };
        expr held = p.buttons_held;
        if[(code & 32) != 0] {
            if[button != MOUSE_NONE && (code & 64) == 0] {
                set p.m_action = MOUSE_DRAG;
                set p.m_button = button;
                return true;
            };
            // URxvt names the wheel in motion after a wheel tick until the next button event
            if[(code & 64) != 0 && held != 0] {
                set p.m_action = MOUSE_DRAG;
                set p.m_button = ctz[held];
                return true;
            };
            set p.m_action = MOUSE_MOVE;
            set p.m_button = MOUSE_NONE;
            return true;
        };
        if[(code & 64) != 0] {
            // a wheel release carries nothing
            if[release] {
                return false;
            };
            set p.m_action = MOUSE_SCROLL;
            set p.m_button = low;
            return true;
        };
        if[button == MOUSE_NONE] {
            return false;
        };
        set p.m_button = button;
        if[release] {
            set p.m_action = MOUSE_UP;
        } else {
            set p.m_action = MOUSE_DOWN;
        };
        return true;
    };
}

// CSI < button ; column ; row M|m, with one-based coordinates
private func sgr_mouse[p: noescape ptr[parser], a: i64, n: i64, pressed: bool] return[bool] {
    @unsafe {
        if[!fields_parse[p, a, n] || p.f_count != 3] {
            return false;
        };
        expr code   = fields_single[p, 0];
        expr column = fields_single[p, 1];
        expr row    = fields_single[p, 2];
        if[code < 0 || column < 0 || row < 0] {
            return false;
        };
        if[!mouse_kind[p, code, !pressed]] {
            return false;
        };
        set p.m_mods = mouse_modifiers[code];
        set p.m_x    = coord[column];
        set p.m_y    = coord[row];
        return true;
    };
}

// a one-based coordinate, zero-based and clamped to u16
private func coord[v: i64] return[i64] {
    mut c = v - 1;
    if[c < 0] {
        set c = 0;
    };
    if[c > 65535] {
        return 65535;
    };
    return c;
}

// Single-scalar uppercase for the scripts keyboards type, so Kitty's
// Shift+key without a shifted code still inserts the shifted character; -1 if none
private func upper[c: i64] return[i64] {
    if[(c >= 97 && c <= 122) || (c >= 224 && c <= 246) || (c >= 248 && c <= 254) || (c >= 945 && c <= 961) || (c >= 963 && c <= 971) || (c >= 1072 && c <= 1103) || (c >= 65345 && c <= 65370)] {
        return c - 32;
    };
    if[c == 181] { return 924; };
    if[c == 255] { return 376; };
    if[c == 305] { return 73; };
    if[c == 383] { return 83; };
    if[c == 940] { return 902; };
    if[c >= 941 && c <= 943] { return c - 37; };
    if[c == 962] { return 931; };
    if[c == 972] { return 908; };
    if[c == 973 || c == 974] { return c - 63; };
    if[c >= 1104 && c <= 1119] { return c - 80; };
    if[c >= 1377 && c <= 1414] { return c - 48; };
    if[(c >= 256 && c <= 303) || (c >= 306 && c <= 311) || (c >= 330 && c <= 375) || (c >= 1120 && c <= 1153) || (c >= 1162 && c <= 1215) || (c >= 1232 && c <= 1327) || (c >= 7680 && c <= 7829) || (c >= 7840 && c <= 7935)] {
        if[(c & 1) == 1] {
            return c - 1;
        };
        return 0 - 1;
    };
    if[(c >= 313 && c <= 328) || (c >= 377 && c <= 382) || (c >= 1217 && c <= 1230)] {
        if[(c & 1) == 0] {
            return c - 1;
        };
        return 0 - 1;
    };
    return 0 - 1;
}
