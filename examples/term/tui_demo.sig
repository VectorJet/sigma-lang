/*
 * A small task manager in the terminal, written with term::ui: a list, a
 * form, a checkbox, a progress bar, a scrolling log, mouse and keyboard.
 *
 *   build/sigc examples/term/tui_demo.sig -o /tmp/tui_demo && /tmp/tui_demo
 *
 * Tab / Shift+Tab move between widgets, the mouse clicks and scrolls, Enter
 * or a click on a task toggles it, q (outside the text field) or Ctrl+C quits.
 */
use[std::alloc::heap];
use[term::layout];
use[term::screen];
use[term::session];
use[term::ui];

const MAX_TASKS: i64 = 32;

mut TASKS: array[str, 32];
mut NOTES: array[str, 32];
mut DONE: array[bool, 32];
mut LABEL_DONE: array[str, 32]; // the list's labels, made once per task
mut LABEL_OPEN: array[str, 32];
mut COUNT: i64 = 0;
expr NUMBERS: array[str, 32] = [
    "1",
    "2",
    "3",
    "4",
    "5",
    "6",
    "7",
    "8",
    "9",
    "10",
    "11",
    "12",
    "13",
    "14",
    "15",
    "16",
    "17",
    "18",
    "19",
    "20",
    "21",
    "22",
    "23",
    "24",
    "25",
    "26",
    "27",
    "28",
    "29",
    "30",
    "31",
    "32",
];

// the log: the last lines of what happened
mut LOG: array[str, 64];
mut NLOG: i64 = 0;

func add_task[t: str, note: str] {
    @unsafe {
        if[COUNT < MAX_TASKS] {
            set TASKS[COUNT]      = keep_at[bitcast[t.data, i64], t.len as i64];
            set NOTES[COUNT]      = keep_at[bitcast[note.data, i64], note.len as i64];
            set DONE[COUNT]       = false;
            set LABEL_DONE[COUNT] = keep2["✔ ", t];
            set LABEL_OPEN[COUNT] = keep2["  ", t];
            set COUNT += 1;
        };
    };
}

func log[line: str] {
    @unsafe {
        if[NLOG == 64] {
            mut i: i64 = 1;
            limit[i < 64][i += 1] {
                set LOG[i - 1] = LOG[i];
            };
            set NLOG = 63;
        };
        set LOG[NLOG] = keep_at[bitcast[line.data, i64], line.len as i64];
        set NLOG += 1;
    };
}

// a heap copy of the n bytes at `at`, as a string that lives on (taking an
// address, not a str, so the copy is not tied to the caller's memory)
func keep_at[at: i64, n: i64] return[str] {
    @unsafe {
        match heap::malloc[n + 1] {
            Ok[p] => {
                expr b     = bitcast[p, i64];
                mut i: i64 = 0;
                limit[i < n][i += 1] {
                    set deref[bitcast[b + i, rawptr], u8] = deref[bitcast[at + i, rawptr], u8];
                };
                return view[bitcast[b, ptr[u8]], n] as str;
            },
            Err[e] => { return ""; },
        };
    };
}

func keep[s: noescape str] return[str] {
    @unsafe {
        return keep_at[bitcast[s.data, i64], s.len as i64];
    };
}

