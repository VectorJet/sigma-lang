/*
 * term/composer — a chat prompt editor for term::ui over term::editor:
 * soft-wrapped, as tall as its text up to max_rows, with selection, undo,
 * word movement, kill and yank, paste and click to place the cursor. The
 * program owns it and calls view every frame:
 *
 *   mut c = composer::new[8];
 *   ...
 *   if[composer::view[a, ui::id["prompt"], addr[c], layout::style[], "Ask anything"]] {
 *       send[c.text[]];
 *       c.clear[];
 *   };
 *
 * Enter submits; Shift+Enter, Alt+Enter and Ctrl+J start a line. Shift with a
 * movement selects. Ctrl or Alt with Left and Right moves by words, Ctrl+W
 * and Alt+Backspace delete one, Ctrl+K and Ctrl+U kill to the line's end and
 * start, Ctrl+Y yanks, Ctrl+Z undoes and Ctrl+Shift+Z redoes. Up on the
 * first row and Down on the last are left to the program (prompt history).
 */

mode[functional];

use[max, min from std::core::order];
use[term::editor];
use[term::input];
use[term::layout];
use[term::screen];
use[term::session];
use[term::text];
use[term::ui];
use[line_end from term::wrap];

const HISTORY: i64 = 64;
const LOW: i64     = 4294967295;

store Composer {
    mut doc:      editor::EditBuffer;
    mut max_rows: i64;
    mut top:      i64; // the first row shown
    mut width:    i64; // the wrap width of the last paint
    mut caret:    i64; // (y << 32) | x on screen, or -1
    mut goal:     i64; // the column Up and Down aim for, or -1
    mut focused:  bool;
    mut ox:       i64; // where the text was painted
    mut oy:       i64;

    op text[self: noescape ptr[Composer]] return[str] {
        return self.doc.text[];
    }

    op clear[self: noescape ptr[Composer]] {
        expr d = addr[self.doc];
        d.select_all[];
        d.backspace[];
        set self.top  = 0;
        set self.goal = 0 - 1;
    }

    op set_text[self: noescape ptr[Composer], s: str] {
        self.clear[];
        expr d = addr[self.doc];
        d.insert[s];
    }

    // the buffer itself, for edits the keys do not make (completions)
    op buffer[self: noescape ptr[Composer]] return[ptr[editor::EditBuffer]] {
        return addr[self.doc];
    }
}

// a composer showing at most max_rows rows
func new[max_rows: i64] return[Composer] {
    return Composer[
        doc = editor::buffer_growable[HISTORY],
        max_rows = max[max_rows, 1],
        top = 0,
        width = 80,
        caret = 0 - 1,
        goal = 0 - 1,
        focused = false,
        ox = 0,
        oy = 0,
    ];
}

// ---- rows ------------------------------------------------------------------------------------------------

// The row starting at byte `at`: (end, next) packed as term::wrap does.
private func row_from[s: str, at: i64, w: i64] return[i64] {
    return line_end[s, at, max[w - 1, 1]];
}

private func row_count[s: str, w: i64] return[i64] {
    expr n        = s.len as i64;
    mut at: i64   = 0;
    mut rows: i64 = 0;
    limit[at < n] {
        set rows += 1;
        expr e = row_from[s, at, w];
        if[(e >> 32) >= n && (e & LOW) < n && s[e & LOW] == 10] {
            set rows += 1;
        };
        set at = e >> 32;
    };
    return max[rows, 1];
}

// the byte where row `r` starts
private func row_start[s: str, r: i64, w: i64] return[i64] {
    mut at: i64 = 0;
    mut k: i64  = 0;
    limit[k < r && at < (s.len as i64)][k += 1] {
        set at = row_from[s, at, w] >> 32;
    };
    return at;
}

// the row that holds byte `at`
private func row_of[s: str, at: i64, w: i64] return[i64] {
    expr n        = s.len as i64;
    mut from: i64 = 0;
    mut r: i64    = 0;
    limit[from < n] {
        expr e    = row_from[s, from, w];
        expr next = e >> 32;
        if[at < next] {
            return r;
        };
        if[next >= n] {
            // past the last byte: on a new row only after a newline
            if[(e & LOW) < n && s[e & LOW] == 10] {
                return r + 1;
            };
            return r;
        };
        set from = next;
        set r += 1;
    };
    return r;
}

private func column[s: str, from: i64, to: i64] return[i64] {
    return text::width[s[(from as u64) until (to as u64)]];
}

