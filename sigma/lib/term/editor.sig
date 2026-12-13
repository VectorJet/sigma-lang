/*
 * term/editor — a reusable, grapheme-aware editing buffer and viewport.
 *
 * EditBuffer owns the bytes, cursor, selection and bounded snapshot history.
 * EditorView owns only viewport state and paints a document into a screen
 * buffer. Widgets and applications decide how keys and mouse events map to
 * these operations; this module does not own a terminal session.
 *
 *   mut doc = editor::buffer_new[65536, 64];
 *   expr d = addr[doc];
 *   d.insert["hello\nworld"];
 *   d.move_left[true];             // extend selection by one grapheme
 *   d.undo[]; d.redo[];
 *
 * Word, token and paragraph boundaries follow fx's composer (word
 * characters are ASCII letters, digits, `_` and anything from U+00C0 up;
 * a token is a whitespace-delimited run). kill[from, to] removes a range
 * into a one-slot kill buffer that the next kill replaces, and yank[]
 * inserts it back (over the selection, if any): Emacs's Ctrl+K / Ctrl+Y.
 */

mode[functional];

use[std::alloc::heap];
use[max, min from std::core::order];
use[term::screen];
use[term::text];

const SNAP_META: i64 = 32;

private func alloc[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[max[n, 1]] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { return 0; },
        };
    };
}

private func byte_at[a: i64, i: i64] return[i64] {
    @unsafe { return deref[bitcast[a + i, rawptr], u8] as i64; }
}

private func put_byte[a: i64, i: i64, v: i64] {
    @unsafe { set deref[bitcast[a + i, rawptr], u8] = v as u8; }
}

private func get_word[a: i64, i: i64] return[i64] {
    @unsafe { return deref[bitcast[a + i * 8, rawptr], i64]; }
}

private func put_word[a: i64, i: i64, v: i64] {
    @unsafe { set deref[bitcast[a + i * 8, rawptr], i64] = v; }
}

private func copy_bytes[dst: i64, src: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i += 1] { put_byte[dst, i, byte_at[src, i]]; };
}

private func prev_cluster[s: str, at: i64] return[i64] {
    mut p: i64    = 0;
    mut last: i64 = 0;
    limit[p < at] {
        set last  = p;
        expr next = text::cluster_end[s, p];
        if[next <= p] { break; };
        set p = next;
    };
    return last;
}

// Clamp external byte offsets to grapheme boundaries. The floor variant is
// used for cursor/start positions; ceil protects the end of a removed range.
private func boundary_floor[s: str, at: i64] return[i64] {
    mut p = 0;
    limit[p < at && p < s.len as i64] {
        expr e = text::cluster_end[s, p];
        if[e <= p] { break; };
        if[e >= at] {
            if[e == at] { return e; } else { return p; };
        };
        set p = e;
    };
    return min[p, s.len as i64];
}

private func boundary_ceil[s: str, at: i64] return[i64] {
    mut p = 0;
    limit[p < at && p < s.len as i64] {
        expr e = text::cluster_end[s, p];
        if[e <= p] { break; };
        if[e >= at] { return e; };
        set p = e;
    };
    return min[p, s.len as i64];
}

