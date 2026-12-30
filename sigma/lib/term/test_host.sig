/*
 * term/test_host — a headless virtual terminal for TUI tests.
 *
 * A host owns a headless term::dsl view (an in-memory screen buffer with the
 * normal layout, widgets, renderer and event loop) plus a text snapshot
 * buffer. It never opens a terminal or writes a descriptor.
 *
 *   mut h = test_host::host_new[40, 12];
 *   expr hp = addr[h];
 *   hp.key[97, 0];              // synthetic key press (code, input::MOD_*)
 *   hp.type_text["hello"];      // typed text
 *   hp.mouse[input::MOUSE_DOWN, 0, 3, 4, 0];
 *   hp.resize[80, 24];
 *   limit[hp.frame[]] {
 *       expr v = hp.view[];
 *       v.box["main", layout::style[].grow[].pad[1]];
 *       ...
 *       v.close[];
 *       hp.present[];
 *   };
 *   expr screen = hp.snapshot[];    // trimmed text grid
 *   expr cells  = hp.cells[];       // styled cell list
 *
 * In a std::test::harness case, call harness::golden[path, hp.snapshot[]]
 * and pass --bless to rewrite the golden file.
 *
 * Track A1 (effect handlers): the exported effect `ui_host` exposes the same
 * operations to an effectful test body. Wrap the body in handle/with and
 * resume from the host:
 *
 *   handle {
 *       run_scenario[hp];
 *   } with {
 *       ui_host.key[code, mods] => { hp.key[code, mods]; resume; },
 *       ui_host.type_text[s] => { hp.type_text[s]; resume; },
 *       ui_host.mouse[a, b, x, y, m] => { hp.mouse[a, b, x, y, m]; resume; },
 *       ui_host.resize[w, h] => { hp.resize[w, h]; resume; },
 *       ui_host.frame[t] => { resume hp.frame[t]; },
 *       ui_host.present[] => { hp.present[]; resume; },
 *       ui_host.app_addr[] => { resume hp.app_addr[]; },
 *       ui_host.snapshot[] => { resume hp.snapshot[]; },
 *       ui_host.cells[] => { resume hp.cells[]; },
 *   };
 */

mode[functional];

use[max from std::core::order];
use[term::dsl];
use[term::input];
use[term::screen];
use[term::text];
use[term::ui];
use[Block, alloc, copy, none, put_byte, text_at from term::heapbuf];

// the effect handled for effectful test bodies (see the header comment)
effect ui_host {
    op frame[timeout_ms: i64] return[bool];
    op present[];
    op app_addr[] return[i64];
    op key[code: i64, mods: i64];
    op type_text[s: str];
    op mouse[action: i64, button: i64, x: i64, y: i64, mods: i64];
    op resize[w: i64, h: i64];
}

