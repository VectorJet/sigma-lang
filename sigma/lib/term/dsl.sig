/*
 * term/dsl — ergonomic, declarative building blocks over term::ui.
 *
 * State that term::ui asks callers to own and pass by address (list
 * selections, input boxes, scroll offsets, split ratios, toggles) is kept per
 * name inside the view, so apps rarely write addr[..] or make integer ids:
 *
 *   mut v = dsl::new[session::MOUSE];
 *   expr vp = addr[v];
 *   limit[vp.frame[100]] {
 *       vp.box["main", layout::style[].grow[].pad[1]];
 *       vp.label["Hello", layout::style[].bold[]];
 *       vp.close[];
 *   };
 *
 * Names are strings; ui::id hashes them. Stateful builders keep their state
 * by name across frames. A view is driven by calling methods on addr[v].
 */

mode[functional];

use[max, min from std::core::order];
use[term::input];
use[term::keymap];
use[term::layout];
use[term::screen];
use[term::session];
use[term::ui];
use[Block, alloc, put, put_byte, text_at, word from term::heapbuf];

// ---- responsive breakpoints ------------------------------------------------------------------------------

const W_NARROW: i64  = 0; // fewer than 40 columns
const W_COMPACT: i64 = 1; // 40 .. 79
const W_MEDIUM: i64  = 2; // 80 .. 119
const W_WIDE: i64    = 3; // 120 and up
const H_SHORT: i64   = 0; // fewer than 12 rows
const H_NORMAL: i64  = 1; // 12 .. 29
const H_TALL: i64    = 2; // 30 and up

func width_bp[w: i64] return[i64] {
    if[w < 40] { return W_NARROW; }
    if[w < 80] { return W_COMPACT; }
    if[w < 120] { return W_MEDIUM; }
    return W_WIDE;
}

func height_bp[h: i64] return[i64] {
    if[h < 12] { return H_SHORT; }
    if[h < 30] { return H_NORMAL; }
    return H_TALL;
}

func at_least_w[w: i64, bp: i64] return[bool] {
    return width_bp[w] >= bp;
}

func at_least_h[h: i64, bp: i64] return[bool] {
    return height_bp[h] >= bp;
}

// pick a value by width breakpoint (narrow / medium / wide)
func choose_w[T: type][w: i64, narrow: T, medium: T, wide: T] return[T] {
    expr bp = width_bp[w];
    if[bp <= W_COMPACT] { return narrow; }
    if[bp == W_MEDIUM] { return medium; }
    return wide;
}

// pick a value by height breakpoint (short / normal / tall)
func choose_h[T: type][h: i64, short: T, normal: T, tall: T] return[T] {
    expr bp = height_bp[h];
    if[bp == H_SHORT] { return short; }
    if[bp == H_NORMAL] { return normal; }
    return tall;
}

// a standalone breakpoint view for a known size
store Responsive {
    mut width:  i64;
    mut height: i64;

    op w_bp[self: Responsive] return[i64] { return width_bp[self.width]; }
    op h_bp[self: Responsive] return[i64] { return height_bp[self.height]; }
    op narrow[self: Responsive] return[bool] { return width_bp[self.width] == W_NARROW; }
    op compact[self: Responsive] return[bool] { return width_bp[self.width] <= W_COMPACT; }
    op wide[self: Responsive] return[bool] { return width_bp[self.width] >= W_MEDIUM; }
    op short[self: Responsive] return[bool] { return height_bp[self.height] == H_SHORT; }
    op tall[self: Responsive] return[bool] { return height_bp[self.height] >= H_TALL; }
    op columns[self: Responsive, narrow: i64, medium: i64, wide: i64] return[i64] {
        if[width_bp[self.width] <= W_COMPACT] { return narrow; }
        if[width_bp[self.width] == W_MEDIUM] { return medium; }
        return wide;
    }
}

func responsive_new[w: i64, h: i64] return[Responsive] {
    return Responsive[width = w, height = h];
}

// ---- human-readable keybindings ---------------------------------------------------------------------------

const KEY_COUNT: i64 = keymap::MAX_KEYS;

store KeySpec {
    mut ok:    bool;
    mut count: i64;
    mut codes: array[i64, 4];
    mut mods:  array[i64, 4];
}

private func str_eq_range[s: str, a: i64, b: i64, lit: str] return[bool] {
    if[b - a != (lit.len as i64)] { return false; };
    mut i: i64 = 0;
    limit[i < b - a][i += 1] {
        if[(s[a + i] as i64) != (lit[i] as i64)] { return false; };
    };
    return true;
}

