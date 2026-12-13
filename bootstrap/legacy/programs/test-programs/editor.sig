// ═══════════════════════════════════════════════════════════════════════════
// examples/projects/editor.sig — a nano-style full-screen text editor in Sigma
// ═══════════════════════════════════════════════════════════════════════════
//
// A single-file TUI editor built on the stdlib:
//   - std/term    raw mode, getkey (arrows/Home/End/PgUp/PgDn/Del), winsize,
//                 ANSI move/write/clear helpers
//   - std/fs      fopen/fread for loading, fs.write_file for saving
//   - std/string  strncopy for the filename, byte-level ops
//   - std/malloc  heap-backed text buffer (grown by doubling)
//
// Language features showcased:
//   - first-field compound store instance (state[flags &= ~(...)]) in init()
//   - byte|null union field with int-key truncation (lastch) shown in the
//     status bar as Ch:
//
// Key bindings:
//   Ctrl+Q   quit (prompts to save if modified)     Ctrl+S  save
//   Arrows   move cursor       Home / End   line start / end
//   PgUp/PgDn page scroll      Del          delete forward
//   Backspace delete backward   Enter       newline
//   Tab      4 spaces
//
// Build & run (from the repo root):
//   qemu-x86_64 ./build/sigc examples/projects/editor.sig -o build/editor.s
//   nasm -f elf64 build/editor.s -o build/editor.o
//   x86_64-linux-gnu-ld build/editor.o -o build/editor
//   tmux new-session -d -s edit './build/editor /tmp/demo.txt'
//
// Text model: one malloc'd byte buffer holding the whole file (lines joined
// by \n), plus a line-start table (vec[int]) mapping line index -> buffer
// offset. All edits are single-byte insert/delete that adjust the line
// table of every line after the edit point.
//
// Limitations: lines longer than the terminal width are truncated in
// display (with horizontal scrolling); >8192 lines or >16MB files are
// rejected gracefully.

use[std.io];
use[std.term];
use[std.fs];
use[std.string];
use[std.malloc as mem];   // alias proof: mem.* calls resolve to the real malloc store

const[int][MAXLINES] = 8192;    // line-table capacity
const[int][HEAPSIZE] = 16777216; // 16MB malloc heap (mmap, lazily backed)
const[int][INITCAP]  = 65536;   // initial text buffer size
const[int][FNLEN]      = 255;    // filename buffer size
const[int][FLAG_DIRTY] = 1;      // state bit 0: unsaved changes present
const[int][FLAG_DONE]  = 2;      // state bit 1: quit requested and confirmed