store host {
    mut inner:  dsl::dsl;
    mut width:  i64;
    mut height: i64;

    // the view driving the app; call its builders between frame[] calls
    op view[self: noescape ptr[host]] return[ptr[dsl::dsl]] {
        return addr[self.inner];
    }
    op app[self: noescape ptr[host]] return[ptr[ui::app]] {
        return (addr[self.inner]).app_ptr[];
    }
    op app_addr[self: noescape ptr[host]] return[i64] {
        @unsafe {
            return bitcast[(addr[self.inner]).app_ptr[], i64];
        };
    }

    // ---- frames ----
    // shows the last frame and starts the next (synthetic events are consumed)
    op frame[self: noescape ptr[host]] return[bool] {
        return (addr[self.inner]).frame[0];
    }
    op frame_with[self: noescape ptr[host], timeout_ms: i64] return[bool] {
        return (addr[self.inner]).frame[timeout_ms];
    }
    op present[self: noescape ptr[host]] {
        (addr[self.inner]).present[];
    }
    op quit[self: noescape ptr[host]] {
        (addr[self.inner]).quit[];
    }
    op finish[self: noescape ptr[host]] {
        (addr[self.inner]).finish[];
    }

    // ---- synthetic input ----
    op key[self: noescape ptr[host], code: i64, mods: i64] {
        expr w = addr[self.inner];
        expr a = w.app_ptr[];
        expr s = a.session[];
        s.inject_key[code, mods];
    }
    op type_text[self: noescape ptr[host], s: str] {
        expr a  = (addr[self.inner]).app_ptr[];
        expr sp = a.session[];
        sp.inject_text[s];
    }
    op mouse[self: noescape ptr[host], action: i64, button: i64, x: i64, y: i64, mods: i64] {
        expr a  = (addr[self.inner]).app_ptr[];
        expr sp = a.session[];
        sp.inject_mouse[action, button, x, y, mods];
    }
    // a click at (x, y): press then release of button 0
    op click[self: noescape ptr[host], x: i64, y: i64] {
        expr a  = (addr[self.inner]).app_ptr[];
        expr sp = a.session[];
        sp.inject_mouse[input::MOUSE_DOWN, 0, x, y, 0];
        sp.inject_mouse[input::MOUSE_UP, 0, x, y, 0];
    }
    op paste[self: noescape ptr[host], s: str] {
        expr a  = (addr[self.inner]).app_ptr[];
        expr sp = a.session[];
        sp.inject_paste[s];
    }
    op resize[self: noescape ptr[host], w: i64, h: i64] {
        set self.width  = max[w, 1];
        set self.height = max[h, 1];
        expr a          = (addr[self.inner]).app_ptr[];
        expr sp         = a.session[];
        sp.inject_resize[w, h];
    }

    // ---- cells and text ----
    op snapshot[self: noescape ptr[host]] return[str] {
        set G_text_len = 0;
        expr a         = (addr[self.inner]).app_ptr[];
        expr bp        = a.buffer[];
        expr w         = bp.width;
        expr h         = bp.height;
        // the last row with something on it
        mut last_row: i64 = 0 - 1;
        mut y: i64        = 0;
        limit[y < h] {
            mut end_right = w;
            limit[end_right > 0 && bp.cell_char[end_right - 1, y] == 32 && screen::alpha[bp.cell_bg[end_right - 1, y]] == 0][end_right -= 1] {};
            if[end_right > 0] { set last_row = y; };
            set y += 1;
        };
        set y = 0;
        limit[y <= last_row] {
            mut end_right = w;
            limit[end_right > 0 && bp.cell_char[end_right - 1, y] == 32 && screen::alpha[bp.cell_bg[end_right - 1, y]] == 0][end_right -= 1] {};
            mut x: i64 = 0;
            limit[x < end_right] {
                expr ch = bp.cell_char[x, y];
                if[ch == 32 || ch == 0] {
                    append_byte[32];
                } elif[ch >= 32 && ch <= 126] {
                    append_byte[ch];
                } elif[screen::is_continuation[ch]] {
                    // the wide character before it already took this cell
                } elif[screen::is_grapheme[ch]] {
                    append_str[screen::grapheme_bytes[ch]];
                } else {
                    append_cp[ch];
                };
                set x += 1;
            };
            if[y < last_row] { append_byte[10]; };
            set y += 1;
        };
        if[G_text_len > 0] { append_byte[10]; };
        return text_at[G_text_buf, G_text_len];
    }

    // every non-blank cell with its color and attributes, one row per line:
    //   y=1  x=0 cp=65 fg=... bg=... attr=...
    op cells[self: noescape ptr[host]] return[str] {
        set G_text_len    = 0;
        expr a            = (addr[self.inner]).app_ptr[];
        expr bp           = a.buffer[];
        expr w            = bp.width;
        expr h            = bp.height;
        mut last_row: i64 = 0 - 1;
        mut y: i64        = 0;
        limit[y < h] {
            mut any    = false;
            mut x: i64 = 0;
            limit[x < w] {
                expr ch = bp.cell_char[x, y];
                expr bg = bp.cell_bg[x, y];
                expr at = bp.cell_attr[x, y];
                if[!screen::is_continuation[ch] && (ch != 32 || screen::alpha[bg] != 0 || at != 0)] {
                    set any = true;
                };
                set x += 1;
            };
            if[any] { set last_row = y; };
            set y += 1;
        };
        set y = 0;
        limit[y <= last_row] {
            append_str["y="];
            append_i64[y];
            mut x: i64 = 0;
            limit[x < w] {
                expr ch = bp.cell_char[x, y];
                expr bg = bp.cell_bg[x, y];
                expr at = bp.cell_attr[x, y];
                if[!screen::is_continuation[ch] && (ch != 32 || screen::alpha[bg] != 0 || at != 0)] {
                    append_str[" x="];
                    append_i64[x];
                    append_str[" cp="];
                    append_i64[ch];
                    append_str[" fg="];
                    append_hex[bp.cell_fg[x, y]];
                    append_str[" bg="];
                    append_hex[bg];
                    append_str[" attr="];
                    append_i64[at];
                };
                set x += 1;
            };
            append_byte[10];
            set y += 1;
        };
        return text_at[G_text_buf, G_text_len];
    }

    op cell_char[self: noescape ptr[host], x: i64, y: i64] return[i64] {
        expr bp = (addr[self.inner]).app_ptr[].buffer[];
        return bp.cell_char[x, y];
    }
    op cell_fg[self: noescape ptr[host], x: i64, y: i64] return[i64] {
        expr bp = (addr[self.inner]).app_ptr[].buffer[];
        return bp.cell_fg[x, y];
    }
    op cell_bg[self: noescape ptr[host], x: i64, y: i64] return[i64] {
        expr bp = (addr[self.inner]).app_ptr[].buffer[];
        return bp.cell_bg[x, y];
    }
    op cell_attr[self: noescape ptr[host], x: i64, y: i64] return[i64] {
        expr bp = (addr[self.inner]).app_ptr[].buffer[];
        return bp.cell_attr[x, y];
    }
    // one row of the snapshot, trailing spaces dropped
    op row[self: noescape ptr[host], y: i64] return[str] {
        set G_text_len = 0;
        expr a         = (addr[self.inner]).app_ptr[];
        expr bp        = a.buffer[];
        if[y < 0 || y >= bp.height] { return ""; };
        expr w        = bp.width;
        mut end_right = w;
        limit[end_right > 0 && bp.cell_char[end_right - 1, y] == 32 && screen::alpha[bp.cell_bg[end_right - 1, y]] == 0][end_right -= 1] {};
        mut x: i64 = 0;
        limit[x < end_right] {
            expr ch = bp.cell_char[x, y];
            if[ch == 32 || ch == 0] {
                append_byte[32];
            } elif[ch >= 32 && ch <= 126] {
                append_byte[ch];
            } elif[screen::is_continuation[ch]] {
            } elif[screen::is_grapheme[ch]] {
                append_str[screen::grapheme_bytes[ch]];
            } else {
                append_cp[ch];
            };
            set x += 1;
        };
        return text_at[G_text_buf, G_text_len];
    }
}