private func mod_name[s: str, a: i64, b: i64] return[i64] {
    if[str_eq_range[s, a, b, "ctrl"] || str_eq_range[s, a, b, "control"] || str_eq_range[s, a, b, "C"]] {
        return input::MOD_CTRL;
    };
    if[str_eq_range[s, a, b, "alt"] || str_eq_range[s, a, b, "opt"] || str_eq_range[s, a, b, "meta"] || str_eq_range[s, a, b, "A"]] {
        return input::MOD_ALT;
    };
    if[str_eq_range[s, a, b, "shift"] || str_eq_range[s, a, b, "S"]] {
        return input::MOD_SHIFT;
    };
    if[str_eq_range[s, a, b, "super"] || str_eq_range[s, a, b, "cmd"] || str_eq_range[s, a, b, "win"] || str_eq_range[s, a, b, "M"]] {
        return input::MOD_SUPER;
    };
    return 0 - 1;
}

private func digit_char[c: i64] return[i64] {
    if[c >= 48 && c <= 57] { return c - 48; };
    return 0 - 1;
}

// a named key token -> code, or -1
private func key_name[s: str, a: i64, b: i64] return[i64] {
    if[str_eq_range[s, a, b, "enter"] || str_eq_range[s, a, b, "return"] || str_eq_range[s, a, b, "cr"]] {
        return input::KEY_ENTER;
    };
    if[str_eq_range[s, a, b, "tab"]] { return input::KEY_TAB; };
    if[str_eq_range[s, a, b, "esc"] || str_eq_range[s, a, b, "escape"]] { return input::KEY_ESCAPE; };
    if[str_eq_range[s, a, b, "space"]] { return 32; };
    if[str_eq_range[s, a, b, "backspace"] || str_eq_range[s, a, b, "bs"]] { return input::KEY_BACKSPACE; };
    if[str_eq_range[s, a, b, "delete"] || str_eq_range[s, a, b, "del"]] { return input::KEY_DELETE; };
    if[str_eq_range[s, a, b, "insert"] || str_eq_range[s, a, b, "ins"]] { return input::KEY_INSERT; };
    if[str_eq_range[s, a, b, "left"]] { return input::KEY_LEFT; };
    if[str_eq_range[s, a, b, "right"]] { return input::KEY_RIGHT; };
    if[str_eq_range[s, a, b, "up"]] { return input::KEY_UP; };
    if[str_eq_range[s, a, b, "down"]] { return input::KEY_DOWN; };
    if[str_eq_range[s, a, b, "home"]] { return input::KEY_HOME; };
    if[str_eq_range[s, a, b, "end"]] { return input::KEY_END; };
    if[str_eq_range[s, a, b, "pageup"] || str_eq_range[s, a, b, "pgup"] || str_eq_range[s, a, b, "prior"]] {
        return input::KEY_PAGE_UP;
    };
    if[str_eq_range[s, a, b, "pagedown"] || str_eq_range[s, a, b, "pgdn"] || str_eq_range[s, a, b, "next"]] {
        return input::KEY_PAGE_DOWN;
    };
    if[str_eq_range[s, a, b, "plus"]] { return 43; };
    if[str_eq_range[s, a, b, "minus"]] { return 45; };
    if[str_eq_range[s, a, b, "comma"]] { return 44; };
    if[str_eq_range[s, a, b, "slash"]] { return 47; };
    // F1 .. F12
    if[b - a >= 2 && (s[a] == 102 as u8 || s[a] == 70 as u8)] {
        mut v: i64 = 0;
        mut i: i64 = a + 1;
        limit[i < b][i += 1] {
            expr d = digit_char[s[i] as i64];
            if[d < 0] { return 0 - 1; };
            set v = v * 10 + d;
        };
        if[v >= 1 && v <= 12] { return input::KEY_F1 + (v - 1); };
    };
    return 0 - 1;
}

private func key_token[s: str, a: i64, b: i64] return[i64] {
    expr named = key_name[s, a, b];
    if[named >= 0] { return named; };
    if[b - a != 1] { return 0 - 1; };
    expr c = s[a] as i64;
    if[c >= 65 && c <= 90] { return c + 32; }; // 'A' -> 'a'; shift is added by the caller
    return c;
}