func main[] {
    add_task[
        "Port the input parser",
        "Keys, mouse, paste and focus, checked against opentui's own parser on thousands of vectors.",
    ];
    add_task[
        "Cell buffer and renderer",
        "Only the cells that changed reach the terminal, inside synchronized output so a frame never tears.",
    ];
    add_task[
        "Layout",
        "Rows and columns that fit, grow, or take a fixed or percent size, with padding, gaps, borders and wrapping text.",
    ];
    add_task[
        "Widgets",
        "Buttons, checkboxes, text fields, lists, progress bars, spinners and scrolling areas, all immediate mode.",
    ];
    add_task["Write the demo", "This program: everything above in about two hundred lines of Sigma."];
    set DONE[0] = true;
    set DONE[1] = true;
    log["started"];

    mut app                       = ui::app_new[session::MOUSE | session::PASTE];
    expr a                        = addr[app];
    mut lv                        = ui::listview_new[];
    mut tb                        = ui::textbox_new[120];
    mut show_done                 = true;
    mut log_scroll: i64           = 0;
    mut tab: i64                  = 0;
    mut tv                        = ui::listview_new[];
    mut notes                     = ui::textbox_new[4096];
    expr tab_names: array[str, 4] = ["Details", "Table", "Notes", "Image"];
    // a picture drawn in code: a disc shaded from cyan to violet, with a ring
    mut pic     = screen::image_new[48, 32];
    mut py: i64 = 0;
    limit[py < 32][py += 1] {
        mut px: i64 = 0;
        limit[px < 48][px += 1] {
            expr dx = (px - 24) * 2 / 3;
            expr dy = py - 16;
            expr d2 = dx * dx + dy * dy;
            if[d2 < 196] {
                addr[pic].set_pixel[px, py, screen::rgb[40 + px * 4, 180 - py * 3, 200 + py]];
            } elif[d2 < 225] {
                addr[pic].set_pixel[px, py, screen::rgb[255, 255, 255]];
            };
        };
    };
    expr headers: array[str, 3] = ["#", "Task", "State"];
    mut cells: array[str, 96];
    expr accent = screen::indexed[6];
    expr muted  = screen::indexed[8];

    // a 100 ms timeout keeps the spinner turning
    limit[a.frame[100]] {
        // the tasks on show
        mut shown: array[str, 32];
        mut which: array[i64, 32];
        mut n: i64    = 0;
        mut done: i64 = 0;
        mut i: i64    = 0;
        limit[i < COUNT][i += 1] {
            if[DONE[i]] {
                set done += 1;
            };
            if[show_done || !DONE[i]] {
                set which[n] = i;
                if[DONE[i]] {
                    set shown[n] = LABEL_DONE[i];
                } else {
                    set shown[n] = LABEL_OPEN[i];
                };
                set n += 1;
            };
        };

        a.open[0, layout::style[].column[].grow[]];

        // header
        a.open[0, layout::style[].row[].grow_x[1].pad_x[1].gap[1].bg[accent]];
        a.label["Sigma tasks", layout::style[].bold[].fg[screen::default_bg[]]];
        a.spinner[];
        a.spacer[];
        a.label["term::ui demo", layout::style[].fg[screen::default_bg[]]];
        a.close[];

        // body: the list, and the details
        a.open[0, layout::style[].row[].grow[].pad[1].gap[2]];

        a.open[0, layout::style[].column[].pct_x[45].grow_y[1].border[screen::BORDER_ROUNDED, muted].pad_x[1]];
        a.title["Tasks"];
        if[a.list[ui::id["tasks"], shown[0 until (n as u64)], addr[lv], 0] && n > 0] {
            expr t      = which[addr[lv].selected];
            set DONE[t] = !DONE[t];
            if[DONE[t]] {
                log[keep2["done: ", TASKS[t]]];
            } else {
                log[keep2["reopened: ", TASKS[t]]];
            };
        };
        a.close[];

        a.open[0, layout::style[].column[].grow[].gap[1]];
        a.tabs[ui::id["tabs"], tab_names[0 until 4], addr[tab]];
        a.open[0, layout::style[].column[].grow_x[1].border[screen::BORDER_ROUNDED, muted].pad_x[1]];
        a.title[tab_names[tab]];
        if[tab == 0 && n > 0] {
            expr t = which[addr[lv].selected];
            a.label[TASKS[t], layout::style[].bold[]];
            a.label[NOTES[t], layout::style[].wrap[].grow_x[1]];
        } elif[tab == 0] {
            a.label["Nothing to show.", layout::style[].dim[]];
        } elif[tab == 1] {
            // every task, finished or not; Enter or a click toggles one
            set i = 0;
            limit[i < COUNT][i += 1] {
                set cells[i * 3]     = NUMBERS[i];
                set cells[i * 3 + 1] = TASKS[i];
                if[DONE[i]] {
                    set cells[i * 3 + 2] = "done";
                } else {
                    set cells[i * 3 + 2] = "open";
                };
            };
            if[a.table[ui::id["table"], headers[0 until 3], cells[0 until ((COUNT * 3) as u64)], addr[tv], 5]] {
                expr t      = addr[tv].selected;
                set DONE[t] = !DONE[t];
                log[keep2["toggled in the table: ", TASKS[t]]];
            };
        } elif[tab == 2] {
            a.textarea[ui::id["notes"], addr[notes], 5];
        } else {
            a.open[0, layout::style[].row[].grow_x[1].align[layout::CENTER, layout::START]];
            a.image[addr[pic], 24, 8];
            a.close[];
        };
        a.close[];

        a.open[0, layout::style[].row[].grow_x[1].gap[1]];
        a.label["New task", layout::style[]];
        mut add = a.input[ui::id["new"], addr[tb], 0];
        if[a.button[ui::id["add"], "Add"]] {
            set add = true;
        };
        a.close[];
        if[add && addr[tb].len > 0] {
            expr t = keep[addr[tb].text[]];
            add_task[t, "Added just now."];
            log[keep2["added: ", t]];
            addr[tb].clear[];
        };

        if[a.checkbox[ui::id["showdone"], "Show finished tasks", addr[show_done]]] {
            log["toggled the filter"];
        };

        a.open[0, layout::style[].row[].grow_x[1].gap[1]];
        // ui copies every string it is given, so a scratch buffer will do
        a.label[count_label[done, COUNT], layout::style[]];
        a.progress[done, COUNT];
        a.close[];

        // the log
        a.scroll_open[
            ui::id["log"],
            addr[log_scroll],
            layout::style[].column[].grow[].border[screen::BORDER_SINGLE, muted].pad_x[1],
        ];
        a.title["Log"];
        set i = 0;
        limit[i < NLOG][i += 1] {
            a.label[LOG[i], layout::style[].dim[]];
        };
        a.close[];
        a.close[];

        a.close[];

        // footer
        a.open[0, layout::style[].row[].grow_x[1].pad_x[1].gap[1]];
        a.label["Tab focus · Enter toggle · mouse works · q quit ·", layout::style[].dim[]];
        a.link["Sigma", "https://github.com/"];
        a.close[];
        a.close[];

        if[a.key[113, 0]] {
            a.quit[];
        };
    };
    a.finish[];
}