store[ed] {

    // ─── State ──────────────────────────────────────────────────────────

    var[bufp];          // pointer to the malloc'd text buffer
    var[capa];          // buffer capacity
    var[len];           // current byte length of the buffer
    vec[int][lst] size[MAXLINES];   // line i starts at buffer offset lst[i]
    var[nlines];        // number of lines
    var[cy];            // cursor line (0-based)
    var[cx];            // cursor column (0-based)
    var[top];           // first visible line (vertical scroll)
    var[sx];            // first visible column (horizontal scroll)
    var[flags];         // state bitfield: FLAG_DIRTY | FLAG_DONE (compound ops)
    var[rows];          // terminal rows
    var[cols];          // terminal columns
    var[llv];           // result of line_len()
    byte | null [lastch];  // last printable char typed (union: int keys truncate)

    vec[byte][fname] size[FNLEN + 1];  // current file name (null-terminated)
    vec[byte][rbuf]  size[1024];       // per-row render buffer

    // ─── init(argc, argv) — set up the editor ───────────────────────────

    declare op[init(argc, argv)] {
        // terminal size
        eval term.winsize[];
        expr[r] = term[rows];
        expr[c] = term[cols];

        // First-field compound store instance (the point[i |= 8] idiom): a
        // fresh struct whose FIRST field is written with a compound RMW op
        // instead of a plain store. The flags slot starts zero-inited and
        // &= clears both state bits, so a new session always begins clean;
        // rows/cols ride along on the same struct and are copied out below.
        expr[v] = state[flags &= ~(FLAG_DIRTY | FLAG_DONE), rows = r, cols = c];
        op set[flags] = qword[v];      // offsets track store[state] field order:
        op set[rows] = qword[v + 8];   // flags@0, rows@8, cols@16
        op set[cols] = qword[v + 16];

        // file name: argv[1] if present, else untitled.txt
        expr[fnp] = addr[fname];
        if[argc >= 2] {
            expr[a1] = qword[argv + 8];
            eval string.strncopy[a1, fnp, FNLEN];
        } else {
            eval string.strncopy["untitled.txt", fnp, FNLEN];
        };

        // heap + initial buffer
        eval mem.init[HEAPSIZE];
        expr[buf0] = mem.alloc[INITCAP];
        op set[bufp] = buf0;
        op set[capa] = INITCAP;
        op set[len] = 0;
        op set[nlines] = 1;
        op set[lst[0]] = 0;
        op set[cy] = 0;
        op set[cx] = 0;
        op set[top] = 0;
        op set[sx] = 0;
        op set[lastch] = 32;      // int literal -> byte|null truncation rule; status bar shows a space

        // try to load the file (fopen O_RDONLY; fd < 0 means new file)
        eval fs.fopen[fnp, 0, 0];
        if[fs[fd] >= 0] {
            vec[byte][stb] size[144];
            expr[sp] = addr[stb];
            eval fs.sys_fstat[fs[fd], sp];
            expr[sz] = qword[sp + 48];           // st_size (x86-64 offset 48)
            eval grow_to[sz + 1];
            if[capa >= sz + 1] {
                eval fs.fread[bufp, sz];
                op set[len] = fs[bytes_read];
                eval fs.close[];

                // build the line table
                op set[lst[0]] = 0;
                op set[nlines] = 1;
                expr[i] = 0;
                limit[][i < len][i += 1] {
                    if[deref[bufp + i] == 10] {
                        if[nlines < MAXLINES] {
                            op set[lst[nlines]] = i + 1;
                            op set[nlines] = nlines + 1;
                        };
                    };
                };
            } else {
                // malloc couldn't provide the buffer — bail out instead of
                // editing an empty buffer (which could overwrite the file)
                eval fs.close[];
                op io.out[str]["\nerror: file too large for heap — not loading\n"];
                op set[flags] |= FLAG_DONE;   // bail out of the edit loop
            };
        };
    };

    // ─── low-level buffer ops ────────────────────────────────────────────

    // grow() — double the buffer (malloc a bigger block, copy, free old)
    declare op[grow()] {
        if[len >= capa] {
            expr[nc] = capa;
            op set[nc] <<= 1;
            op set[nc] += 1024;
            expr[nh] = mem.alloc[nc];
            if[nh != 0] {
                expr[i] = 0;
                limit[][i < len][i += 1] {
                    op set[deref[nh + i]] = deref[bufp + i];
                };
                eval mem.free[bufp];
                op set[bufp] = nh;
                op set[capa] = nc;
            };
        };
    };

    // grow_to(t) — size the buffer to hold at least t bytes (one alloc).
    // Doubles capacity until nc >= t, then allocates and copies. On malloc
    // failure capa is left unchanged so callers can detect and bail out
    // (the load path must never spin inside a grow loop: grow() itself only
    // acts when len >= capa, but during load len is still 0).
    declare op[grow_to(t)] {
        mut expr[nc] = capa;
        limit[][nc < t][] {
            op set[nc] <<= 1;
            op set[nc] += 1024;
        };
        expr[nh] = mem.alloc[nc];
        if[nh != 0] {
            expr[i] = 0;
            limit[][i < len][i += 1] {
                op set[deref[nh + i]] = deref[bufp + i];
            };
            eval mem.free[bufp];
            op set[bufp] = nh;
            op set[capa] = nc;
        };
    };

    // insert_byte(p, c) — insert one byte at buffer offset p
    declare op[insert_byte(p, c)] {
        eval grow[];
        expr[i] = len;
        limit[][i > p][i -= 1] {
            op set[deref[bufp + i]] = deref[bufp + i - 1];
        };
        op set[deref[bufp + p]] = c;
        op set[len] = len + 1;
    };

    // delete_byte(p) — remove the byte at buffer offset p
    declare op[delete_byte(p)] {
        expr[i] = p;
        limit[][i < len - 1][i += 1] {
            op set[deref[bufp + i]] = deref[bufp + i + 1];
        };
        op set[len] = len - 1;
    };

    // line_len(i) — byte length of line i (result in llv)
    declare op[line_len(i)] {
        if[i + 1 < nlines] {
            op set[llv] = lst[i + 1] - lst[i] - 1;
        } else {
            op set[llv] = len - lst[i];
        };
    };

    // ─── editing ops (all update the line table) ─────────────────────────

    // insert_char(c) — type a character at the cursor (op params are untyped,
    // so c is ANY here; the int->byte truncation rule is exercised by the int
    // literal writes — op set[lastch] = 32 in init() and the RHS below is
    // whatever the caller passes)
    declare op[insert_char(c)] {
        expr[p] = lst[cy] + cx;
        eval insert_byte[p, c];
        expr[i] = cy + 1;
        limit[][i < nlines][i += 1] {
            op set[lst[i]] += 1;
        };
        op set[cx] += 1;
        op set[lastch] = c;       // union field accepts the key value
        op set[flags] |= FLAG_DIRTY;
    };

    // enter() — split the line at the cursor
    declare op[enter()] {
        if[nlines < MAXLINES] {
            expr[p] = lst[cy] + cx;
            eval insert_byte[p, 10];
            expr[i] = cy + 1;
            limit[][i < nlines][i += 1] {
                op set[lst[i]] += 1;
            };
            expr[j] = nlines;
            limit[][j > cy + 1][j -= 1] {
                op set[lst[j]] = lst[j - 1];
            };
            op set[lst[cy + 1]] = p + 1;
            op set[nlines] += 1;
            op set[cy] += 1;
            op set[cx] = 0;
            op set[flags] |= FLAG_DIRTY;
        };
    };

    // backspace() — delete the char before the cursor
    declare op[backspace()] {
        if[cx > 0] {
            expr[p] = lst[cy] + cx - 1;
            eval delete_byte[p];
            expr[i] = cy + 1;
            limit[][i < nlines][i += 1] {
                op set[lst[i]] -= 1;
            };
            op set[cx] -= 1;
            op set[flags] |= FLAG_DIRTY;
        } else {
            if[cy > 0] {
                eval line_len[cy - 1];
                expr[pl] = lst[cy] - 1;          // the \n joining the lines
                eval delete_byte[pl];
                expr[i] = cy;
                limit[][i < nlines - 1][i += 1] {
                    op set[lst[i]] = lst[i + 1] - 1;
                };
                op set[nlines] -= 1;
                op set[cy] -= 1;
                op set[cx] = llv;
                op set[flags] |= FLAG_DIRTY;
            };
        };
    };

    // del_fwd() — delete the char at the cursor (Del key)
    declare op[del_fwd()] {
        eval line_len[cy];
        if[cx < llv] {
            expr[p] = lst[cy] + cx;
            eval delete_byte[p];
            expr[i] = cy + 1;
            limit[][i < nlines][i += 1] {
                op set[lst[i]] -= 1;
            };
            op set[flags] |= FLAG_DIRTY;
        } else {
            if[cy + 1 < nlines] {
                expr[p] = lst[cy] + llv;         // the \n joining the lines
                eval delete_byte[p];
                expr[i] = cy + 1;
                limit[][i < nlines - 1][i += 1] {
                    op set[lst[i]] = lst[i + 1] - 1;
                };
                op set[nlines] -= 1;
                op set[flags] |= FLAG_DIRTY;
            };
        };
    };

    // tab() — insert 4 spaces
    declare op[tab()] {
        expr[t] = 0;
        limit[][t < 4][t += 1] {
            eval insert_char[32];
        };
    };

    // save() — write the buffer to disk
    declare op[save()] {
        eval fs.write_file[addr[fname], bufp, len];
        op set[flags] &= ~FLAG_DIRTY;   // clear the dirty bit
    };

    // ─── cursor movement (with clamping) ─────────────────────────────────

    declare op[move_up()] {
        if[cy > 0] {
            op set[cy] -= 1;
            eval line_len[cy];
            if[cx > llv] {
                op set[cx] = llv;
            };
        };
    };

    declare op[move_down()] {
        if[cy + 1 < nlines] {
            op set[cy] += 1;
            eval line_len[cy];
            if[cx > llv] {
                op set[cx] = llv;
            };
        };
    };

    declare op[move_left()] {
        if[cx > 0] {
            op set[cx] -= 1;
        } else {
            if[cy > 0] {
                op set[cy] -= 1;
                eval line_len[cy];
                op set[cx] = llv;
            };
        };
    };

    declare op[move_right()] {
        eval line_len[cy];
        if[cx < llv] {
            op set[cx] += 1;
        } else {
            if[cy + 1 < nlines] {
                op set[cy] += 1;
                op set[cx] = 0;
            };
        };
    };

    declare op[home()] {
        op set[cx] = 0;
    };

    declare op[end()] {
        eval line_len[cy];
        op set[cx] = llv;
    };

    declare op[pgup()] {
        mut expr[nr] = rows - 1;
        if[nr < 1] {
            op set[nr] = 1;
        };
        op set[cy] = cy - nr;
        if[cy < 0] {
            op set[cy] = 0;
        };
        eval line_len[cy];
        if[cx > llv] {
            op set[cx] = llv;
        };
    };

    declare op[pgdn()] {
        mut expr[nr] = rows - 1;
        if[nr < 1] {
            op set[nr] = 1;
        };
        op set[cy] = cy + nr;
        if[cy >= nlines] {
            op set[cy] = nlines - 1;
        };
        eval line_len[cy];
        if[cx > llv] {
            op set[cx] = llv;
        };
    };

    // ─── quit_prompt() — confirm before discarding changes ───────────────

    declare op[quit_prompt()] {
        if[(flags & FLAG_DIRTY) != 0] {
            eval term.move[rows, 1];
            eval term.write["Unsaved changes — Save? (y/n) "];
            eval term.getkey[];
            expr[qc] = term[key];
            if[qc == 121 || qc == 89] {          // y / Y
                eval save[];
                op set[flags] |= FLAG_DONE;
            } elif[qc == 110 || qc == 78] {      // n / N
                op set[flags] |= FLAG_DONE;
            };
            // anything else: cancel the quit
        } else {
            op set[flags] |= FLAG_DONE;
        };
    };

    // ─── rendering ───────────────────────────────────────────────────────

    // draw_line(li, srow) — draw buffer line li at screen row srow (0-based)
    declare op[draw_line(li, srow)] {
        eval line_len[li];
        mut expr[avail] = llv - sx;
        if[avail < 0] {
            op set[avail] = 0;
        };
        expr[wid] = cols - 1;
        if[avail > wid] {
            op set[avail] = wid;
        };
        expr[rp] = addr[rbuf];
        expr[i] = 0;
        limit[][i < avail][i += 1] {
            op set[deref[rp + i]] = deref[bufp + lst[li] + sx + i];
        };
        op set[deref[rp + avail]] = 0;
        eval term.move[srow + 1, 1];
        eval term.write[rp];
        eval term.write["\x1b[K"];
    };

    // blank_row(srow) — erase a screen row
    declare op[blank_row(srow)] {
        eval term.move[srow + 1, 1];
        eval term.write["\x1b[K"];
    };

    // draw_status() — bottom status bar
    declare op[draw_status()] {
        eval term.move[rows, 1];
        eval term.write[" "];
        eval term.write[addr[fname]];
        if[(flags & FLAG_DIRTY) != 0] {
            eval term.write[" *"];
        };
        eval term.write["  Ln "];
        op io.out[int][cy + 1];
        eval term.write[", Col "];
        op io.out[int][cx + 1];
        // last printable character typed (raw qword read of the byte|null slot)
        eval term.write["   Ch: "];
        expr[rp] = addr[rbuf];
        op set[deref[rp]] = qword[addr[lastch]];
        op set[deref[rp + 1]] = 0;
        eval term.write[rp];
        eval term.write["   ^S Save  ^Q Quit"];
        eval term.write["\x1b[K"];
    };

    // draw() — full redraw
    declare op[draw()] {
        eval term.winsize[];
        expr[r] = term[rows];
        expr[c] = term[cols];
        op set[rows] = r;
        op set[cols] = c;

        // vertical scroll
        if[cy < top] {
            op set[top] = cy;
        };
        if[cy >= top + r - 1] {
            op set[top] = cy - r + 2;
        };
        // horizontal scroll
        if[cx < sx] {
            op set[sx] = cx;
        };
        if[cx >= sx + c - 1] {
            op set[sx] = cx - c + 2;
        };

        // text rows
        expr[i] = 0;
        limit[][i < r - 1][i += 1] {
            expr[li] = top + i;
            if[li < nlines] {
                eval draw_line[li, i];
            } else {
                eval blank_row[i];
            };
        };
        eval draw_status[];
        eval term.move[cy - top + 1, cx - sx + 1];
    };
}