// a word character starts at p (fx: ASCII alphanumerics, `_`, U+00C0 and up)
private func word_at[s: str, p: i64] return[bool] {
    expr b = s[p];
    return (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b >= 195;
}

private func space_at[s: str, p: i64] return[bool] {
    expr b = s[p];
    return b == 32 || b == 9 || b == 10 || b == 13;
}

private func blank_line[s: str, a: i64, b: i64] return[bool] {
    mut i = a;
    limit[i < b][i += 1] {
        if[s[i] != 32 && s[i] != 9 && s[i] != 13] { return false; };
    };
    return true;
}

private func line_start_of[s: str, at: i64] return[i64] {
    mut p = at;
    limit[p > 0 && s[p - 1] != 10] { set p -= 1; };
    return p;
}

private func line_end_of[s: str, at: i64] return[i64] {
    mut p = at;
    limit[p < (s.len as i64) && s[p] != 10] { set p += 1; };
    return p;
}

store EditBuffer {
    mut data:          i64;
    mut capacity:      i64;
    mut length:        i64;
    mut cursor:        i64; // UTF-8 byte offset, always a grapheme boundary
    mut anchor:        i64; // -1 means no selection
    mut goal_column:   i64; // retained by vertical cursor motion
    mut tab_width:     i64;
    mut undo_data:     i64;
    mut redo_data:     i64;
    mut undo_count:    i64;
    mut redo_count:    i64;
    mut history_depth: i64;
    mut snapshot_size: i64;
    mut kill_data:     i64; // the kill buffer (capacity bytes)
    mut kill_len:      i64;

    op text[self: noescape ptr[EditBuffer]] return[str] {
        @unsafe { return view[bitcast[self.data, ptr[u8]], self.length] as str; }
    }

    op selection_start[self: noescape ptr[EditBuffer]] return[i64] {
        if[self.anchor < 0] { return self.cursor; };
        return min[self.anchor, self.cursor];
    }

    op selection_end[self: noescape ptr[EditBuffer]] return[i64] {
        if[self.anchor < 0] { return self.cursor; };
        return max[self.anchor, self.cursor];
    }

    op has_selection[self: noescape ptr[EditBuffer]] return[bool] {
        return self.anchor >= 0 && self.anchor != self.cursor;
    }

    op clear_selection[self: noescape ptr[EditBuffer]] {
        set self.anchor = 0 - 1;
    }

    op set_tab_width[self: noescape ptr[EditBuffer], width: i64] {
        set self.tab_width   = max[width, 1];
        set self.goal_column = 0 - 1;
    }

    op select_all[self: noescape ptr[EditBuffer]] {
        set self.anchor      = 0;
        set self.cursor      = self.length;
        set self.goal_column = 0 - 1;
    }

    op set_cursor[self: noescape ptr[EditBuffer], at: i64, extend: bool] {
        expr s = self.text[];
        expr p = boundary_floor[s, min[max[at, 0], self.length]];
        if[extend] {
            if[self.anchor < 0] { set self.anchor = self.cursor; };
        } else {
            set self.anchor = 0 - 1;
        };
        set self.cursor      = p;
        set self.goal_column = 0 - 1;
    }

    // The range is replaced as one undo step. Returns inserted byte count.
    op replace[self: noescape ptr[EditBuffer], at: i64, remove_n: i64, value: str] return[i64] {
        @unsafe {
            expr original = min[max[at, 0], self.length];
            expr s        = self.text[];
            mut start     = boundary_floor[s, original];
            mut finish    = start;
            if[remove_n > 0] {
                expr requested_end = min[original + remove_n, self.length];
                set finish         = boundary_ceil[s, requested_end];
            };
            expr gone = max[finish - start, 0];
            mut add   = min[value.len as i64, self.capacity - (self.length - gone)];
            if[add < 0] { return 0; };
            if[add < value.len as i64] { set add = boundary_floor[value, add]; };
            if[gone == 0 && add == 0] { return 0; };
            save_snapshot[self, self.undo_data, addr[self.undo_count]];
            set self.redo_count = 0;
            expr tail_start     = start + gone;
            expr tail_len       = self.length - tail_start;
            if[add != gone] {
                if[add > gone] {
                    mut i = tail_len - 1;
                    limit[i >= 0][i -= 1] {
                        put_byte[self.data, start + add + i, byte_at[self.data, tail_start + i]];
                    };
                } else {
                    mut i: i64 = 0;
                    limit[i < tail_len][i += 1] {
                        put_byte[self.data, start + add + i, byte_at[self.data, tail_start + i]];
                    };
                };
            };
            mut i: i64 = 0;
            limit[i < add][i += 1] { put_byte[self.data, start + i, value[i] as i64]; };
            set self.length      = self.length - gone + add;
            expr updated         = self.text[];
            set self.cursor      = boundary_ceil[updated, start + add];
            set self.anchor      = 0 - 1;
            set self.goal_column = 0 - 1;
            return add;
        };
    }

    op insert[self: noescape ptr[EditBuffer], value: str] return[i64] {
        if[self.has_selection[]] {
            return self.replace[self.selection_start[], self.selection_end[] - self.selection_start[], value];
        };
        return self.replace[self.cursor, 0, value];
    }

    op backspace[self: noescape ptr[EditBuffer]] return[bool] {
        if[self.has_selection[]] {
            self.replace[self.selection_start[], self.selection_end[] - self.selection_start[], ""];
            return true;
        };
        if[self.cursor == 0] { return false; };
        expr s = self.text[];
        expr p = prev_cluster[s, self.cursor];
        self.replace[p, self.cursor - p, ""];
        return true;
    }

    op delete_forward[self: noescape ptr[EditBuffer]] return[bool] {
        if[self.has_selection[]] {
            self.replace[self.selection_start[], self.selection_end[] - self.selection_start[], ""];
            return true;
        };
        if[self.cursor >= self.length] { return false; };
        expr s = self.text[];
        expr e = text::cluster_end[s, self.cursor];
        self.replace[self.cursor, e - self.cursor, ""];
        return true;
    }

    op move_left[self: noescape ptr[EditBuffer], extend: bool] {
        expr s = self.text[];
        mut p  = self.cursor;
        if[self.has_selection[] && !extend] {
            set p = self.selection_start[];
        } else {
            set p = prev_cluster[s, p];
        };
        self.set_cursor[p, extend];
    }

    op move_right[self: noescape ptr[EditBuffer], extend: bool] {
        expr s = self.text[];
        mut p  = self.cursor;
        if[self.has_selection[] && !extend] {
            set p = self.selection_end[];
        } elif[p < self.length] {
            set p = text::cluster_end[s, p];
        };
        self.set_cursor[p, extend];
    }

    op line_start[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        mut p = min[max[at, 0], self.length];
        limit[p > 0 && byte_at[self.data, p - 1] != 10][p -= 1] {};
        return p;
    }

    op line_end[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        mut p = min[max[at, 0], self.length];
        limit[p < self.length && byte_at[self.data, p] != 10][p += 1] {};
        return p;
    }

    op line_column[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        expr s       = self.text[];
        expr start   = self.line_start[at];
        mut p        = start;
        mut col: i64 = 0;
        limit[p < at] {
            if[byte_at[self.data, p] == 9] {
                expr tab = max[self.tab_width, 1];
                set col += tab - (col % tab);
                set p += 1;
            } else {
                expr e = text::cluster_end[s, p];
                if[e <= p] { break; };
                set col += text::cluster_width[s, p, e];
                set p = e;
            };
        };
        return col;
    }

    op move_home[self: noescape ptr[EditBuffer], extend: bool] {
        self.set_cursor[self.line_start[self.cursor], extend];
    }

    op move_end[self: noescape ptr[EditBuffer], extend: bool] {
        self.set_cursor[self.line_end[self.cursor], extend];
    }

    op move_vertical[self: noescape ptr[EditBuffer], delta: i64, extend: bool] {
        expr s             = self.text[];
        expr current_start = self.line_start[self.cursor];
        mut goal           = self.goal_column;
        if[goal < 0] { set goal = self.line_column[self.cursor]; };
        mut target = current_start;
        if[delta < 0] {
            if[current_start > 0] {
                set target = self.line_start[current_start - 1];
            };
        } elif[delta > 0] {
            expr e = self.line_end[self.cursor];
            if[e < self.length] { set target = e + 1; } else { set target = e; };
        };
        mut p        = target;
        mut col: i64 = 0;
        limit[p < self.length && byte_at[self.data, p] != 10] {
            expr next = text::cluster_end[s, p];
            expr cw   = text::cluster_width[s, p, next];
            if[col + cw > goal] { break; };
            set col += cw;
            set p = next;
        };
        set self.goal_column = goal;
        if[extend] {
            if[self.anchor < 0] { set self.anchor = self.cursor; };
        } else {
            set self.anchor = 0 - 1;
        };
        set self.cursor = p;
    }

    // ---- boundaries (fx's composer) ----

    // the start of the word before at (non-word characters before it skipped)
    op word_start[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        expr s = self.text[];
        mut p  = min[max[at, 0], self.length];
        limit[p > 0] {
            expr q = prev_cluster[s, p];
            if[word_at[s, q]] { break; };
            set p = q;
        };
        limit[p > 0] {
            expr q = prev_cluster[s, p];
            if[!word_at[s, q]] { break; };
            set p = q;
        };
        return p;
    }

    // the end of the word at or after at
    op word_end[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        expr s = self.text[];
        mut p  = min[max[at, 0], self.length];
        limit[p < self.length && !word_at[s, p]] { set p = text::cluster_end[s, p]; };
        limit[p < self.length && word_at[s, p]] { set p = text::cluster_end[s, p]; };
        return p;
    }

    // where deleting a word forward stops: the word, then what follows it
    op word_delete_end[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        expr s = self.text[];
        mut p  = min[max[at, 0], self.length];
        limit[p < self.length && word_at[s, p]] { set p = text::cluster_end[s, p]; };
        limit[p < self.length && !word_at[s, p]] { set p = text::cluster_end[s, p]; };
        return p;
    }

    // the start of the whitespace-delimited token before at (Ctrl+W)
    op token_start[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        expr s = self.text[];
        mut p  = min[max[at, 0], self.length];
        limit[p > 0] {
            expr q = prev_cluster[s, p];
            if[!space_at[s, q]] { break; };
            set p = q;
        };
        limit[p > 0] {
            expr q = prev_cluster[s, p];
            if[space_at[s, q]] { break; };
            set p = q;
        };
        return p;
    }

    // the start of this paragraph (blank lines separate them), or of the one
    // before when at is already there
    op paragraph_up[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        expr s = self.text[];
        expr c = min[max[at, 0], self.length];
        mut ls = line_start_of[s, c];
        limit[blank_line[s, ls, line_end_of[s, ls]]] {
            if[ls == 0] { return 0; };
            set ls = line_start_of[s, ls - 1];
        };
        mut start = ls;
        limit[start > 0] {
            expr prev = line_start_of[s, start - 1];
            if[blank_line[s, prev, line_end_of[s, prev]]] { break; };
            set start = prev;
        };
        if[c > start] { return start; };
        if[start == 0] { return 0; };
        mut prev = line_start_of[s, start - 1];
        limit[blank_line[s, prev, line_end_of[s, prev]]] {
            if[prev == 0] { return 0; };
            set prev = line_start_of[s, prev - 1];
        };
        limit[prev > 0] {
            expr q = line_start_of[s, prev - 1];
            if[blank_line[s, q, line_end_of[s, q]]] { break; };
            set prev = q;
        };
        return prev;
    }

    // the start of the next paragraph, or the end
    op paragraph_down[self: noescape ptr[EditBuffer], at: i64] return[i64] {
        expr s = self.text[];
        expr n = self.length;
        mut ls = line_start_of[s, min[max[at, 0], n]];
        mut le = line_end_of[s, ls];
        limit[!blank_line[s, ls, le]] {
            if[le == n] { return n; };
            set ls = le + 1;
            set le = line_end_of[s, ls];
        };
        limit[blank_line[s, ls, le]] {
            if[le == n] { return n; };
            set ls = le + 1;
            set le = line_end_of[s, ls];
        };
        return ls;
    }

    // ---- the kill buffer ----

    // remove [from, to) into the kill buffer (replacing what it held), as one
    // undo step; false when the range is empty
    op kill[self: noescape ptr[EditBuffer], from: i64, to: i64] return[bool] {
        expr a = min[max[min[from, to], 0], self.length];
        expr b = min[max[max[from, to], 0], self.length];
        if[b <= a] { return false; };
        copy_bytes[self.kill_data, self.data + a, b - a];
        set self.kill_len = b - a;
        self.replace[a, b - a, ""];
        return true;
    }

    op killed[self: noescape ptr[EditBuffer]] return[str] {
        @unsafe { return view[bitcast[self.kill_data, ptr[u8]], self.kill_len] as str; };
    }

    // insert what the last kill removed; false when nothing was killed
    op yank[self: noescape ptr[EditBuffer]] return[bool] {
        if[self.kill_len == 0] { return false; };
        mut held = self.killed[];
        self.insert[held];
        return true;
    }

    op selected_text[self: noescape ptr[EditBuffer]] return[str] {
        @unsafe {
            if[!self.has_selection[]] { return ""; };
            expr a = self.selection_start[];
            expr b = self.selection_end[];
            return view[bitcast[self.data + a, ptr[u8]], b - a] as str;
        }
    }

    op undo[self: noescape ptr[EditBuffer]] return[bool] {
        @unsafe {
            if[self.undo_count == 0] { return false; };
            save_snapshot[self, self.redo_data, addr[self.redo_count]];
            set self.undo_count -= 1;
            restore_snapshot[self, self.undo_data, self.undo_count];
            return true;
        }
    }

    op redo[self: noescape ptr[EditBuffer]] return[bool] {
        @unsafe {
            if[self.redo_count == 0] { return false; };
            save_snapshot[self, self.undo_data, addr[self.undo_count]];
            set self.redo_count -= 1;
            restore_snapshot[self, self.redo_data, self.redo_count];
            return true;
        }
    }
}

private func save_snapshot[b: noescape ptr[EditBuffer], stack: i64, count_ptr: noescape ptr[i64]] {
    @unsafe {
        expr depth = b.history_depth;
        if[depth <= 0] { return; };
        mut count = deref[count_ptr];
        mut slot  = count;
        if[slot >= depth] {
            mut i: i64 = 1;
            limit[i < depth][i += 1] {
                copy_bytes[stack + (i - 1) * b.snapshot_size, stack + i * b.snapshot_size, b.snapshot_size];
            };
            set slot = depth - 1;
        };
        expr dst = stack + slot * b.snapshot_size;
        put_word[dst, 0, b.length];
        put_word[dst, 1, b.cursor];
        put_word[dst, 2, b.anchor];
        copy_bytes[dst + SNAP_META, b.data, b.length];
        set deref[count_ptr] = min[count + 1, depth];
        set b.goal_column    = 0 - 1;
    }
}

private func restore_snapshot[b: noescape ptr[EditBuffer], stack: i64, slot: i64] {
    @unsafe {
        expr src     = stack + slot * b.snapshot_size;
        set b.length = get_word[src, 0];
        set b.cursor = get_word[src, 1];
        set b.anchor = get_word[src, 2];
        copy_bytes[b.data, src + SNAP_META, b.length];
        set b.goal_column = 0 - 1;
    }
}

func buffer_new[capacity: i64, history_depth: i64] return[EditBuffer] {
    expr cap   = max[capacity, 1];
    expr depth = max[history_depth, 1];
    expr snap  = SNAP_META + cap;
    return EditBuffer[
        data = alloc[cap],
        capacity = cap,
        length = 0,
        cursor = 0,
        anchor = 0 - 1,
        goal_column = 0 - 1,
        tab_width = 4,
        undo_data = alloc[depth * snap],
        redo_data = alloc[depth * snap],
        undo_count = 0,
        redo_count = 0,
        history_depth = depth,
        snapshot_size = snap,
        kill_data = alloc[cap],
        kill_len = 0,
    ];
}

store EditorView {
    mut top_line:     i64;
    mut left_column:  i64;
    mut width:        i64;
    mut height:       i64;
    mut line_numbers: bool;
    mut tab_width:    i64;

    op ensure_cursor[self: noescape ptr[EditorView], doc: noescape ptr[EditBuffer]] {
        doc.set_tab_width[self.tab_width];
        expr s             = doc.text[];
        expr line          = count_lines_before[s, doc.cursor];
        expr col           = line_column_with_tab[doc, doc.cursor, self.tab_width];
        expr gutter        = self.line_numbers as i64 * 5;
        expr visible_width = max[self.width - gutter, 1];
        if[line < self.top_line] { set self.top_line = line; };
        if[line >= self.top_line + self.height] { set self.top_line = line - self.height + 1; };
        if[col < self.left_column] { set self.left_column = col; };
        if[col >= self.left_column + visible_width] { set self.left_column = col - visible_width + 1; };
        set self.top_line    = max[self.top_line, 0];
        set self.left_column = max[self.left_column, 0];
    }

    // Paints a fixed viewport. Returns (cursor_y << 32) | cursor_x, or -1
    // when the document cursor is outside the visible region.
    op draw[
        self: noescape ptr[EditorView],
        doc: noescape ptr[EditBuffer],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        fg: i64,
        bg: i64,
        selection_bg: i64,
    ] return[i64] {
        @unsafe {
            self.ensure_cursor[doc];
            expr s      = doc.text[];
            expr sel_a  = doc.selection_start[];
            expr sel_b  = doc.selection_end[];
            expr gutter = self.line_numbers as i64 * 5;
            expr text_x = x + gutter;
            expr text_w = max[self.width - gutter, 0];
            dst.push_scissor[x, y, self.width, self.height];
            mut at: i64       = 0;
            mut line: i64     = 0;
            mut row: i64      = 0;
            mut cursor_x: i64 = 0 - 1;
            mut cursor_y: i64 = 0 - 1;
            limit[at <= s.len as i64 && row < self.height] {
                expr end = doc.line_end[at];
                if[line >= self.top_line] {
                    if[self.line_numbers] {
                        draw_line_number[dst, x, y + row, line + 1, fg, bg];
                    };
                    mut p        = at;
                    mut col: i64 = 0;
                    limit[p < end] {
                        expr e        = text::cluster_end[s, p];
                        mut cw        = text::cluster_width[s, p, e];
                        expr selected = doc.has_selection[] && p < sel_b && e > sel_a;
                        mut cell_bg   = bg;
                        if[selected] { set cell_bg = selection_bg; };
                        if[byte_at[doc.data, p] == 9] {
                            expr tab   = max[self.tab_width, 1];
                            set cw     = tab - (col % tab);
                            mut q: i64 = 0;
                            limit[q < cw][q += 1] {
                                expr screen_col = col + q;
                                if[screen_col >= self.left_column && screen_col < self.left_column + text_w] {
                                    dst.cell[text_x + screen_col - self.left_column, y + row, 32, fg, cell_bg, 0];
                                };
                            };
                        } elif[cw > 0 && col >= self.left_column && col + cw <= self.left_column + text_w] {
                            dst.cell[
                                text_x + col - self.left_column,
                                y + row,
                                screen::grapheme[s, p, e],
                                fg,
                                cell_bg,
                                0,
                            ];
                        };
                        if[p == doc.cursor] {
                            set cursor_x = text_x + col - self.left_column;
                            set cursor_y = y + row;
                        };
                        set col += cw;
                        set p = e;
                    };
                    if[doc.cursor == end] {
                        set cursor_x = text_x + col - self.left_column;
                        set cursor_y = y + row;
                    };
                    set row += 1;
                };
                set at = end;
                if[at < s.len as i64 && s[at] == 10] { set at += 1; } else { if[at >= s.len as i64] { break; }; };
                set line += 1;
            };
            dst.pop_scissor[];
            if[cursor_x < 0 || cursor_y < y || cursor_y >= y + self.height] { return 0 - 1; };
            return (cursor_y << 32) | cursor_x;
        }
    }
}

private func line_column_with_tab[doc: noescape ptr[EditBuffer], at: i64, tab_width: i64] return[i64] {
    expr s       = doc.text[];
    expr start   = doc.line_start[at];
    mut p        = start;
    mut col: i64 = 0;
    limit[p < at] {
        if[byte_at[doc.data, p] == 9] {
            expr tab = max[tab_width, 1];
            set col += tab - (col % tab);
            set p += 1;
        } else {
            expr e = text::cluster_end[s, p];
            if[e <= p] { break; };
            set col += text::cluster_width[s, p, e];
            set p = e;
        };
    };
    return col;
}

private func count_lines_before[s: str, at: i64] return[i64] {
    mut n: i64 = 0;
    mut i: i64 = 0;
    limit[i < at] {
        if[s[i] == 10] { set n += 1; };
        set i += 1;
    };
    return n;
}

private func draw_line_number[b: noescape ptr[screen::buffer], x: i64, y: i64, n: i64, fg: i64, bg: i64] {
    mut v = n;
    mut digits: array[u8, 4];
    mut count: i64 = 0;
    limit[v > 0 && count < 4] {
        set digits[count] = (48 + v % 10) as u8;
        set count += 1;
        set v /= 10;
    };
    mut col: i64 = x + 3;
    mut i        = count - 1;
    limit[i >= 0][i -= 1] {
        b.cell[col, y, digits[i] as i64, fg, bg, 0];
        set col += 1;
    };
    b.cell[x + 4, y, 9474, fg, bg, 0];
}

func view_new[width: i64, height: i64] return[EditorView] {
    return EditorView[
        top_line = 0,
        left_column = 0,
        width = max[width, 1],
        height = max[height, 1],
        line_numbers = false,
        tab_width = 4,
    ];
}