// parse one chord: modifiers separated by '+', then a key name or character.
// Returns the key code (or -1) and sets mods through out_mods.
private func parse_chord[s: str, a: i64, b: i64, out_mods: noescape ptr[i64]] return[i64] {
    @unsafe {
        mut pos       = a;
        mut mods: i64 = 0;
        mut key_a     = a;
        mut key_b     = b;
        limit[pos < b] {
            mut plus: i64 = 0 - 1;
            mut k         = pos;
            limit[k < b][k += 1] {
                if[s[k] == 43 as u8] {
                    set plus = k;
                    break;
                };
            };
            if[plus < 0 || plus == pos] {
                set key_a = pos;
                set key_b = b;
                break;
            };
            expr m = mod_name[s, pos, plus];
            if[m < 0] {
                set key_a = pos;
                set key_b = b;
                break;
            };
            set mods = mods | m;
            set pos  = plus + 1;
            if[pos >= b] {
                set key_a = plus;
                set key_b = plus + 1;
                break;
            };
        };
        expr code = key_token[s, key_a, key_b];
        if[code < 0] { return 0 - 1; };
        // an uppercase letter implies shift
        if[key_b - key_a == 1 && s[key_a] >= 65 as u8 && s[key_a] <= 90 as u8] {
            set mods = mods | input::MOD_SHIFT;
        };
        set deref[bitcast[out_mods, rawptr], i64] = mods;
        return code;
    };
}

private func parse_keyspec_into[spec: str, out: noescape ptr[KeySpec]] {
    set out.ok     = false;
    set out.count  = 0;
    expr n         = spec.len as i64;
    mut pos: i64   = 0;
    mut count: i64 = 0;
    limit[pos < n] {
        limit[pos < n && (spec[pos] == 32 as u8 || spec[pos] == 9 as u8)][pos += 1] {};
        if[pos >= n] { break; };
        mut end = pos;
        limit[end < n && spec[end] != 32 as u8 && spec[end] != 9 as u8][end += 1] {};
        if[count >= KEY_COUNT] { return; };
        mut mods: i64 = 0;
        expr code     = parse_chord[spec, pos, end, addr[mods]];
        if[code < 0] { return; };
        set out.codes[count] = code;
        set out.mods[count]  = mods;
        set count += 1;
        set pos = end;
    };
    set out.count = count;
    set out.ok    = count > 0;
}

func parse_keyspec[spec: str] return[KeySpec] {
    mut ks = KeySpec[ok = false, count = 0, codes = [0, 0, 0, 0], mods = [0, 0, 0, 0]];
    parse_keyspec_into[spec, addr[ks]];
    return ks;
}

/*
 * A keymap with human-readable bindings:
 *
 *   mut keys = dsl::keys_new[64];
 *   expr kb = addr[keys];
 *   kb.bind["ctrl+s", CMD_SAVE];
 *   kb.bind["g g", CMD_TOP];            // chord: two keys in sequence
 *   kb.bind["alt+enter", CMD_SUBMIT];
 *   kb.context_to[CTX_EDITOR];
 *   expr cmd = kb.dispatch[ctx, code, mods, now_ms];
 *
 * Specs name modifiers (ctrl, alt, shift, super and short forms C/A/S/M) and
 * a key (letter, digit, punctuation, named key, or F1..F12). Chords separate
 * keys with spaces.
 */
store Keys {
    mut km:       keymap::Keymap;
    mut layer:    i64;
    mut context:  i64;
    mut priority: i64;
    mut bad:      i64;

    op bind[self: noescape ptr[Keys], spec: str, command: i64] return[bool] {
        return self.bind_in[self.layer, self.context, self.priority, spec, command];
    }

    op bind_in[
        self: noescape ptr[Keys],
        layer: i64,
        context: i64,
        priority: i64,
        spec: str,
        command: i64,
    ] return[bool] {
        expr ks = parse_keyspec[spec];
        if[!ks.ok || ks.count < 1] {
            set self.bad += 1;
            return false;
        };
        mut codes: array[i64, 4] = [0, 0, 0, 0];
        mut mods: array[i64, 4]  = [0, 0, 0, 0];
        mut i: i64               = 0;
        limit[i < ks.count][i += 1] {
            set codes[i] = ks.codes[i];
            set mods[i]  = ks.mods[i];
        };
        expr ok = self.km.bind[
            layer,
            context,
            priority,
            codes[0 until (ks.count as u64)],
            mods[0 until (ks.count as u64)],
            command,
            0,
        ];
        if[!ok] { set self.bad += 1; };
        return ok;
    }

    op layer_to[self: noescape ptr[Keys], layer: i64] { set self.layer = layer; }
    op context_to[self: noescape ptr[Keys], context: i64] { set self.context = context; }
    op priority_to[self: noescape ptr[Keys], priority: i64] { set self.priority = priority; }

    op enable_layer[self: noescape ptr[Keys], layer: i64, on: bool] {
        self.km.enable_layer[layer, on];
    }

    op timeout[self: noescape ptr[Keys], ms: i64] { self.km.set_timeout[ms]; }
    op clear_pending[self: noescape ptr[Keys]] { self.km.clear_pending[]; }
    op dispatch[self: noescape ptr[Keys], context: i64, code: i64, mods: i64, now_ms: i64] return[i64] {
        return self.km.dispatch[context, code, mods, now_ms];
    }
    op flush[self: noescape ptr[Keys], now_ms: i64] return[i64] {
        return self.km.flush[now_ms];
    }
    op has_replay[self: noescape ptr[Keys]] return[bool] { return self.km.has_replay[]; }
    op take_replay[self: noescape ptr[Keys]] return[keymap::KeyInput] { return self.km.take_replay[]; }
    op keymap[self: noescape ptr[Keys]] return[ptr[keymap::Keymap]] {
        return addr[self.km];
    }
}

