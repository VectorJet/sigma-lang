/*
 * A small Elm / Bubble Tea-style app hosted by term::ui::app.
 *
 *   build/sigc examples/term/tea_demo.sig -o /tmp/tea_demo && /tmp/tea_demo
 *
 * The Program owns the model/update/view cycle. term::ui translates terminal
 * events into messages, dispatches returned commands inline, and paints the
 * model's view after the immediate-mode widget tree.
 *
 *   Up / Down or j / k  select a task
 *   Space               toggle the selected task (runs a save effect)
 *   r                   reset all tasks (runs a reset effect)
 *   q                   quit through MSG_QUIT
 *
 * Mouse clicks select and toggle a task. Paste, focus, resize and frame ticks
 * are also reflected in the status panel. Ctrl+C is handled by the host app.
 */
use[term::input];
use[term::program];
use[term::screen];
use[term::session];
use[term::ui];

const MSG_BOOTED: i64 = 100;
const MSG_SAVED: i64  = 101;
const MSG_RESET: i64  = 102;

expr TASKS: array[str, 3] = [
    "Wire the event loop",
    "Update the application model",
    "Paint the current view",
];
expr DIGITS: array[str, 10] = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"];
expr STATUSES: array[str, 8] = [
    "Waiting for init command",
    "Init command returned; model is ready",
    "Save effect completed and returned a message",
    "Reset effect completed and returned a message",
    "Paste received; borrowed text consumed immediately",
    "Terminal resized; model dimensions updated",
    "Focus changed",
    "Quit message delivered to the model",
];

store Model {
    mut selected:       i64;
    mut done0:          bool;
    mut done1:          bool;
    mut done2:          bool;
    mut status:         i64;
    mut saves:          i64;
    mut ticks:          i64;
    mut elapsed_ms:     i64;
    mut paste_bytes:    i64;
    mut width:          i64;
    mut height:         i64;
    mut quit_requested: bool;
    mut quit_seen:      bool;
}

func boot_effect[ctx: i64] return[program::Message] {
    return program::message[MSG_BOOTED, 0, 0, 0, 0, ""];
}

func save_effect[task: i64] return[program::Message] {
    // A real host could schedule I/O elsewhere and send this result later.
    // The built-in UI adapter intentionally executes demo commands inline.
    return program::message[MSG_SAVED, task, 0, 0, 0, ""];
}

func reset_effect[ctx: i64] return[program::Message] {
    return program::message[MSG_RESET, 0, 0, 0, 0, ""];
}

func init_model[ctx: i64] return[program::Command] {
    return program::command[ctx, boot_effect];
}

func update_model[ctx: i64, msg: program::Message] return[program::Command] {
    @unsafe {
        expr m = bitcast[ctx, ptr[Model]];

        if[msg.kind == MSG_BOOTED] {
            set m.status = 1;
        } elif[msg.kind == MSG_SAVED] {
            set m.saves += 1;
            set m.status = 2;
        } elif[msg.kind == MSG_RESET] {
            set m.status = 3;
        } elif[msg.kind == program::MSG_RESIZE] {
            set m.width  = msg.a;
            set m.height = msg.b;
            set m.status = 5;
        } elif[msg.kind == program::MSG_TICK] {
            set m.ticks += 1;
            set m.elapsed_ms += msg.a;
        } elif[msg.kind == program::MSG_PASTE] {
            // Message.text is borrowed from the session. Only retain its
            // length here; the adapter drains it before the next poll.
            set m.paste_bytes += msg.text.len as i64;
            set m.status = 4;
        } elif[msg.kind == program::MSG_FOCUS] {
            set m.status = 6;
        } elif[msg.kind == program::MSG_QUIT] {
            set m.quit_seen = true;
            set m.status    = 7;
        } elif[msg.kind == program::MSG_MOUSE] {
            if[msg.a == input::MOUSE_DOWN && msg.c >= 8 && msg.c <= 12] {
                set m.selected = (msg.c - 8) / 2;
                if[m.selected == 0] { set m.done0 = !m.done0; };
                if[m.selected == 1] { set m.done1 = !m.done1; };
                if[m.selected == 2] { set m.done2 = !m.done2; };
                set m.status = 2;
                return program::command[m.selected + 1, save_effect];
            };
        } elif[msg.kind == program::MSG_KEY && msg.c != input::KEY_RELEASE] {
            if[msg.a == input::KEY_UP || msg.a == 107] {
                set m.selected = (m.selected + 2) % 3;
            } elif[msg.a == input::KEY_DOWN || msg.a == 106] {
                set m.selected = (m.selected + 1) % 3;
            } elif[msg.a == 32] {
                if[m.selected == 0] { set m.done0 = !m.done0; };
                if[m.selected == 1] { set m.done1 = !m.done1; };
                if[m.selected == 2] { set m.done2 = !m.done2; };
                set m.status = 2;
                return program::command[m.selected + 1, save_effect];
            } elif[msg.a == 114] {
                set m.done0  = false;
                set m.done1  = false;
                set m.done2  = false;
                set m.status = 3;
                return program::command[0, reset_effect];
            } elif[msg.a == 113] {
                set m.quit_requested = true;
            };
        };
    };
    return program::none_command[];
}