mut G_text_buf: Block = none[];
mut G_text_len: i64   = 0;
mut G_text_cap: i64   = 0;

func host_new[w: i64, h: i64] return[host] {
    return host[
        inner = dsl::headless_new[w, h],
        width = max[w, 1],
        height = max[h, 1],
    ];
}

func host_from_view[v: dsl::dsl, w: i64, h: i64] return[host] {
    return host[
        inner = v,
        width = max[w, 1],
        height = max[h, 1],
    ];
}

// ---- snapshot buffer helpers ------------------------------------------------------------------------------

private func ensure_text[extra: i64] {
    if[G_text_len + extra > G_text_cap] {
        set G_text_cap = max[G_text_cap * 2, G_text_len + extra];
        // growth: the old block is leaked so a view returned earlier stays valid
        expr nb = alloc[G_text_cap];
        copy[nb, G_text_buf, G_text_len];
        set G_text_buf = nb;
    };
}

private func append_byte[b: i64] {
    ensure_text[1];
    put_byte[G_text_buf, G_text_len, b];
    set G_text_len += 1;
}

private func append_str[s: str] {
    ensure_text[s.len as i64];
    mut i: i64 = 0;
    limit[i < (s.len as i64)] {
        put_byte[G_text_buf, G_text_len + i, s[i] as i64];
        set i += 1;
    };
    set G_text_len += s.len as i64;
}

private func append_cp[cp: i64] {
    ensure_text[4];
    mut c = cp;
    if[c < 128] {
        put_byte[G_text_buf, G_text_len, c];
        set G_text_len += 1;
    } elif[c < 2048] {
        put_byte[G_text_buf, G_text_len, 0xC0 | (c >> 6)];
        put_byte[G_text_buf, G_text_len + 1, 0x80 | (c & 63)];
        set G_text_len += 2;
    } elif[c < 65536] {
        put_byte[G_text_buf, G_text_len, 0xE0 | (c >> 12)];
        put_byte[G_text_buf, G_text_len + 1, 0x80 | ((c >> 6) & 63)];
        put_byte[G_text_buf, G_text_len + 2, 0x80 | (c & 63)];
        set G_text_len += 3;
    } else {
        put_byte[G_text_buf, G_text_len, 0xF0 | (c >> 18)];
        put_byte[G_text_buf, G_text_len + 1, 0x80 | ((c >> 12) & 63)];
        put_byte[G_text_buf, G_text_len + 2, 0x80 | ((c >> 6) & 63)];
        put_byte[G_text_buf, G_text_len + 3, 0x80 | (c & 63)];
        set G_text_len += 4;
    };
}

private func append_i64[v: i64] {
    ensure_text[24];
    mut b: array[u8, 24];
    if[v == 0] {
        put_byte[G_text_buf, G_text_len, 48];
        set G_text_len += 1;
        return;
    };
    mut n: i64 = 0;
    mut x      = v;
    mut neg    = false;
    if[x < 0] {
        set neg = true;
        set x   = 0 - x;
    };
    limit[x > 0] {
        set b[n] = (48 + x % 10) as u8;
        set n += 1;
        set x /= 10;
    };
    if[neg] {
        put_byte[G_text_buf, G_text_len, 45];
        set G_text_len += 1;
    };
    limit[n > 0] {
        set n -= 1;
        put_byte[G_text_buf, G_text_len, b[n] as i64];
        set G_text_len += 1;
    };
}

private func append_hex[v: i64] {
    append_str["0x"];
    mut b: array[u8, 16];
    mut n: i64 = 0;
    mut x      = v;
    if[x < 0] { set x = 0; };
    if[x == 0] {
        append_byte[48];
        return;
    };
    limit[x > 0] {
        expr d = x & 15;
        if[d < 10] {
            set b[n] = (48 + d) as u8;
        } else {
            set b[n] = (87 + d) as u8;
        };
        set n += 1;
        set x = x >> 4;
    };
    limit[n > 0] {
        set n -= 1;
        append_byte[b[n] as i64];
    };
}