func keys_new[capacity: i64] return[Keys] {
    return Keys[km = keymap::keymap_new[capacity], layer = 1, context = 0, priority = 0, bad = 0];
}

// ---- the declarative view ---------------------------------------------------------------------------------

const SLOTS: i64     = 128;
const WORDS: i64     = 8; // per slot: key, then component state words
const INPUT_CAP: i64 = 1024;

const K_LIST: i64   = 1;
const K_INPUT: i64  = 2;
const K_SCROLL: i64 = 3;
const K_SPLIT: i64  = 4;
const K_TOGGLE: i64 = 5;

store dsl {
    mut app:         ui::app;
    mut slots:       Block; // SLOTS * WORDS words
    mut boxes:       Block; // SLOTS ui::textbox records
    mut toggles:     Block; // SLOTS bytes
    mut toast_buf:   Block;
    mut toast_len:   i64;
    mut toast_until: i64;
    mut toast_on:    bool;
    mut theme:       ui::Theme;

    // ---- loop ----
    op frame[self: noescape ptr[dsl], timeout_ms: i64] return[bool] { return self.app.frame[timeout_ms]; }
    op present[self: noescape ptr[dsl]] { self.app.present[]; }
    op finish[self: noescape ptr[dsl]] { self.app.finish[]; }
    op quit[self: noescape ptr[dsl]] { self.app.quit[]; }
    op close[self: noescape ptr[dsl]] { self.app.close[]; }
    op width[self: noescape ptr[dsl]] return[i64] { return self.app.width[]; }
    op height[self: noescape ptr[dsl]] return[i64] { return self.app.height[]; }
    op millis[self: noescape ptr[dsl]] return[i64] { return self.app.millis[]; }
    op app_ptr[self: noescape ptr[dsl]] return[ptr[ui::app]] { return addr[self.app]; }
    // Dispatch the key presses polled this frame through a Keys map and
    // return the first command (keymap::NONE when none). Only key presses are
    // consumed from the keymap's point of view; widgets still see the events.
    op poll_keys[self: noescape ptr[dsl], kb: noescape ptr[Keys], context: i64, now_ms: i64] return[i64] {
        expr a       = addr[self.app];
        expr sp      = a.session[];
        mut cmd: i64 = keymap::NONE;
        mut i: i64   = 0;
        limit[i < sp.count][i += 1] {
            if[sp.kind[i] == input::KIND_KEY && sp.action[i] != input::KEY_RELEASE] {
                expr c = kb.dispatch[context, sp.code[i], sp.mods[i], now_ms];
                if[c != keymap::NONE && c != keymap::PENDING && cmd == keymap::NONE] {
                    set cmd = c;
                };
            };
        };
        if[cmd == keymap::NONE] {
            expr f = kb.flush[now_ms];
            if[f != keymap::NONE && f != keymap::PENDING] { set cmd = f; };
        };
        return cmd;
    }

    op set_theme[self: noescape ptr[dsl], t: ui::Theme] {
        set self.theme = t;
        self.app.set_theme[t];
    }
    op title[self: noescape ptr[dsl], t: str] { self.app.title[t]; }
    op focused[self: noescape ptr[dsl], name: str] return[bool] { return self.app.focused[ui::id[name]]; }
    op hovered[self: noescape ptr[dsl], name: str] return[bool] { return self.app.hovered[ui::id[name]]; }
    op clicked[self: noescape ptr[dsl], name: str] return[bool] { return self.app.clicked[ui::id[name]]; }

    // ---- breakpoints ----
    op w_bp[self: noescape ptr[dsl]] return[i64] { return width_bp[self.app.width[]]; }
    op h_bp[self: noescape ptr[dsl]] return[i64] { return height_bp[self.app.height[]]; }
    op narrow[self: noescape ptr[dsl]] return[bool] { return width_bp[self.app.width[]] == W_NARROW; }
    op compact[self: noescape ptr[dsl]] return[bool] { return width_bp[self.app.width[]] <= W_COMPACT; }
    op wide[self: noescape ptr[dsl]] return[bool] { return width_bp[self.app.width[]] >= W_MEDIUM; }
    op short[self: noescape ptr[dsl]] return[bool] { return height_bp[self.app.height[]] == H_SHORT; }
    op tall[self: noescape ptr[dsl]] return[bool] { return height_bp[self.app.height[]] >= H_TALL; }

    // ---- containers ----
    // a panel: adds a rounded border when the style has none
    op box[self: noescape ptr[dsl], name: str, s: layout::Style] return[i64] {
        mut st = s;
        if[st.border_kind == layout::NO_BORDER] {
            set st = st.border[screen::BORDER_ROUNDED, self.theme.muted];
        };
        return self.app.open[ui::id[name], st];
    }

    op col[self: noescape ptr[dsl], name: str, s: layout::Style] return[i64] {
        return self.app.open[ui::id[name], s.column[]];
    }

    op row[self: noescape ptr[dsl], name: str, s: layout::Style] return[i64] {
        return self.app.open[ui::id[name], s.row[]];
    }

    // ---- leaves ----
    op label[self: noescape ptr[dsl], t: str, s: layout::Style] return[i64] {
        return self.app.label[t, s];
    }
    op spacer[self: noescape ptr[dsl]] { self.app.spacer[]; }
    op rule[self: noescape ptr[dsl]] { self.app.rule[]; }
    op progress[self: noescape ptr[dsl], value: i64, total: i64] { self.app.progress[value, total]; }
    op image[self: noescape ptr[dsl], img: noescape ptr[screen::image], cols: i64, rows: i64] {
        self.app.image[img, cols, rows];
    }
    op spinner[self: noescape ptr[dsl]] { self.app.spinner[]; }

    op button[self: noescape ptr[dsl], name: str, caption: str] return[bool] {
        return self.app.button[ui::id[name], caption];
    }

    // a checkbox whose state lives in the view under `name`; true when toggled
    op toggle[self: noescape ptr[dsl], name: str, caption: str] return[bool] {
        @unsafe {
            expr idx = ensure_slot[self, slot_key[name, K_TOGGLE]];
            expr bp  = bitcast[self.toggles.from[idx].address[1], ptr[bool]];
            return self.app.checkbox[ui::id[name], caption, bp];
        };
    }
    op toggle_on[self: noescape ptr[dsl], name: str] return[bool] {
        @unsafe {
            expr idx = find_slot[self, slot_key[name, K_TOGGLE]];
            if[idx < 0] { return false; };
            return deref[bitcast[self.toggles.from[idx].address[1], ptr[bool]]];
        };
    }
    op toggle_set[self: noescape ptr[dsl], name: str, v: bool] {
        @unsafe {
            expr idx                                                         = ensure_slot[self, slot_key[name, K_TOGGLE]];
            set deref[bitcast[self.toggles.from[idx].address[1], ptr[bool]]] = v;
        };
    }

    // ---- select ----
    // items, `rows` tall (0: grow), selection kept under `name`; true when
    // Enter or a click chose a row
    op select[self: noescape ptr[dsl], name: str, items: slice[str], rows: i64] return[bool] {
        @unsafe {
            expr idx = ensure_slot[self, slot_key[name, K_LIST]];
            expr lv = bitcast[
                self.slots.from[idx * WORDS * 8 + 8].address[sizeof(ui::listview) as i64],
                ptr[ui::listview],
            ];
            return self.app.list[ui::id[name], items, lv, rows];
        };
    }
    op select_index[self: noescape ptr[dsl], name: str] return[i64] {
        expr idx = find_slot[self, slot_key[name, K_LIST]];
        if[idx < 0] { return 0; };
        return word[self.slots.from[idx * WORDS * 8], 1];
    }
    op select_set[self: noescape ptr[dsl], name: str, i: i64] {
        expr idx = ensure_slot[self, slot_key[name, K_LIST]];
        put[self.slots.from[idx * WORDS * 8], 1, i];
    }
    op select_top[self: noescape ptr[dsl], name: str] return[i64] {
        expr idx = find_slot[self, slot_key[name, K_LIST]];
        if[idx < 0] { return 0; };
        return word[self.slots.from[idx * WORDS * 8], 2];
    }

    // ---- input ----
    // one-line field `width` cells wide (0: grow); true on Enter
    op input[self: noescape ptr[dsl], name: str, width: i64] return[bool] {
        expr idx = ensure_slot[self, slot_key[name, K_INPUT]];
        expr tb  = ensure_box[self, idx];
        return self.app.input[ui::id[name], tb, width];
    }
    op input_text[self: noescape ptr[dsl], name: str] return[str] {
        expr idx = find_slot[self, slot_key[name, K_INPUT]];
        if[idx < 0] {
            return "";
        };
        // a slot that never held a field has no textbox yet
        if[word[self.slots.from[idx * WORDS * 8], 1] == 0] {
            return "";
        };
        expr tb = ensure_box[self, idx];
        return text_at[tb.buf, tb.len];
    }
    op input_set[self: noescape ptr[dsl], name: str, s: str] {
        expr idx = ensure_slot[self, slot_key[name, K_INPUT]];
        expr tb  = ensure_box[self, idx];
        tb.clear[];
        tb.insert[s];
    }
    op input_clear[self: noescape ptr[dsl], name: str] {
        expr idx = ensure_slot[self, slot_key[name, K_INPUT]];
        expr tb  = ensure_box[self, idx];
        tb.clear[];
    }

    // ---- scroll box ----
    // opens a scrolling container whose offset is kept under `name`; close it
    // with close[]
    op scroll_box[self: noescape ptr[dsl], name: str, s: layout::Style] return[i64] {
        @unsafe {
            expr idx = ensure_slot[self, slot_key[name, K_SCROLL]];
            expr off = self.slots.from[idx * WORDS * 8 + 8];
            return self.app.scroll_open[ui::id[name], bitcast[off.address[8], ptr[i64]], s];
        };
    }
    op scroll_offset[self: noescape ptr[dsl], name: str] return[i64] {
        expr idx = find_slot[self, slot_key[name, K_SCROLL]];
        if[idx < 0] { return 0; };
        return word[self.slots.from[idx * WORDS * 8], 1];
    }
    op scroll_set[self: noescape ptr[dsl], name: str, off: i64] {
        expr idx = ensure_slot[self, slot_key[name, K_SCROLL]];
        put[self.slots.from[idx * WORDS * 8], 1, max[off, 0]];
    }
    op scroll_by[self: noescape ptr[dsl], name: str, delta: i64] {
        expr idx = ensure_slot[self, slot_key[name, K_SCROLL]];
        mut v    = word[self.slots.from[idx * WORDS * 8], 1] + delta;
        put[self.slots.from[idx * WORDS * 8], 1, max[v, 0]];
    }

    /*
     * ---- split pane ----
     * Open the split's outer container (a row when vertical is false, a
     * column when true). The ratio (10..90 percent) is kept under `name` and
     * dragged with the mouse on the divider. Follow with split_pane_a[],
     * close[], split_pane_divider[], split_pane_b[], close[], then close the
     * outer container.
     */
    op split_pane[self: noescape ptr[dsl], name: str, vertical: bool, s: layout::Style] return[i64] {
        expr idx = ensure_slot[self, slot_key[name, K_SPLIT]];
        expr at  = self.slots.from[idx * WORDS * 8];
        if[word[at, 1] == 0] { put[at, 1, 50]; };
        put[at, 3, (vertical as i64)];
        expr div_id   = split_div_id[name];
        expr outer_id = ui::id[name];
        expr pe       = self.app.pointer_event;
        expr ox       = self.app.rect_x[outer_id];
        expr oy       = self.app.rect_y[outer_id];
        expr ow       = self.app.rect_w[outer_id];
        expr oh       = self.app.rect_h[outer_id];
        expr dx       = self.app.rect_x[div_id];
        expr dy       = self.app.rect_y[div_id];
        expr dw       = self.app.rect_w[div_id];
        expr dh       = self.app.rect_h[div_id];
        mut dragging  = word[at, 2] != 0;
        expr px       = self.app.pointer_x[];
        expr py       = self.app.pointer_y[];
        if[pe.action == input::MOUSE_DOWN && ox >= 0 && dx >= 0 && px >= dx && py >= dy && px < dx + max[dw, 1] && py < dy + max[dh, 1]] {
            set dragging = true;
        };
        if[dragging && ow > 0 && oh > 0 && ox >= 0 && oy >= 0] {
            mut pct: i64 = 50;
            if[!vertical] {
                set pct = (px - ox) * 100 / ow;
            } else {
                set pct = (py - oy) * 100 / oh;
            };
            set pct = max[10, min[pct, 90]];
            put[at, 1, pct];
        };
        if[dragging && pe.action == input::MOUSE_UP] {
            set dragging = false;
        };
        put[at, 2, (dragging as i64)];
        mut st = s;
        if[vertical] { set st = st.column[]; } else { set st = st.row[]; };
        return self.app.open[outer_id, st];
    }

    // the first pane: its percentage of the split
    op split_pane_a[self: noescape ptr[dsl], name: str, s: layout::Style] return[i64] {
        expr idx = ensure_slot[self, slot_key[name, K_SPLIT]];
        expr at  = self.slots.from[idx * WORDS * 8];
        mut pct  = word[at, 1];
        if[pct == 0] { set pct = 50; };
        expr vert = word[at, 3] != 0;
        mut st    = s;
        if[vert] { set st = st.pct_y[pct]; } else { set st = st.pct_x[pct]; };
        return self.app.open[0, st];
    }

    // the divider cell: draws and hit-tests as the split handle
    op split_pane_divider[self: noescape ptr[dsl], name: str] {
        expr idx  = ensure_slot[self, slot_key[name, K_SPLIT]];
        expr at   = self.slots.from[idx * WORDS * 8];
        expr vert = word[at, 3] != 0;
        expr did  = split_div_id[name];
        mut st    = layout::style[].fg[self.theme.muted];
        if[vert] {
            set st = st.height[1].grow_x[1];
        } else {
            set st = st.width[1].grow_y[1];
        };
        if[word[at, 2] != 0 || self.app.hovered[did]] {
            set st = st.reverse[];
        };
        self.app.open[did, st];
        if[vert] {
            self.app.label["─", layout::style[].grow[]];
        } else {
            self.app.label["│", layout::style[].grow[]];
        };
        self.app.close[];
    }

    // the second pane: takes the leftover space
    op split_pane_b[self: noescape ptr[dsl], name: str, s: layout::Style] return[i64] {
        expr idx  = ensure_slot[self, slot_key[name, K_SPLIT]];
        expr at   = self.slots.from[idx * WORDS * 8];
        expr vert = word[at, 3] != 0;
        mut st    = s;
        if[vert] { set st = st.grow_y[1]; } else { set st = st.grow_x[1]; };
        return self.app.open[0, st];
    }

    op split_ratio[self: noescape ptr[dsl], name: str] return[i64] {
        expr idx = find_slot[self, slot_key[name, K_SPLIT]];
        if[idx < 0] { return 50; };
        expr pct = word[self.slots.from[idx * WORDS * 8], 1];
        if[pct == 0] { return 50; };
        return pct;
    }
    op split_set[self: noescape ptr[dsl], name: str, pct: i64] {
        expr idx = ensure_slot[self, slot_key[name, K_SPLIT]];
        put[self.slots.from[idx * WORDS * 8], 1, max[10, min[pct, 90]]];
    }
    op split_dragging[self: noescape ptr[dsl], name: str] return[bool] {
        expr idx = find_slot[self, slot_key[name, K_SPLIT]];
        if[idx < 0] { return false; };
        return word[self.slots.from[idx * WORDS * 8], 2] != 0;
    }

    // ---- modal ----
    // A centered dialog of w x h cells with a border and title. Close it with
    // modal_close[], which closes the overlay and the dialog.
    op modal[self: noescape ptr[dsl], name: str, title_s: str, w: i64, h: i64] return[i64] {
        self.app.open[0, layout::style[].column[].grow[].align[layout::CENTER, layout::CENTER]];
        expr i = self.app.open[
            ui::id[name],
            layout::style[].column[].width[w].height[h].border[screen::BORDER_ROUNDED, self.theme.accent].pad[1],
        ];
        self.app.title[title_s];
        return i;
    }

    op modal_close[self: noescape ptr[dsl]] {
        self.app.close[];
        self.app.close[];
    }

    // ---- toast ----
    op toast_show[self: noescape ptr[dsl], text: str, ttl_ms: i64] {
        expr n     = text.len as i64;
        expr b     = alloc[max[n, 1]];
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            put_byte[b, i, text[i] as i64];
        };
        set self.toast_buf   = b;
        set self.toast_len   = n;
        set self.toast_until = self.app.millis[] + max[ttl_ms, 1];
        set self.toast_on    = true;
    }
    op toast[self: noescape ptr[dsl], text: str] { self.toast_show[text, 2000]; }
    op toast_clear[self: noescape ptr[dsl]] {
        set self.toast_on  = false;
        set self.toast_len = 0;
    }
    op toast_text[self: noescape ptr[dsl]] return[str] {
        if[!self.toast_on || self.app.millis[] >= self.toast_until] {
            set self.toast_on = false;
            return "";
        };
        if[self.toast_len <= 0] { return ""; };
        return text_at[self.toast_buf, self.toast_len];
    }
    op toast_active[self: noescape ptr[dsl]] return[bool] {
        expr tt = self.toast_text[];
        return tt.len > 0;
    }
    // draws the active toast as a one-line bar; does nothing when none is active
    op toast_bar[self: noescape ptr[dsl], s: layout::Style] {
        expr t = self.toast_text[];
        if[t.len == 0] { return; };
        self.app.open[0, s.row[].grow_x[1].pad_x[1].bg[self.theme.accent].fg[screen::default_bg[]]];
        self.app.label[t, layout::style[].bold[]];
        self.app.close[];
    }

    // ---- status bar ----
    // a one-line bar: main text on the left, optional hints on the right
    op status_bar[self: noescape ptr[dsl], text: str, hints: str] {
        self.app.open[0, layout::style[].row[].grow_x[1].pad_x[1].gap[1].bg[screen::indexed[236]]];
        self.app.label[text, layout::style[].bold[]];
        self.app.spacer[];
        if[hints.len > 0] {
            self.app.label[hints, layout::style[].dim[]];
        };
        self.app.close[];
    }
}