func view_model[ctx: i64, dst_addr: i64] {
    @unsafe {
        expr m           = bitcast[ctx, ptr[Model]];
        expr dst         = bitcast[dst_addr, ptr[screen::buffer]];
        expr w           = dst.width;
        expr h           = dst.height;
        expr bg          = screen::rgb[13, 17, 23];
        expr surface     = screen::rgb[21, 27, 36];
        expr row_bg      = screen::rgb[25, 34, 44];
        expr selected_bg = screen::rgb[25, 45, 49];
        expr rule        = screen::rgb[42, 52, 65];
        expr ink         = screen::rgb[225, 231, 239];
        expr muted       = screen::rgb[128, 141, 158];
        expr accent      = screen::rgb[103, 220, 190];

        mut complete: i64 = 0;
        if[m.done0] { set complete += 1; };
        if[m.done1] { set complete += 1; };
        if[m.done2] { set complete += 1; };

        dst.clear[bg];

        // A compact top bar, with brand and live state rather than a title box.
        dst.fill_rect[0, 0, w, 1, surface];
        dst.draw_text[2, 0, "SIGMA", accent, screen::TRANSPARENT, screen::ATTR_BOLD];
        dst.draw_text[9, 0, "/  PLAYGROUND", muted, screen::TRANSPARENT, 0];
        dst.draw_text[w - 13, 0, "● LIVE", accent, screen::TRANSPARENT, screen::ATTR_BOLD];

        // Page heading and quiet context line.
        dst.draw_text[2, 2, "Make progress.", ink, screen::TRANSPARENT, screen::ATTR_BOLD];
        dst.draw_text[2, 3, "A tiny task app powered by messages and effects.", muted, screen::TRANSPARENT, 0];
        dst.fill_rect[2, 4, w - 4, 1, rule];

        // Main queue: each item gets a little breathing room. Only the active
        // row receives a soft tint and a slim accent rail.
        dst.draw_text[2, 6, "YOUR QUEUE", muted, screen::TRANSPARENT, screen::ATTR_BOLD];
        dst.draw_text[39, 6, "03 TASKS", muted, screen::TRANSPARENT, 0];
        mut i: i64 = 0;
        limit[i < 3][i += 1] {
            expr y      = 8 + i * 2;
            mut is_done = false;
            if[i == 0] { set is_done = m.done0; };
            if[i == 1] { set is_done = m.done1; };
            if[i == 2] { set is_done = m.done2; };
            if[i == m.selected] {
                dst.fill_rect[2, y - 1, 47, 2, selected_bg];
                dst.fill_rect[2, y - 1, 1, 2, accent];
            } elif[is_done] {
                dst.fill_rect[2, y - 1, 47, 2, row_bg];
            };
            dst.draw_text[5, y, ["01", "02", "03"][i], muted, screen::TRANSPARENT, 0];
            if[is_done] {
                dst.draw_text[9, y, "✓", accent, screen::TRANSPARENT, screen::ATTR_BOLD];
                dst.draw_text[12, y, TASKS[i], muted, screen::TRANSPARENT, 0];
                dst.draw_text[45, y, "DONE", accent, screen::TRANSPARENT, screen::ATTR_BOLD];
            } else {
                if[i == m.selected] {
                    dst.draw_text[9, y, "◉", accent, screen::TRANSPARENT, screen::ATTR_BOLD];
                    dst.draw_text[12, y, TASKS[i], ink, screen::TRANSPARENT, screen::ATTR_BOLD];
                    dst.draw_text[43, y, "ACTIVE", accent, screen::TRANSPARENT, screen::ATTR_BOLD];
                } else {
                    dst.draw_text[9, y, "○", muted, screen::TRANSPARENT, 0];
                    dst.draw_text[12, y, TASKS[i], ink, screen::TRANSPARENT, 0];
                    dst.draw_text[45, y, "NEXT", muted, screen::TRANSPARENT, 0];
                };
            };
        };

        // Progress is deliberately a small inline meter, not another card.
        if[w >= 74 && h >= 22] {
            dst.draw_text[2, 15, "PROGRESS", muted, screen::TRANSPARENT, screen::ATTR_BOLD];
            dst.draw_text[13, 15, ["0", "1", "2", "3"][complete], accent, screen::TRANSPARENT, screen::ATTR_BOLD];
            dst.draw_text[14, 15, " / 3", muted, screen::TRANSPARENT, 0];
            dst.fill_rect[2, 16, 46, 1, rule];
            if[complete > 0] {
                dst.fill_rect[2, 16, complete * 46 / 3, 1, accent];
            };
            // A hairline separates the activity rail; no enclosing border.
            dst.fill_rect[53, 6, 1, 13, rule];
            dst.draw_text[56, 6, "LIVE SIGNAL", muted, screen::TRANSPARENT, screen::ATTR_BOLD];

            dst.draw_text[56, 8, "FRAMES", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                56,
                9,
                [
                    "0",
                    "1",
                    "2",
                    "3",
                    "4",
                    "5",
                    "6",
                    "7",
                    "8",
                    "9",
                ][m.ticks % 10],
                ink,
                screen::TRANSPARENT,
                screen::ATTR_BOLD,
            ];
            dst.draw_text[58, 9, "ticks", muted, screen::TRANSPARENT, 0];

            dst.draw_text[56, 11, "EFFECTS", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                56,
                12,
                [
                    "0",
                    "1",
                    "2",
                    "3",
                    "4",
                    "5",
                    "6",
                    "7",
                    "8",
                    "9",
                ][m.saves % 10],
                ink,
                screen::TRANSPARENT,
                screen::ATTR_BOLD,
            ];
            dst.draw_text[58, 12, "saved", muted, screen::TRANSPARENT, 0];

            dst.draw_text[56, 14, "PASTE", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                56,
                15,
                [
                    "0",
                    "1",
                    "2",
                    "3",
                    "4",
                    "5",
                    "6",
                    "7",
                    "8",
                    "9",
                ][m.paste_bytes % 10],
                ink,
                screen::TRANSPARENT,
                screen::ATTR_BOLD,
            ];
            dst.draw_text[58, 15, "bytes", muted, screen::TRANSPARENT, 0];

            dst.draw_text[56, 17, "WINDOW", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                56,
                18,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][(m.width / 10) % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[
                57,
                18,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][m.width % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[58, 18, "×", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                59,
                18,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][(m.height / 10) % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[
                60,
                18,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][m.height % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];

            dst.fill_rect[2, 18, 47, 1, surface];
            dst.draw_text[3, 18, "●", accent, screen::TRANSPARENT, 0];
            dst.draw_text[
                5,
                18,
                [
                    "STARTING",
                    "READY",
                    "SAVED",
                    "RESET",
                    "PASTED",
                    "RESIZED",
                    "FOCUS",
                    "EXITING",
                ][m.status],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[56, 20, "MODEL / UPDATE / VIEW", muted, screen::TRANSPARENT, 0];
        } else {
            dst.draw_text[2, 14, "PROGRESS", muted, screen::TRANSPARENT, screen::ATTR_BOLD];
            dst.draw_text[13, 14, ["0", "1", "2", "3"][complete], accent, screen::TRANSPARENT, screen::ATTR_BOLD];
            dst.draw_text[14, 14, " / 3", muted, screen::TRANSPARENT, 0];
            dst.fill_rect[2, 15, 46, 1, rule];
            if[complete > 0] {
                dst.fill_rect[2, 15, complete * 46 / 3, 1, accent];
            };
            dst.draw_text[
                2,
                16,
                [
                    "START",
                    "READY",
                    "SAVED",
                    "RESET",
                    "PASTED",
                    "RESIZE",
                    "FOCUS",
                    "EXIT",
                ][m.status],
                ink,
                screen::TRANSPARENT,
                screen::ATTR_BOLD,
            ];
            dst.draw_text[13, 16, "FRAMES", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                20,
                16,
                [
                    "0",
                    "1",
                    "2",
                    "3",
                    "4",
                    "5",
                    "6",
                    "7",
                    "8",
                    "9",
                ][m.ticks % 10],
                ink,
                screen::TRANSPARENT,
                screen::ATTR_BOLD,
            ];
            dst.draw_text[24, 16, "SAVES", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                30,
                16,
                [
                    "0",
                    "1",
                    "2",
                    "3",
                    "4",
                    "5",
                    "6",
                    "7",
                    "8",
                    "9",
                ][m.saves % 10],
                ink,
                screen::TRANSPARENT,
                screen::ATTR_BOLD,
            ];
            dst.draw_text[34, 16, "PASTE", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                40,
                16,
                [
                    "0",
                    "1",
                    "2",
                    "3",
                    "4",
                    "5",
                    "6",
                    "7",
                    "8",
                    "9",
                ][(m.paste_bytes / 10) % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[
                41,
                16,
                [
                    "0",
                    "1",
                    "2",
                    "3",
                    "4",
                    "5",
                    "6",
                    "7",
                    "8",
                    "9",
                ][m.paste_bytes % 10],
                ink,
                screen::TRANSPARENT,
                screen::ATTR_BOLD,
            ];
            dst.draw_text[
                44,
                16,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][(m.width / 10) % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[
                45,
                16,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][m.width % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[46, 16, "x", muted, screen::TRANSPARENT, 0];
            dst.draw_text[
                47,
                16,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][(m.height / 10) % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
            dst.draw_text[
                48,
                16,
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][m.height % 10],
                ink,
                screen::TRANSPARENT,
                0,
            ];
        };

        // One understated command strip. It stays readable on narrow terminals.
        dst.fill_rect[0, h - 1, w, 1, surface];
        dst.draw_text[2, h - 1, "↑↓ MOVE", muted, screen::TRANSPARENT, 0];
        dst.draw_text[13, h - 1, "SPACE TOGGLE", ink, screen::TRANSPARENT, screen::ATTR_BOLD];
        dst.draw_text[30, h - 1, "R RESET", muted, screen::TRANSPARENT, 0];
        dst.draw_text[41, h - 1, "Q QUIT", muted, screen::TRANSPARENT, 0];
    };
}

func model_context[m: noescape ptr[Model]] return[i64] {
    @unsafe { return bitcast[m, i64]; };
}

func main[] {
    mut model = Model[
        selected = 0,
        done0 = false,
        done1 = false,
        done2 = false,
        status = 0,
        saves = 0,
        ticks = 0,
        elapsed_ms = 0,
        paste_bytes = 0,
        width = 0,
        height = 0,
        quit_requested = false,
        quit_seen = false,
    ];
    mut p   = program::new[model_context[addr[model]], init_model, update_model, view_model, 128];
    mut app = ui::app_new[session::MOUSE | session::PASTE | session::FOCUS];
    expr a  = addr[app];

    if[a.attach_program[addr[p]]] {
        mut sent_initial_size = false;
        limit[a.frame[100]] {
            if[!sent_initial_size] {
                a.send_program[program::resize[a.width[], a.height[]]];
                a.update_program[];
                set sent_initial_size = true;
            };
            if[model.quit_requested] {
                a.quit[];
            };
        };
    };

    a.detach_program[];
    a.finish[];
    expr pp = addr[p];
    pp.deinit[];
}