// the byte on the row starting at `from` nearest column `col`
private func at_column[s: str, from: i64, col: i64, w: i64] return[i64] {
    if[from >= (s.len as i64)] {
        return s.len as i64;
    };
    expr e     = row_from[s, from, w];
    expr end   = e & LOW;
    mut p      = from;
    mut c: i64 = 0;
    limit[p < end] {
        expr q  = text::cluster_end[s, p];
        expr cw = text::cluster_width[s, p, q];
        if[c + cw > col] {
            break;
        };
        set c += cw;
        set p = q;
    };
    // a wrapped row's end is the next row's start: stay on this one
    if[p == end && (e >> 32) == end && end < (s.len as i64) && end > from] {
        mut k = end - 1;
        limit[k > from && ((s[k] as i64) & 192) == 128][k -= 1] {};
        set p = k;
    };
    return p;
}

// ---- keys ------------------------------------------------------------------------------------------------

private func move_to[c: noescape ptr[Composer], at: i64, extend: bool] {
    expr d = addr[c.doc];
    d.set_cursor[at, extend];
}

// insert typed or pasted text; tabs become spaces
private func put_text[c: noescape ptr[Composer], s: str] {
    expr d        = addr[c.doc];
    expr n        = s.len as i64;
    mut from: i64 = 0;
    mut i: i64    = 0;
    limit[i <= n][i += 1] {
        if[i == n || s[i] == 9 || s[i] == 13] {
            if[i > from] {
                d.insert[s[(from as u64) until (i as u64)]];
            };
            if[i < n && s[i] == 9] {
                d.insert["    "];
            } elif[i < n && s[i] == 13 && (i + 1 >= n || s[i + 1] != 10)] {
                d.insert["\n"];
            };
            set from = i + 1;
        };
    };
}

// one key; true when it was used. `submitted` is set for Enter.
private func key[
    c: noescape ptr[Composer],
    code: i64,
    mods: i64,
    submitted: noescape ptr[bool],
] return[bool] {
    expr d     = addr[c.doc];
    expr s     = d.text[];
    expr cur   = d.cursor;
    expr ctrl  = (mods & input::MOD_CTRL) != 0;
    expr alt   = (mods & input::MOD_ALT) != 0;
    expr shift = (mods & input::MOD_SHIFT) != 0;
    mut goal   = c.goal;
    set c.goal = 0 - 1;
    if[code == input::KEY_ENTER] {
        if[shift || alt] {
            d.insert["\n"];
        } else {
            set deref[submitted] = true;
        };
    } elif[ctrl && code == 106] { // Ctrl+J
        d.insert["\n"];
    } elif[code == input::KEY_BACKSPACE] {
        if[(ctrl || alt) && !d.has_selection[]] {
            d.kill[d.word_start[cur], cur];
        } else {
            d.backspace[];
        };
    } elif[ctrl && code == 119] { // Ctrl+W
        d.kill[d.word_start[cur], cur];
    } elif[alt && code == 100] { // Alt+D
        d.kill[cur, d.word_delete_end[cur]];
    } elif[code == input::KEY_DELETE] {
        d.delete_forward[];
    } elif[code == input::KEY_LEFT && (ctrl || alt) || alt && code == 98] {
        move_to[c, d.word_start[cur], shift];
    } elif[code == input::KEY_RIGHT && (ctrl || alt) || alt && code == 102] {
        move_to[c, d.word_end[cur], shift];
    } elif[code == input::KEY_LEFT] {
        d.move_left[shift];
    } elif[code == input::KEY_RIGHT] {
        d.move_right[shift];
    } elif[code == input::KEY_HOME || ctrl && code == 97] {
        d.move_home[shift];
    } elif[code == input::KEY_END || ctrl && code == 101] {
        d.move_end[shift];
    } elif[ctrl && code == 107] { // Ctrl+K
        d.kill[cur, d.line_end[cur]];
    } elif[ctrl && code == 117] { // Ctrl+U
        d.kill[d.line_start[cur], cur];
    } elif[ctrl && code == 121] { // Ctrl+Y
        d.yank[];
    } elif[ctrl && code == 122] { // Ctrl+Z
        if[shift] {
            d.redo[];
        } else {
            d.undo[];
        };
    } elif[code == input::KEY_UP || code == input::KEY_DOWN] {
        expr w   = c.width;
        expr row = row_of[s, cur, w];
        mut to   = row - 1;
        if[code == input::KEY_DOWN] {
            set to = row + 1;
        };
        if[to < 0 || to >= row_count[s, w]] {
            return false;
        };
        if[goal < 0] {
            set goal = column[s, row_start[s, row, w], cur];
        };
        move_to[c, at_column[s, row_start[s, to, w], goal, w], shift];
        set c.goal = goal;
    } else {
        return false;
    };
    return true;
}