func new[modes: i64] return[dsl] {
    return dsl[
        app = ui::app_new[modes],
        slots = alloc[SLOTS * WORDS * 8],
        boxes = alloc[SLOTS * (sizeof(ui::textbox) as i64)],
        toggles = alloc[SLOTS],
        toast_buf = alloc[1],
        toast_len = 0,
        toast_until = 0,
        toast_on = false,
        theme = ui::theme_default[],
    ];
}

// a headless view of w x h cells for term::test_host
func headless_new[w: i64, h: i64] return[dsl] {
    return dsl[
        app = ui::app_headless_new[w, h],
        slots = alloc[SLOTS * WORDS * 8],
        boxes = alloc[SLOTS * (sizeof(ui::textbox) as i64)],
        toggles = alloc[SLOTS],
        toast_buf = alloc[1],
        toast_until = 0,
        toast_on = false,
        theme = ui::theme_default[],
    ];
}

// ---- internal slot store ----------------------------------------------------------------------------------

private func slot_key[name: str, kind: i64] return[i64] {
    expr h = (ui::id[name] ^^ (kind *% 1099511628211)) *% 6364136223846793005;
    if[h == 0] { return 1; };
    return h;
}

private func find_slot[d: noescape ptr[dsl], key: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < SLOTS] {
        expr w = word[d.slots, i * WORDS];
        if[w == key] { return i; };
        if[w == 0] { return 0 - 1; };
        set i += 1;
    };
    return 0 - 1;
}