// small string helpers: copies that outlive the frame

func keep2[x: str, y: str] return[str] {
    return keep3[x, y, ""];
}

func keep3[x: str, y: str, z: str] return[str] {
    @unsafe {
        expr n = (x.len + y.len + z.len) as i64;
        match heap::malloc[n + 1] {
            Ok[p] => {
                expr b     = bitcast[p, i64];
                mut k: i64 = 0;
                mut i: i64 = 0;
                limit[i < (x.len as i64)][i += 1] {
                    set deref[bitcast[b + k, rawptr], u8] = x[i];
                    set k += 1;
                };
                set i = 0;
                limit[i < (y.len as i64)][i += 1] {
                    set deref[bitcast[b + k, rawptr], u8] = y[i];
                    set k += 1;
                };
                set i = 0;
                limit[i < (z.len as i64)][i += 1] {
                    set deref[bitcast[b + k, rawptr], u8] = z[i];
                    set k += 1;
                };
                return view[bitcast[b, ptr[u8]], n] as str;
            },
            Err[e] => { return ""; },
        };
    };
}

mut SCRATCH: array[u8, 48];

// "<done> of <total>" in a scratch buffer
func count_label[done: i64, total: i64] return[str] {
    @unsafe {
        mut k: i64 = 0;
        set k      = put_int[k, done];
        expr of    = " of ";
        mut i: i64 = 0;
        limit[i < 4][i += 1] {
            set SCRATCH[k] = of[i];
            set k += 1;
        };
        set k = put_int[k, total];
        return view[bitcast[addr[SCRATCH[0]], ptr[u8]], k] as str;
    };
}

func put_int[at: i64, v: i64] return[i64] {
    mut k = at;
    if[v >= 10] {
        set k = put_int[k, v / 10];
    };
    set SCRATCH[k] = (48 + v % 10) as u8;
    return k + 1;
}