// ─── store[state] — the fresh-struct target for init's first-field compound
// store instance (state[flags &= ~(FLAG_DIRTY | FLAG_DONE), ...]). Fields are
// copied out of the instance into ed's persistent state before init returns.
store[state] {
    var[flags];
    var[rows];
    var[cols];
}

// ─── main — thin driver: init, raw mode, key loop ───────────────────────────

declare func[main(argc[int], argv[ptr])] return[void] {
    eval ed.init[argc, argv];
    eval term.rawon[];
    eval term.hide_cursor[];
    eval ed.draw[];

    // run until quit_prompt raises the FLAG_DONE bit (Ctrl+Q)
    limit[][(ed[flags] & FLAG_DONE) == 0][] {
        eval term.getkey[];
        expr[k] = term[key];

        match[k] {
            [17]     { eval ed.quit_prompt[]; };    // Ctrl+Q
            [19]     { eval ed.save[]; };           // Ctrl+S
            [1000]   { eval ed.move_up[]; };        // up
            [1001]   { eval ed.move_down[]; };      // down
            [1002]   { eval ed.move_right[]; };     // right
            [1003]   { eval ed.move_left[]; };      // left
            [1004]   { eval ed.home[]; };           // home
            [1005]   { eval ed.end[]; };            // end
            [1006]   { eval ed.pgup[]; };           // pgup
            [1007]   { eval ed.pgdn[]; };           // pgdn
            [1008]   { eval ed.del_fwd[]; };        // del
            [127]    { eval ed.backspace[]; };      // backspace
            [10, 13] { eval ed.enter[]; };          // enter (LF or CR in raw mode)
            [9]      { eval ed.tab[]; };            // tab
            [32..126] { eval ed.insert_char[k]; };  // printable chars
        };

        eval ed.draw[];
    };

    eval term.rawoff[];
    eval term.show_cursor[];
    op io.out[str]["\n"];
}