// first free slot, initialized
private func ensure_slot[d: noescape ptr[dsl], key: i64] return[i64] {
    expr found = find_slot[d, key];
    if[found >= 0] { return found; };
    mut i: i64 = 0;
    limit[i < SLOTS] {
        expr at = d.slots.from[i * WORDS * 8];
        if[word[at, 0] == 0] {
            put[at, 0, key];
            mut k: i64 = 1;
            limit[k < WORDS] {
                put[at, k, 0];
                set k += 1;
            };
            return i;
        };
        set i += 1;
    };
    return 0;
}

// the textbox record for slot idx, created on first use
private func ensure_box[d: noescape ptr[dsl], idx: i64] return[ptr[ui::textbox]] {
    expr size = sizeof(ui::textbox) as i64;
    expr at   = d.slots.from[idx * WORDS * 8];
    @unsafe {
        expr tb = bitcast[d.boxes.from[idx * size].address[size], ptr[ui::textbox]];
        if[word[at, 1] == 0] {
            set deref[tb] = ui::textbox_new[INPUT_CAP];
            put[at, 1, 1];
        };
        return tb;
    };
}

private func split_div_id[name: str] return[i64] {
    expr h = (ui::id[name] ^^ 5770036901) *% 1099511628211;
    if[h == 0] { return 1; };
    return h;
}