private func edit[a: noescape ptr[ui::app], c: noescape ptr[Composer]] return[bool] {
    mut submitted = false;
    expr sp       = a.session[];
    mut k: i64    = 0;
    limit[k < a.events[] && !submitted][k += 1] {
        if[a.taken[k]] {
            continue;
        };
        expr kind = sp.kind[k];
        if[kind == input::KIND_PASTE] {
            put_text[c, sp.text_of[k]];
            a.take_event[k];
            continue;
        };
        if[kind != input::KIND_KEY || sp.action[k] == input::KEY_RELEASE] {
            continue;
        };
        expr mods = sp.mods[k] & 15;
        if[(sp.flags[k] & input::FLAG_KEY_TYPED) != 0 && (mods & (input::MOD_CTRL | input::MOD_ALT)) == 0 && sp.text_of[k].len > 0] {
            put_text[c, sp.text_of[k]];
            set c.goal = 0 - 1;
            a.take_event[k];
        } elif[key[c, sp.code[k], mods, addr[submitted]]] {
            a.take_event[k];
        };
    };
    return submitted;
}

// ---- the element -----------------------------------------------------------------------------------------

private func measure[state: i64, w: i64] return[i64] {
    @unsafe {
        expr c = bitcast[state, ptr[Composer]];
        return min[row_count[c.text[], w], c.max_rows];
    };
}

private func paint[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr c = bitcast[state, ptr[Composer]];
        draw[c, bitcast[buf, ptr[screen::buffer]], x, y, w, h];
    };
}

private func draw[c: noescape ptr[Composer], b: noescape ptr[screen::buffer], x: i64, y: i64, w: i64, h: i64] {
    set c.width = w;
    set c.ox    = x;
    set c.oy    = y;
    set c.caret = 0 - 1;
    expr d      = addr[c.doc];
    expr s      = d.text[];
    expr n      = s.len as i64;
    expr fg     = screen::default_fg[];
    expr rows   = row_count[s, w];
    expr line   = row_of[s, d.cursor, w];
    // keep the cursor in view, without blank rows under the text
    if[line < c.top] {
        set c.top = line;
    };
    if[line >= c.top + h] {
        set c.top = line - h + 1;
    };
    set c.top  = max[0, min[c.top, rows - h]];
    expr sel_a = d.selection_start[];
    expr sel_b = d.selection_end[];
    mut at     = row_start[s, c.top, w];
    mut r: i64 = 0;
    limit[r < h && c.top + r < rows][r += 1] {
        mut end: i64  = n;
        mut next: i64 = n;
        if[at < n] {
            expr e   = row_from[s, at, w];
            set end  = e & LOW;
            set next = e >> 32;
        };
        mut p        = at;
        mut col: i64 = 0;
        limit[p < end] {
            expr q        = text::cluster_end[s, p];
            expr cw       = text::cluster_width[s, p, q];
            mut attr: i64 = 0;
            if[p >= sel_a && p < sel_b] {
                set attr = screen::ATTR_INVERSE;
            };
            if[cw > 0 && col + cw <= w] {
                b.draw_text[x + col, y + r, s[(p as u64) until (q as u64)], fg, screen::TRANSPARENT, attr];
            };
            set col += cw;
            set p = q;
        };
        if[c.focused && c.top + r == line] {
            expr upto   = min[d.cursor, end];
            expr cx     = column[s, at, max[upto, at]] + max[d.cursor - end, 0];
            set c.caret = ((y + r) << 32) | (x + min[cx, max[w - 1, 0]]);
        };
        set at = next;
    };
}

// Shows the composer and applies this frame's input to it while it has the
// focus; true when Enter submitted it. `hint` shows dimmed while it is empty.
func view[
    a: noescape ptr[ui::app],
    i: i64,
    c: noescape ptr[Composer],
    s: layout::Style,
    hint: str,
] return[bool] {
    a.add_focus[i];
    set c.focused = a.focused[i];
    // a click puts the cursor under it
    if[a.clicked[i]] {
        expr text = c.text[];
        expr row  = c.top + max[a.pointer_y[] - c.oy, 0];
        expr col  = max[a.pointer_x[] - c.ox, 0];
        if[row < row_count[text, c.width]] {
            move_to[c, at_column[text, row_start[text, row, c.width], col, c.width], false];
        };
    };
    mut submitted = false;
    if[c.focused] {
        set submitted = edit[a, c];
    };
    mut outer = s.column[];
    if[s.wmode == layout::FIT] {
        set outer = outer.grow_x[1];
    };
    a.open[i, outer];
    mut inner = layout::style[].grow_x[1];
    if[s.hmode != layout::FIT] {
        set inner = inner.grow_y[1];
    };
    if[c.text[].len == 0 && hint.len > 0] {
        expr n = a.label[hint, inner.dim[]];
        if[c.focused] {
            a.set_caret[n, 0];
        };
    } else {
        @unsafe {
            a.custom[0, inner, bitcast[c, i64], paint, measure];
        };
        if[c.focused] {
            a.set_caret_cell[addr[c.caret]];
        };
    };
    a.close[];
    return submitted;
}
