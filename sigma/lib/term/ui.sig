/*
 * term/ui — immediate-mode terminal UIs in plain Sigma. Every frame the
 * program declares what is on screen; ui lays it out (term::layout), draws
 * it (term::screen), writes only what changed (term::render), and routes
 * input (term::session) to the widgets that own it.
 *
 *   mut app = ui::app_new[session::MOUSE | session::PASTE];
 *   expr a = addr[app];
 *   mut done = false;
 *   limit[a.frame[0 - 1]] {                  // -1: wait for input; n: at most n ms
 *       eval a.open[ui::id["main"], layout::style[].column[].pad[1].gap[1]];
 *       eval a.label["Hello", layout::style[].bold[]];
 *       if[a.button[ui::id["quit"], "Quit"]] { a.quit[]; };
 *       a.close[];
 *   };
 *   a.finish[];
 *
 * Widgets keep no state of their own: the program owns it (a bool, a
 * textbox, a listview, a scroll offset) and passes it in. Ids name elements
 * across frames, for clicks, hover and focus; ui::id hashes a name, ui::idx
 * a name and an index. Tab and Shift+Tab move focus through the focusable
 * widgets in the order they were declared; a click focuses what it hits.
 * Ctrl+C quits unless set_ctrl_c_quits[false].
 */

mode[functional];

use[max, min from std::core::order];
use[std::core::errors];
use[std::sync::mailbox];
use[std::sync::thread];
use[std::time::clock];
use[term::input];
use[term::layout];
use[term::render];
use[term::screen];
use[term::session];
use[term::text];
use[term::mouse];
use[term::event];
use[term::program];
use[Block, alloc, byte_at, grow, next_cap, put, put_byte, text_at, word from term::heapbuf];

const HIT_CAP: i64           = 512; // room to start with; all three grow
const FOCUS_CAP: i64         = 64;
const SCROLL_CAP: i64        = 16;
const PROGRAM_DRAIN_MAX: i64 = 4096;
const WORKERS_MAX: i64       = 16;
const MAIL_MAX: i64          = 256;

// what a background command's thread sends back
private store Done {
    msg:  program::Message;
    slot: i64;
}

// ---- ids --------------------------------------------------------------------------------------------------

// an element's id from its name (FNV-1a; never 0)
func id[name: str] return[i64] {
    mut h: i64 = 0 - 3750763034362895579;
    mut i: i64 = 0;
    limit[i < (name.len as i64)][i += 1] {
        set h = (h ^^ (name[i] as i64)) *% 1099511628211;
    };
    if[h == 0] {
        return 1;
    };
    return h;
}

// the id of the i-th of several elements named `name`
func idx[name: str, i: i64] return[i64] {
    expr h = (id[name] ^^ (i + 1)) *% 1099511628211;
    if[h == 0] {
        return 1;
    };
    return h;
}

// ---- program-owned widget state ---------------------------------------------------------------------------

// an editable line of text
store textbox {
    mut buf:    Block;
    mut cap:    i64;
    mut len:    i64;
    mut cursor: i64; // a byte offset
    mut top:    i64; // a text area's first visible line

    op text[self: noescape ptr[textbox]] return[str] {
        return text_at[self.buf, self.len];
    }

    op clear[self: noescape ptr[textbox]] {
        set self.len    = 0;
        set self.cursor = 0;
    }

    // insert s at the cursor (as much as fits)
    op insert[self: noescape ptr[textbox], s: str] {
        mut n = s.len as i64;
        if[self.len + n > self.cap] {
            set n = self.cap - self.len;
        };
        expr b   = self.buf;
        expr cur = self.cursor;
        mut i    = self.len - 1;
        limit[i >= cur][i -= 1] {
            put_byte[b, i + n, byte_at[b, i]];
        };
        set i = 0;
        limit[i < n][i += 1] {
            put_byte[b, cur + i, s[i] as i64];
        };
        set self.len += n;
        set self.cursor += n;
    }

    // delete n bytes at `at`
    op remove[self: noescape ptr[textbox], at: i64, n: i64] {
        expr b = self.buf;
        mut i  = at;
        limit[i + n < self.len][i += 1] {
            put_byte[b, i, byte_at[b, i + n]];
        };
        set self.len -= n;
        if[self.cursor > at] {
            set self.cursor = max[at, self.cursor - n];
        };
    }
}

func textbox_new[cap: i64] return[textbox] {
    return textbox[buf = alloc[max[cap, 1]], cap = cap, len = 0, cursor = 0, top = 0];
}

// a list's selection and first visible row
store listview {
    mut selected: i64;
    mut top:      i64;
}

func listview_new[] return[listview] {
    return listview[selected = 0, top = 0];
}

// colors and marks the widgets use
store Theme {
    mut accent: i64; // focus, selection, bars
    mut text:   i64;
    mut muted:  i64;

    op with_accent[self: Theme, c: i64] return[Theme] { mut t = self; set t.accent = c; return t; }
}

func theme_default[] return[Theme] {
    return Theme[accent = screen::indexed[6], text = screen::default_fg[], muted = screen::indexed[8]];
}

// ---- the app ----------------------------------------------------------------------------------------------

store app {
    mut sess:     session::session;
    mut modes:    i64;
    mut rend:     render::renderer;
    mut tree:     layout::tree;
    mut theme:    Theme;
    mut started:  bool;
    mut in_frame: bool;
    mut quitting: bool;
    mut ctrl_c:   bool;
    mut frames:   i64;
    mut t0:       i64;
    // optional Elm / Bubble Tea-style model attached to this app; caller-owned
    mut program_handle:  i64;
    mut program_last_ms: i64;
    // hit rectangles of the frame on screen: id, x, y, w, h
    mut hits:    Block;
    mut nhits:   i64;
    mut hit_cap: i64;
    // focusable ids, in order: last frame's and this frame's
    mut fprev:  Block;
    mut nfprev: i64;
    mut fcur:   Block;
    mut nfcur:  i64;
    mut focus:  i64;
    mut cprev:  i64; // the ids fprev and fcur hold
    mut ccur:   i64;
    // the pointer
    mut mouse_x:          i64;
    mut mouse_y:          i64;
    mut hover:            i64;
    mut pressed:          i64; // what a click this frame hit
    mut wheel_id:         i64; // what the wheel turned over, and how far (+ down)
    mut wheel:            i64;
    mut pointer:          mouse::MouseState;
    mut pointer_event:    mouse::MouseEvent;
    mut mouse_dispatcher: event::Dispatcher;
    // which events of this frame a widget took
    mut used: Block;
    // the text cursor: a node and a column in it
    mut cur_node: i64;
    mut cur_col:  i64;
    mut cur_cell: i64; // or the address of a painted element's caret cell
    // scrolling elements: the offset's address and the node
    mut scrolls:    Block;
    mut nscroll:    i64;
    mut scroll_cap: i64;
    // messages from other threads, and background commands' results
    mut inbox:   mailbox::Mailbox[program::Message]; // blk 0 until asked for
    mut done:    mailbox::Mailbox[Done];
    mut workers: array[thread::thread, 16];
    mut busy:    i64; // a bit for each worker slot in use

    // ---- other input ----

    // Makes frame[] also wake when fd is readable (a socket, a child's pipe,
    // a file watch); ready[fd] then says so. Read it or unwatch it, or every
    // frame returns at once.
    op watch[self: noescape ptr[app], fd: i64] return[bool] {
        expr sp = addr[self.sess];
        return sp.watch[fd];
    }

    op unwatch[self: noescape ptr[app], fd: i64] {
        expr sp = addr[self.sess];
        sp.unwatch[fd];
    }

    op ready[self: noescape ptr[app], fd: i64] return[bool] {
        expr sp = addr[self.sess];
        return sp.readable[fd];
    }

    // The app's mailbox, to hand to other threads: a post from one wakes
    // frame[]. An attached program gets the messages; else take them with
    // take_message. An Err: out of memory or descriptors.
    op mailbox[self: noescape ptr[app]] return[mailbox::Mailbox[program::Message]!errors::CoreError] {
        if[self.inbox.blk == 0] {
            expr box       = mailbox::new[program::Message][MAIL_MAX]?;
            set self.inbox = box;
            expr sp        = addr[self.sess];
            sp.watch[box.fd[]];
        };
        return Ok[self.inbox];
    }

    // the oldest posted message, for apps without an attached program
    op take_message[self: noescape ptr[app], dst: noescape ptr[program::Message]] return[bool] {
        if[self.inbox.blk == 0] {
            return false;
        };
        return self.inbox.take[dst];
    }

    // background commands still running
    op working[self: noescape ptr[app]] return[i64] {
        mut n: i64 = 0;
        mut k: i64 = 0;
        limit[k < WORKERS_MAX][k += 1] {
            if[(self.busy & (1 << k)) != 0] {
                set n += 1;
            };
        };
        return n;
    }

    // ---- the loop ----

    // Shows the last frame, waits up to timeout_ms (-1: until input) for
    // events, and begins the next frame. False once quit was asked.
    op frame[self: noescape ptr[app], timeout_ms: i64] return[bool] {
        return next_frame[self, timeout_ms];
    }

    /*
     * Attach an application-owned program model. Its lifetime must exceed the
     * attachment. Init effects and subsequent commands run inline by default;
     * use program_send/update_program to enqueue and process host messages.
     * For custom effect scheduling, use Program directly without attaching.
     * The program view is painted after this app's widgets.
     */
    op attach_program[self: noescape ptr[app], p: noescape ptr[program::Program]] return[bool] {
        @unsafe {
            if[self.program_handle != 0] { return false; };
            set self.program_handle  = bitcast[p, i64];
            set self.program_last_ms = clock::nanos[] / 1000000;
            expr cmd                 = p.start[];
            if[cmd.enabled] { run_command[self, p, cmd]; };
            drain_program[self, p];
            return true;
        };
    }

    op detach_program[self: noescape ptr[app]] {
        { set self.program_handle = 0; };
    }

    // Queue an application-defined message for the attached model.
    op send_program[self: noescape ptr[app], msg: program::Message] return[bool] {
        @unsafe {
            if[self.program_handle == 0] { return false; };
            expr pp = bitcast[self.program_handle, ptr[program::Program]];
            return pp.send[msg];
        };
    }

    // Process queued messages and inline effects now. Normally frame[] does
    // this automatically after translating the just-polled session events.
    op update_program[self: noescape ptr[app]] return[i64] {
        @unsafe {
            if[self.program_handle == 0] { return 0; };
            expr pp = bitcast[self.program_handle, ptr[program::Program]];
            return drain_program[self, pp];
        };
    }

    // Paint the attached program into this frame's renderer back buffer.
    // Normally end_frame[] does this after immediate-mode widget painting.
    op draw_program[self: noescape ptr[app]] {
        @unsafe {
            if[self.program_handle == 0] { return; };
            expr pp = bitcast[self.program_handle, ptr[program::Program]];
            expr rp = addr[self.rend];
            pp.draw[rp.next[]];
        };
    }

    op quit[self: noescape ptr[app]] {
        @unsafe {
            if[!self.quitting && self.program_handle != 0] {
                expr pp = bitcast[self.program_handle, ptr[program::Program]];
                pp.send[program::quit[]];
                drain_program[self, pp];
            };
            set self.quitting = true;
        };
    }

    // Paint the frame that is open now without starting the next one. For
    // headless tests; the normal loop calls this from next_frame.
    op present[self: noescape ptr[app]] {
        if[self.in_frame] {
            end_frame[self];
            set self.in_frame = false;
        };
    }

    // The cells of the frame last painted (headless or real).
    op buffer[self: noescape ptr[app]] return[ptr[screen::buffer]] {
        return addr[self.rend.cur];
    }

    // Geometry an element had in the last frame; -1 when it was not there.
    op rect_x[self: noescape ptr[app], i: i64] return[i64] {
        return rect_of[self, i, 0];
    }
    op rect_y[self: noescape ptr[app], i: i64] return[i64] {
        return rect_of[self, i, 1];
    }
    op rect_w[self: noescape ptr[app], i: i64] return[i64] {
        return rect_of[self, i, 2];
    }
    op rect_h[self: noescape ptr[app], i: i64] return[i64] {
        return rect_of[self, i, 3];
    }

    // The pointer position from the last polled events (-1 before any).
    op pointer_x[self: noescape ptr[app]] return[i64] {
        return self.mouse_x;
    }
    op pointer_y[self: noescape ptr[app]] return[i64] {
        return self.mouse_y;
    }

    // gives the terminal back
    op finish[self: noescape ptr[app]] {
        expr sp = addr[self.sess];
        sp.leave[];
        set self.program_handle = 0;
    }

    op set_ctrl_c_quits[self: noescape ptr[app], on: bool] {
        set self.ctrl_c = on;
    }

    // Register the stable target tree used by semantic mouse events. Listener
    // callbacks receive an event::Event whose payload is a borrowed
    // term::mouse::MouseEvent, valid only for the synchronous dispatch.
    op add_mouse_target[self: noescape ptr[app], id: i64, parent: i64] return[bool] {
        return self.mouse_dispatcher.add_target[id, parent];
    }

    op on_mouse[
        self: noescape ptr[app],
        target: i64,
        kind: i64,
        capture: bool,
        priority: i64,
        context: i64,
        handler: func[i64, i64] return[void],
    ] return[bool] {
        return self.mouse_dispatcher.listen[target, kind, capture, priority, context, handler];
    }

    op pointer_event[self: noescape ptr[app]] return[mouse::MouseEvent] {
        return self.pointer_event;
    }

    op dragging[self: noescape ptr[app]] return[bool] {
        return self.pointer.dragging;
    }

    op set_theme[self: noescape ptr[app], t: Theme] {
        set self.theme = t;
    }

    op width[self: noescape ptr[app]] return[i64] {
        expr sp = addr[self.sess];
        return sp.width[];
    }

    op height[self: noescape ptr[app]] return[i64] {
        expr sp = addr[self.sess];
        return sp.height[];
    }

    // milliseconds since the app started (for animation)
    op millis[self: noescape ptr[app]] return[i64] {
        return (clock::nanos[] - self.t0) / 1000000;
    }

    // ---- elements ----

    // open a container; its children follow until close
    op open[self: noescape ptr[app], i: i64, s: layout::Style] return[i64] {
        expr tp = addr[self.tree];
        return tp.open[i, s];
    }

    op close[self: noescape ptr[app]] {
        expr tp = addr[self.tree];
        tp.close[];
    }

    // a title on the open element's border
    op title[self: noescape ptr[app], t: str] {
        expr tp = addr[self.tree];
        tp.title[tp.top[], t];
    }

    op label[self: noescape ptr[app], t: str, s: layout::Style] return[i64] {
        expr tp = addr[self.tree];
        return tp.leaf_text[0, s, t];
    }

    // an empty element taking the leftover space
    op spacer[self: noescape ptr[app]] {
        expr tp = addr[self.tree];
        tp.open[0, layout::style[].grow[]];
        tp.close[];
    }

    // text that opens url when clicked in the terminal (OSC 8 hyperlink)
    op link[self: noescape ptr[app], t: str, url: str] return[i64] {
        expr tp = addr[self.tree];
        return tp.leaf_text[0, layout::style[].fg[self.theme.accent].underline[].link[screen::link[url]], t];
    }

    // a horizontal line across the open element
    op rule[self: noescape ptr[app]] {
        expr tp = addr[self.tree];
        tp.leaf_text[0, layout::style[].grow_x[1].fg[self.theme.muted], RULE];
    }

    // ---- input ----

    op focused[self: noescape ptr[app], i: i64] return[bool] {
        return self.focus == i && i != 0;
    }

    op set_focus[self: noescape ptr[app], i: i64] {
        set self.focus = i;
    }

    op hovered[self: noescape ptr[app], i: i64] return[bool] {
        return self.hover == i && i != 0;
    }

    op clicked[self: noescape ptr[app], i: i64] return[bool] {
        return self.pressed == i && i != 0;
    }

    // Gives a component's own element a place in the Tab order: call it every
    // frame the element shows, where it comes among the widgets. focused[i]
    // then says whether it has the focus, and a click on it focuses it.
    op add_focus[self: noescape ptr[app], i: i64] {
        focusable[self, i];
    }

    // move the focus as Tab / Shift+Tab do, in the last frame's order
    op focus_next[self: noescape ptr[app]] {
        move_focus[self, false];
    }

    op focus_prev[self: noescape ptr[app]] {
        move_focus[self, true];
    }

    // show the terminal cursor `col` cells into element `node` (what open or
    // label returned this frame)
    op set_caret[self: noescape ptr[app], node: i64, col: i64] {
        set self.cur_node = node;
        set self.cur_col  = col;
    }

    // show the terminal cursor where a custom element's paint puts it: *cell
    // is (y << 32) | x on the screen, or -1 for none, and is read after
    // painting, so cell must live until the next frame
    op set_caret_cell[self: noescape ptr[app], cell: noescape ptr[i64]] {
        @unsafe {
            set self.cur_cell = bitcast[cell, i64];
        };
    }

    // for components that read events themselves (session[] has them, events[]
    // counts them): whether event k is taken, and taking it
    op taken[self: noescape ptr[app], k: i64] return[bool] {
        return is_used[self, k];
    }

    op take_event[self: noescape ptr[app], k: i64] {
        set_used[self, k, true];
    }

    // a press of key `code` with exactly modifiers `mods` (input::MOD_*) this
    // frame that no widget took; it is taken now
    op key[self: noescape ptr[app], code: i64, mods: i64] return[bool] {
        return take_key[self, code, mods];
    }

    // this frame's events (term::session's accessors), for what widgets do not cover
    op events[self: noescape ptr[app]] return[i64] {
        expr sp = addr[self.sess];
        return sp.count;
    }

    op session[self: noescape ptr[app]] return[ptr[session::session]] {
        return addr[self.sess];
    }

    // ---- widgets ----

    // a button; true when clicked, or Enter / Space while focused
    op button[self: noescape ptr[app], i: i64, caption: str] return[bool] {
        return widget_button[self, i, caption];
    }

    // [x] caption: true when it toggled *v
    op checkbox[self: noescape ptr[app], i: i64, caption: str, v: noescape ptr[bool]] return[bool] {
        return widget_checkbox[self, i, caption, v];
    }

    // a one-line text field `width` cells wide (0: grow); true on Enter
    op input[self: noescape ptr[app], i: i64, tb: noescape ptr[textbox], width: i64] return[bool] {
        return widget_input[self, i, tb, width];
    }

    // input, showing `hint` dimmed while it is empty
    op input_hint[self: noescape ptr[app], i: i64, tb: noescape ptr[textbox], width: i64, hint: str] return[bool] {
        return widget_input_hint[self, i, tb, width, hint];
    }

    // items, `rows` tall (0: grow), one selected; true when Enter or a click
    // chooses lv.selected
    op list[self: noescape ptr[app], i: i64, items: slice[str], lv: noescape ptr[listview], rows: i64] return[bool] {
        return widget_list[self, i, items, lv, rows];
    }

    // tabs: *sel is the open one; true when it changed
    op tabs[self: noescape ptr[app], i: i64, labels: slice[str], sel: noescape ptr[i64]] return[bool] {
        return widget_tabs[self, i, labels, sel];
    }

    // a table of cells (row by row under headers), rows selected like a list;
    // `rows` tall (0: grow); true when Enter or a click chose lv.selected
    op table[
        self: noescape ptr[app],
        i: i64,
        headers: slice[str],
        cells: slice[str],
        lv: noescape ptr[listview],
        rows: i64,
    ] return[bool] {
        return widget_table[self, i, headers, cells, lv, rows];
    }

    // a multi-line text field `rows` tall (0: grow); true when the text changed
    op textarea[self: noescape ptr[app], i: i64, tb: noescape ptr[textbox], rows: i64] return[bool] {
        return widget_textarea[self, i, tb, rows];
    }

    // textarea, showing `hint` dimmed while it is empty
    op textarea_hint[
        self: noescape ptr[app],
        i: i64,
        tb: noescape ptr[textbox],
        rows: i64,
        hint: str,
    ] return[bool] {
        return widget_textarea_hint[self, i, tb, rows, hint];
    }

    // a chat prompt: a textarea where Enter submits (true, the text left for
    // you to take and clear) and Shift+Enter, Alt+Enter or Ctrl+J start a line
    op prompt[self: noescape ptr[app], i: i64, tb: noescape ptr[textbox], rows: i64, hint: str] return[bool] {
        return widget_prompt[self, i, tb, rows, hint];
    }

    // An element the program draws (layout's custom): focusable, so clicked[i],
    // focused[i], wheeled[i] and key[] drive it.
    op custom[
        self: noescape ptr[app],
        i: i64,
        s: layout::Style,
        state: i64,
        paint: func[i64, i64, i64, i64, i64, i64] return[void],
        measure: func[i64, i64] return[i64],
    ] return[i64] {
        if[i != 0] {
            focusable[self, i];
        };
        expr tp = addr[self.tree];
        return tp.custom[i, s, state, paint, measure];
    }

    // the wheel rows turned over element i (or something inside it) this
    // frame, down positive
    op wheeled[self: noescape ptr[app], i: i64] return[i64] {
        if[self.wheel_id != 0 && inside[self, i, self.wheel_id]] {
            return self.wheel;
        };
        return 0;
    }

    // an image cols x rows cells big (a real image where the terminal shows
    // them, half blocks elsewhere)
    op image[self: noescape ptr[app], img: noescape ptr[screen::image], cols: i64, rows: i64] {
        expr tp = addr[self.tree];
        tp.image[0, layout::style[].width[cols].height[rows], img];
    }

    // a bar filled to value / total
    op progress[self: noescape ptr[app], value: i64, total: i64] {
        expr tp     = addr[self.tree];
        mut pm: i64 = 0;
        if[total > 0] {
            set pm = value * 1000 / total;
        };
        tp.bar[0, layout::style[].grow_x[1].height[1].fg[self.theme.accent], pm];
    }

    // a spinning mark (animate it with a frame timeout)
    op spinner[self: noescape ptr[app]] {
        expr k  = (self.millis[] / 80) % 10;
        expr tp = addr[self.tree];
        tp.leaf_text[0, layout::style[].fg[self.theme.accent], SPIN[k]];
    }

    // Opens a scrolling container: its content keeps its height and moves
    // by *offset rows (the wheel over it, and Up / Down / PageUp / PageDown /
    // Home / End while focused, change it). Close it with close.
    op scroll_open[self: noescape ptr[app], i: i64, offset: noescape ptr[i64], s: layout::Style] return[i64] {
        return widget_scroll[self, i, offset, s];
    }
}

expr RULE: str            = "────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────";
expr SPIN: array[str, 10] = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];

// a new app; the terminal is taken over at once (modes: session::MOUSE, PASTE, FOCUS)
// a headless app of w x h cells: no terminal is opened and no descriptor is
// written; drive it with session inject_* ops and present[]/buffer[].
func app_headless_new[w: i64, h: i64] return[app] {
    mut a      = app_new[0];
    set a.sess = session::headless_new[w, h];
    set a.rend = render::renderer_new[w, h, 0];
    return a;
}

private func rect_of[a: noescape ptr[app], i: i64, f: i64] return[i64] {
    mut k: i64 = a.nhits - 1;
    limit[k >= 0][k -= 1] {
        expr h = a.hits.from[k * 40];
        if[word[h, 0] == i] {
            return word[h, 1 + f];
        };
    };
    return 0 - 1;
}

func app_new[modes: i64] return[app] {
    mut a = app[
        sess = session::session_new[],
        modes = modes,
        rend = render::renderer_new[80, 24, 0],
        tree = layout::tree_new[],
        theme = theme_default[],
        started = false,
        program_handle = 0,
        program_last_ms = clock::nanos[] / 1000000,
        in_frame = false,
        quitting = false,
        ctrl_c = true,
        frames = 0,
        t0 = clock::nanos[],
        hits = alloc[HIT_CAP * 5 * 8],
        hit_cap = HIT_CAP,
        nhits = 0,
        fprev = alloc[FOCUS_CAP * 8],
        cprev = FOCUS_CAP,
        nfprev = 0,
        fcur = alloc[FOCUS_CAP * 8],
        ccur = FOCUS_CAP,
        nfcur = 0,
        focus = 0,
        mouse_x = 0 - 1,
        mouse_y = 0 - 1,
        hover = 0,
        pressed = 0,
        wheel_id = 0,
        wheel = 0,
        pointer = mouse::state_new[],
        pointer_event = mouse::event_new[],
        mouse_dispatcher = event::dispatcher_new[],
        used = alloc[session::QUEUE_MAX],
        cur_node = 0 - 1,
        cur_col = 0,
        cur_cell = 0,
        scrolls = alloc[SCROLL_CAP * 16],
        scroll_cap = SCROLL_CAP,
        nscroll = 0,
        inbox = mailbox::Mailbox[program::Message][blk = 0],
        done = mailbox::Mailbox[Done][blk = 0],
        workers = [
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
            thread::idle[],
        ],
        busy = 0,
    ];
    return a;
}

// ---- frames -----------------------------------------------------------------------------------------------

func next_frame[a: noescape ptr[app], timeout_ms: i64] return[bool] {
    @unsafe {
        expr sp = addr[a.sess];
        expr rp = addr[a.rend];
        if[!a.started] {
            set a.started = true;
            sp.enter[a.modes];
            rp.resize[sp.width[], sp.height[]];
            rp.set_level[sp.color_level[]];
            rp.set_sync[sp.has_sync[]];
            // real images: Kitty graphics, else sixel
            if[sp.has_images[]] {
                rp.set_images[true];
            } elif[sp.has_sixel[]] {
                rp.set_sixel[sp.cell_width[], sp.cell_height[]];
            };
        };
        if[a.in_frame] {
            end_frame[a];
            set a.in_frame = false;
        };
        if[a.quitting] {
            return false;
        };
        // input
        mut wait = timeout_ms;
        if[a.frames == 0] {
            set wait = 0;
        };
        if[a.program_handle != 0] {
            expr pp = bitcast[a.program_handle, ptr[program::Program]];
            drain_program[a, pp];
        };
        expr n = sp.poll[wait];
        collect_mail[a];
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            set_used[a, i, false];
        };
        set a.pressed  = 0;
        set a.wheel_id = 0;
        set a.wheel    = 0;
        set i          = 0;
        limit[i < n][i += 1] {
            expr kind = sp.kind[i];
            if[kind == session::KIND_RESIZE] {
                rp.resize[sp.width[], sp.height[]];
                set_used[a, i, true];
            } elif[kind == input::KIND_MOUSE] {
                set a.mouse_x  = sp.x[i];
                set a.mouse_y  = sp.y[i];
                expr act       = sp.action[i];
                mut wheel: i64 = 0;
                if[act == input::MOUSE_SCROLL] {
                    if[sp.code[i] == 1] {
                        set wheel = 1;
                    } else {
                        set wheel = 0 - 1;
                    };
                };
                mut me = mouse::process[
                    addr[a.pointer],
                    addr[a.tree],
                    act,
                    sp.code[i],
                    sp.x[i],
                    sp.y[i],
                    sp.mods[i],
                    wheel,
                    clock::nanos[] / 1000000,
                ];
                set a.pointer_event = me;
                if[act == input::MOUSE_DOWN && sp.code[i] == 0 && is_focusable[a, me.target]] {
                    set a.focus = me.target;
                } elif[act == input::MOUSE_UP && me.click_count > 0] {
                    // Widgets fire on release, not press: dragging off a
                    // control no longer accidentally activates it.
                    set a.pressed = me.target;
                } elif[act == input::MOUSE_SCROLL] {
                    set a.wheel_id = me.target;
                    set a.wheel += wheel;
                };
                mouse::dispatch_events[addr[a.mouse_dispatcher], addr[a.pointer_event]];
                set_used[a, i, true];
            } elif[kind == input::KIND_KEY && sp.action[i] != input::KEY_RELEASE] {
                expr code = sp.code[i];
                expr mods = sp.mods[i] & (input::MOD_SHIFT | input::MOD_ALT | input::MOD_CTRL | input::MOD_SUPER);
                if[code == 99 && mods == input::MOD_CTRL && a.ctrl_c] {
                    set a.quitting = true;
                    set_used[a, i, true];
                } elif[code == input::KEY_TAB && (mods == 0 || mods == input::MOD_SHIFT)] {
                    move_focus[a, mods == input::MOD_SHIFT];
                    set_used[a, i, true];
                };
            } elif[kind != input::KIND_KEY && kind != input::KIND_PASTE] {
                set_used[a, i, true];
            };
        };
        set a.hover = hit[a, a.mouse_x, a.mouse_y];
        if[a.program_handle != 0] {
            pump_program_events[a];
        };
        if[a.quitting] {
            return false;
        };
        // a new frame
        expr tp = addr[a.tree];
        tp.begin[sp.width[], sp.height[]];
        set a.nfcur    = 0;
        set a.cur_node = 0 - 1;
        set a.cur_cell = 0;
        set a.nscroll  = 0;
        set a.in_frame = true;
        set a.frames += 1;
        return true;
    };
}

/*
 * Drain messages and execute the commands they return (background ones on
 * their own threads). A bounded number protects the UI frame from a command
 * that endlessly emits another command; any remainder is drained before the
 * next terminal poll.
 */
private func drain_program[a: noescape ptr[app], p: noescape ptr[program::Program]] return[i64] {
    mut steps: i64 = 0;
    limit[steps < PROGRAM_DRAIN_MAX && p.pending[] > 0] {
        expr cmd = p.step[];
        if[cmd.enabled] { run_command[a, p, cmd]; };
        set steps += 1;
    };
    return steps;
}

// Run a command: a background one on a free worker thread, anything else (and
// a background one when no worker or thread can be had) here.
private func run_command[a: noescape ptr[app], p: noescape ptr[program::Program], cmd: program::Command] {
    if[cmd.in_background && start_worker[a, cmd]] {
        return;
    };
    p.dispatch[cmd];
}

private func start_worker[a: noescape ptr[app], cmd: program::Command] return[bool] {
    mut slot: i64 = 0;
    limit[slot < WORKERS_MAX && (a.busy & (1 << slot)) != 0][slot += 1] {};
    if[slot >= WORKERS_MAX] {
        return false;
    };
    if[a.done.blk == 0] {
        match mailbox::new[Done][WORKERS_MAX] {
            Ok[box] => {
                set a.done = box;
                expr sp    = addr[a.sess];
                sp.watch[box.fd[]];
            },
            Err[e] => { return false; },
        };
    };
    expr box     = a.done;
    expr f       = cmd.background_fn;
    expr context = cmd.context;
    expr t = thread::spawn[closure[value[box], move[f], value[context], value[slot]][] {
        box.post[Done[msg = f[context], slot = slot]];
    }];
    if[!thread::started[t]] {
        return false;
    };
    set a.workers[slot] = t;
    set a.busy          = a.busy | (1 << slot);
    return true;
}

// Move finished commands' results, and posted messages when a program is
// attached, into the program's queue.
private func collect_mail[a: noescape ptr[app]] {
    @unsafe {
        mut pp: i64 = a.program_handle;
        if[a.done.blk != 0] {
            mut got: Done;
            limit[a.done.take[addr[got]]] {
                thread::join[a.workers[got.slot]];
                set a.busy = a.busy & ~(1 << got.slot);
                if[pp != 0 && got.msg.kind != program::MSG_NONE] {
                    expr p = bitcast[pp, ptr[program::Program]];
                    if[!p.send[got.msg]] {
                        drain_program[a, p];
                        p.send[got.msg];
                    };
                };
            };
        };
        if[pp != 0 && a.inbox.blk != 0] {
            expr p = bitcast[pp, ptr[program::Program]];
            mut m: program::Message;
            limit[a.inbox.take[addr[m]]] {
                if[!p.send[m]] {
                    drain_program[a, p];
                    p.send[m];
                };
            };
        };
    };
}

// Translate one already-polled term::session queue into Program messages.
// Paste/focus text is a borrowed view of session storage; drain before poll[]
// is called again so those bytes remain alive throughout update handling.
private func pump_program_events[a: noescape ptr[app]] {
    @unsafe {
        expr pp    = bitcast[a.program_handle, ptr[program::Program]];
        expr sp    = addr[a.sess];
        mut i: i64 = 0;
        limit[i < sp.count][i += 1] {
            expr kind = sp.kind[i];
            if[kind == session::KIND_RESIZE] {
                pp.send[program::resize[sp.width[], sp.height[]]];
            } elif[kind == input::KIND_KEY] {
                pp.send[program::key_event[sp.code[i], sp.mods[i], sp.action[i], sp.base_code[i]]];
            } elif[kind == input::KIND_MOUSE] {
                pp.send[program::mouse_event[sp.action[i], sp.x[i], sp.y[i], sp.mods[i]]];
            } elif[kind == input::KIND_PASTE] {
                pp.send[program::paste[sp.text_of[i]]];
            } elif[kind == input::KIND_FOCUS] {
                pp.send[program::focus_event[sp.action[i] == 1, sp.text_of[i]]];
            };
        };
        if[a.quitting] { pp.send[program::quit[]]; };
        expr now  = clock::nanos[] / 1000000;
        mut delta = now - a.program_last_ms;
        if[delta < 0] { set delta = 0; };
        set a.program_last_ms = now;
        pp.send[program::tick[delta]];
        drain_program[a, pp];
    };
}

func end_frame[a: noescape ptr[app]] {
    @unsafe {
        expr tp = addr[a.tree];
        expr rp = addr[a.rend];
        tp.end[];
        // offsets back, as layout clamped them
        mut k: i64 = 0;
        limit[k < a.nscroll][k += 1] {
            expr at                             = word[a.scrolls, k * 2];
            expr node                           = word[a.scrolls, k * 2 + 1];
            set deref[bitcast[at, rawptr], i64] = tp.get[node, layout::N_SCROLL];
        };
        // the hit rectangles of what is on screen, in painting order: the
        // flow, then each floating layer
        set a.nhits = 0;
        mut n: i64  = 0;
        limit[n < tp.count][n += 1] {
            if[tp.get[n, layout::N_LAYER] == 0] {
                add_hit[a, tp, n];
            };
        };
        mut f = tp.next_float[0];
        limit[f >= 0] {
            expr layer = tp.get[f, layout::N_LAYER];
            set n      = f;
            limit[n < tp.count][n += 1] {
                if[tp.get[n, layout::N_LAYER] == layer] {
                    add_hit[a, tp, n];
                };
            };
            set f = tp.next_float[layer];
        };
        // this frame's focus order is the next one's
        expr fp      = a.fprev;
        set a.fprev  = a.fcur;
        set a.fcur   = fp;
        expr room    = a.cprev;
        set a.cprev  = a.ccur;
        set a.ccur   = room;
        set a.nfprev = a.nfcur;
        if[!is_focusable[a, a.focus]] {
            set a.focus = 0;
        };
        // draw
        expr np = rp.next[];
        tp.paint[np];
        if[a.program_handle != 0] {
            expr pp = bitcast[a.program_handle, ptr[program::Program]];
            pp.draw[np];
        };
        mut cell: i64 = 0 - 1;
        if[a.cur_cell != 0] {
            set cell = deref[bitcast[a.cur_cell, rawptr], i64];
        };
        if[cell >= 0] {
            rp.set_cursor[true, cell & 4294967295, cell >> 32, render::CURSOR_LINE, false];
        } elif[a.cur_node >= 0] {
            expr cn = a.cur_node;
            expr cx = tp.x[cn] + layout::lead_x[tp, cn] + a.cur_col;
            rp.set_cursor[true, cx, tp.y[cn] + layout::lead_y[tp, cn], render::CURSOR_LINE, false];
        } else {
            rp.set_cursor[false, 0, 0, render::CURSOR_DEFAULT, false];
        };
        expr sp = addr[a.sess];
        if[rp.frame[] > 0 && !sp.headless_mode[]] {
            rp.write_to[1];
        };
    };
}

private func add_hit[a: noescape ptr[app], tp: noescape ptr[layout::tree], n: i64] {
    expr i = tp.get[n, layout::N_ID];
    if[i != 0] {
        if[a.nhits >= a.hit_cap] {
            expr more     = next_cap[a.hit_cap, a.nhits + 1];
            set a.hits    = grow[a.hits, a.nhits * 40, more * 40];
            set a.hit_cap = more;
        };
        expr h = a.hits.from[a.nhits * 40];
        put[h, 0, i];
        put[h, 1, tp.x[n]];
        put[h, 2, tp.y[n]];
        put[h, 3, tp.w[n]];
        put[h, 4, tp.h[n]];
        set a.nhits += 1;
    };
}

private func set_used[a: noescape ptr[app], i: i64, v: bool] {
    put_byte[a.used, i, v as i64];
}

private func is_used[a: noescape ptr[app], i: i64] return[bool] {
    return byte_at[a.used, i] != 0;
}

// the topmost element with an id at (x, y) on the screen, or 0
private func hit[a: noescape ptr[app], x: i64, y: i64] return[i64] {
    mut k = a.nhits - 1;
    limit[k >= 0][k -= 1] {
        expr h = a.hits.from[k * 40];
        if[x >= word[h, 1] && y >= word[h, 2] && x < word[h, 1] + word[h, 3] && y < word[h, 2] + word[h, 4]] {
            return word[h, 0];
        };
    };
    return 0;
}

private func is_focusable[a: noescape ptr[app], i: i64] return[bool] {
    if[i == 0] {
        return false;
    };
    mut k: i64 = 0;
    limit[k < a.nfprev][k += 1] {
        if[word[a.fprev, k] == i] {
            return true;
        };
    };
    return false;
}

private func move_focus[a: noescape ptr[app], back: bool] {
    expr n = a.nfprev;
    if[n == 0] {
        return;
    };
    mut at: i64 = 0 - 1;
    mut k: i64  = 0;
    limit[k < n][k += 1] {
        if[word[a.fprev, k] == a.focus] {
            set at = k;
        };
    };
    if[back] {
        if[at <= 0] {
            set at = n - 1;
        } else {
            set at -= 1;
        };
    } else {
        set at = (at + 1) % n;
    };
    set a.focus = word[a.fprev, at];
}

// i takes part in focus order this frame
private func focusable[a: noescape ptr[app], i: i64] {
    if[a.nfcur >= a.ccur] {
        expr more  = next_cap[a.ccur, a.nfcur + 1];
        set a.fcur = grow[a.fcur, a.nfcur * 8, more * 8];
        set a.ccur = more;
    };
    put[a.fcur, a.nfcur, i];
    set a.nfcur += 1;
    // the first focusable widget takes focus when nothing has it
    if[a.focus == 0 && a.nfprev == 0 && a.nfcur == 1] {
        set a.focus = i;
    };
}

func take_key[a: noescape ptr[app], code: i64, mods: i64] return[bool] {
    expr sp    = addr[a.sess];
    mut i: i64 = 0;
    limit[i < sp.count][i += 1] {
        if[!is_used[a, i] && sp.kind[i] == input::KIND_KEY && sp.action[i] != input::KEY_RELEASE && sp.code[i] == code && (sp.mods[i] & 15) == mods] {
            set_used[a, i, true];
            return true;
        };
    };
    return false;
}

// ---- widgets ----------------------------------------------------------------------------------------------

private func tree_of[a: noescape ptr[app]] return[ptr[layout::tree]] {
    return addr[a.tree];
}

func widget_button[a: noescape ptr[app], i: i64, caption: str] return[bool] {
    focusable[a, i];
    mut fired = a.clicked[i];
    if[a.focused[i] && (take_key[a, input::KEY_ENTER, 0] || take_key[a, 32, 0])] {
        set fired = true;
    };
    mut s = layout::style[].pad_x[1];
    if[a.focused[i]] {
        set s = s.bg[a.theme.accent].fg[screen::default_bg[]].bold[];
    } elif[a.hovered[i]] {
        set s = s.reverse[];
    } else {
        set s = s.reverse[].dim[];
    };
    expr tp = tree_of[a];
    tp.leaf_text[i, s, caption];
    return fired;
}

func widget_checkbox[a: noescape ptr[app], i: i64, caption: str, v: noescape ptr[bool]] return[bool] {
    focusable[a, i];
    mut toggled = a.clicked[i];
    if[a.focused[i] && (take_key[a, input::KEY_ENTER, 0] || take_key[a, 32, 0])] {
        set toggled = true;
    };
    if[toggled] {
        set deref[v] = !deref[v];
    };
    expr tp = tree_of[a];
    mut s   = layout::style[];
    if[a.focused[i]] {
        set s = s.fg[a.theme.accent].bold[];
    };
    tp.open[i, layout::style[].row[]];
    if[deref[v]] {
        tp.leaf_text[0, s, "[x] "];
    } else {
        tp.leaf_text[0, s, "[ ] "];
    };
    tp.leaf_text[0, s, caption];
    tp.close[];
    return toggled;
}

// the byte offset of the character before / after `at` in s
private func prev_char[s: str, at: i64] return[i64] {
    mut k = at - 1;
    limit[k > 0 && ((s[k] as i64) & 192) == 128][k -= 1] {
    };
    return max[k, 0];
}

private func next_char[s: str, at: i64] return[i64] {
    if[at >= (s.len as i64)] {
        return at;
    };
    return min[at + text::utf8_len[s[at] as i64], s.len as i64];
}

// The focused text widget's keys and pastes, applied to tb. Multi-line:
// Enter is a newline and Up / Down move between lines; else Enter submits.
// True when it was submitted.
func edit_keys[a: noescape ptr[app], tb: noescape ptr[textbox], multi: bool] return[bool] {
    return edit_text[a, tb, multi, !multi];
}

// edit_keys for a chat prompt: several lines, Enter submits, and Shift+Enter,
// Alt+Enter or Ctrl+J start a line. Shift+Enter is told from Enter only by
// terminals with the Kitty keyboard protocol; the other two work anywhere.
func edit_prompt[a: noescape ptr[app], tb: noescape ptr[textbox]] return[bool] {
    return edit_text[a, tb, true, true];
}

private func edit_text[
    a: noescape ptr[app],
    tb: noescape ptr[textbox],
    multi: bool,
    enter_submits: bool,
] return[bool] {
    mut submitted = false;
    expr sp       = addr[a.sess];
    mut k: i64    = 0;
    limit[k < sp.count][k += 1] {
        if[is_used[a, k]] {
            continue;
        };
        expr kind = sp.kind[k];
        if[kind == input::KIND_PASTE] {
            tb.insert[sp.text_of[k]];
            set_used[a, k, true];
            continue;
        };
        if[kind != input::KIND_KEY || sp.action[k] == input::KEY_RELEASE] {
            continue;
        };
        expr code = sp.code[k];
        expr mods = sp.mods[k] & 15;
        expr s    = tb.text[];
        expr cur  = tb.cursor;
        mut took  = true;
        if[(sp.flags[k] & input::FLAG_KEY_TYPED) != 0 && (mods & (input::MOD_CTRL | input::MOD_ALT)) == 0 && sp.text_of[k].len > 0] {
            tb.insert[sp.text_of[k]];
        } elif[code == input::KEY_BACKSPACE] {
            if[cur > 0] {
                expr p = prev_char[s, cur];
                tb.remove[p, cur - p];
            };
        } elif[code == input::KEY_DELETE] {
            if[cur < tb.len] {
                tb.remove[cur, next_char[s, cur] - cur];
            };
        } elif[code == input::KEY_LEFT] {
            set tb.cursor = prev_char[s, cur];
        } elif[code == input::KEY_RIGHT] {
            set tb.cursor = next_char[s, cur];
        } elif[code == input::KEY_HOME || (code == 97 && mods == input::MOD_CTRL)] {
            set tb.cursor = line_start[s, cur, multi];
        } elif[code == input::KEY_END || (code == 101 && mods == input::MOD_CTRL)] {
            set tb.cursor = line_stop[s, cur, multi];
        } elif[code == 117 && mods == input::MOD_CTRL] {
            expr ls = line_start[s, cur, multi];
            tb.remove[ls, cur - ls];
        } elif[multi && code == input::KEY_UP] {
            set tb.cursor = vertical[s, cur, false];
        } elif[multi && code == input::KEY_DOWN] {
            set tb.cursor = vertical[s, cur, true];
        } elif[multi && enter_submits && code == 106 && mods == input::MOD_CTRL] {
            tb.insert["\n"];
        } elif[code == input::KEY_ENTER && multi && (!enter_submits || (mods & (input::MOD_SHIFT | input::MOD_ALT)) != 0)] {
            tb.insert["\n"];
        } elif[code == input::KEY_ENTER] {
            set submitted = true;
        } else {
            set took = false;
        };
        if[took] {
            set_used[a, k, true];
        };
    };
    return submitted;
}

// the start / end of the line around byte `at` (the whole text when single-line)
private func line_start[s: str, at: i64, multi: bool] return[i64] {
    if[!multi] {
        return 0;
    };
    mut k = at;
    limit[k > 0 && s[k - 1] != 10][k -= 1] {
    };
    return k;
}

private func line_stop[s: str, at: i64, multi: bool] return[i64] {
    expr n = s.len as i64;
    if[!multi] {
        return n;
    };
    mut k = at;
    limit[k < n && s[k] != 10][k += 1] {
    };
    return k;
}

// the byte offset in the line above / below that is nearest the same column
private func vertical[s: str, at: i64, down: bool] return[i64] {
    expr n          = s.len as i64;
    expr start      = line_start[s, at, true];
    expr col        = text::width[s[(start as u64) until (at as u64)]];
    mut target: i64 = 0;
    if[down] {
        expr stop = line_stop[s, at, true];
        if[stop >= n] {
            return n;
        };
        set target = stop + 1;
    } else {
        if[start == 0] {
            return 0;
        };
        set target = line_start[s, start - 1, true];
    };
    // walk the target line to the column
    expr end   = line_stop[s, target, true];
    mut k      = target;
    mut c: i64 = 0;
    limit[k < end] {
        expr nx = next_char[s, k];
        expr cw = text::width[s[(k as u64) until (nx as u64)]];
        if[c + cw > col] {
            break;
        };
        set c += cw;
        set k = nx;
    };
    return k;
}

func widget_input[a: noescape ptr[app], i: i64, tb: noescape ptr[textbox], width: i64] return[bool] {
    return widget_input_hint[a, i, tb, width, ""];
}

func widget_input_hint[
    a: noescape ptr[app],
    i: i64,
    tb: noescape ptr[textbox],
    width: i64,
    hint: str,
] return[bool] {
    focusable[a, i];
    mut submitted = false;
    if[a.focused[i]] {
        set submitted = edit_keys[a, tb, false];
    };
    // what shows: the end of the text when it is wider than the field
    expr tp = tree_of[a];
    mut s   = layout::style[].pad_x[1].bg[screen::indexed[236]];
    if[width > 0] {
        set s = s.width[width];
    } else {
        set s = s.grow_x[1];
    };
    if[a.focused[i]] {
        set s = s.bg[screen::indexed[238]];
    };
    expr all    = tb.text[];
    expr before = text::width[all[0 until (tb.cursor as u64)]];
    mut room    = width - 3;
    if[width <= 0] {
        set room = max[tp.width - 4, 1];
    };
    mut start: i64 = 0;
    if[before > room] {
        // drop characters from the front until the cursor fits
        mut cut = before - room;
        limit[cut > 0 && start < tb.len] {
            expr nx = next_char[all, start];
            set cut -= text::width[all[(start as u64) until (nx as u64)]];
            set start = nx;
        };
    };
    mut n: i64 = 0;
    if[tb.len == 0 && hint.len > 0] {
        set n = tp.leaf_text[i, s.dim[], hint];
    } else {
        set n = tp.leaf_text[i, s, all[(start as u64) until (tb.len as u64)]];
    };
    if[a.focused[i]] {
        set a.cur_node = n;
        set a.cur_col  = text::width[all[(start as u64) until (tb.cursor as u64)]];
    };
    return submitted;
}

// The width element `i` had on screen last frame, or 0.
private func last_width[a: noescape ptr[app], i: i64] return[i64] {
    mut k: i64 = 0;
    limit[k < a.nhits][k += 1] {
        expr h = a.hits.from[k * 40];
        if[word[h, 0] == i] {
            return word[h, 3];
        };
    };
    return 0;
}

// The height element `i` had on screen last frame, or 0.
private func last_height[a: noescape ptr[app], i: i64] return[i64] {
    mut k: i64 = 0;
    limit[k < a.nhits][k += 1] {
        expr h = a.hits.from[k * 40];
        if[word[h, 0] == i] {
            return word[h, 4];
        };
    };
    return 0;
}

// Moves lv's selection for the keys, wheel and clicks aimed at the rows of
// widget i (`visible` rows show); keeps it in view. True when Enter or a
// click chose a row.
func select_rows[a: noescape ptr[app], i: i64, lv: noescape ptr[listview], count: i64, visible: i64] return[bool] {
    mut chosen = false;
    mut sel    = lv.selected;
    expr page  = max[visible, 1];
    if[a.focused[i]] {
        limit[take_key[a, input::KEY_UP, 0] || take_key[a, 107, 0]] { set sel -= 1; };
        limit[take_key[a, input::KEY_DOWN, 0] || take_key[a, 106, 0]] { set sel += 1; };
        limit[take_key[a, input::KEY_PAGE_UP, 0]] { set sel -= page; };
        limit[take_key[a, input::KEY_PAGE_DOWN, 0]] { set sel += page; };
        if[take_key[a, input::KEY_HOME, 0]] { set sel = 0; };
        if[take_key[a, input::KEY_END, 0]] { set sel = count - 1; };
        if[take_key[a, input::KEY_ENTER, 0]] { set chosen = true; };
    };
    if[a.wheel_id != 0 && (a.wheel_id == i || is_row_of[i, a.wheel_id, count])] {
        set sel += a.wheel;
    };
    // a click on a row
    mut r: i64 = 0;
    limit[r < count][r += 1] {
        if[a.pressed == idx_of[i, r]] {
            set sel     = r;
            set chosen  = true;
            set a.focus = i;
        };
    };
    set sel         = max[0, min[sel, count - 1]];
    set lv.selected = sel;
    if[sel < lv.top] {
        set lv.top = sel;
    };
    if[sel >= lv.top + page] {
        set lv.top = sel - page + 1;
    };
    set lv.top = max[0, min[lv.top, max[count - page, 0]]];
    return chosen;
}

// a row's look: the selection stands out, more when the widget has focus
private func row_style[a: noescape ptr[app], i: i64, selected: bool] return[layout::Style] {
    mut rs = layout::style[].grow_x[1].pad_x[1];
    if[selected && a.focused[i]] {
        set rs = rs.bg[a.theme.accent].fg[screen::default_bg[]].bold[];
    } elif[selected] {
        set rs = rs.reverse[];
    };
    return rs;
}

func widget_list[a: noescape ptr[app], i: i64, items: slice[str], lv: noescape ptr[listview], rows: i64] return[bool] {
    focusable[a, i];
    expr count  = items.len as i64;
    mut visible = rows;
    if[visible <= 0] {
        set visible = max[last_height[a, i], 1];
    };
    expr chosen = select_rows[a, i, lv, count, visible];
    expr sel    = lv.selected;
    mut r: i64  = 0;
    expr tp     = tree_of[a];
    mut s       = layout::style[].column[].grow_x[1].clip[];
    if[rows > 0] {
        set s = s.height[rows];
    } else {
        set s = s.grow_y[1];
    };
    tp.open[i, s];
    set r = lv.top;
    limit[r < count && r < lv.top + visible][r += 1] {
        tp.leaf_text[idx_of[i, r], row_style[a, i, r == sel], items[r]];
    };
    tp.close[];
    return chosen;
}

// a list row's id
private func idx_of[list: i64, r: i64] return[i64] {
    expr h = (list ^^ (r + 7)) *% 1099511628211;
    if[h == 0] {
        return 1;
    };
    return h;
}

private func is_row_of[list: i64, h: i64, count: i64] return[bool] {
    mut r: i64 = 0;
    limit[r < count][r += 1] {
        if[idx_of[list, r] == h] {
            return true;
        };
    };
    return false;
}

func widget_scroll[a: noescape ptr[app], i: i64, offset: noescape ptr[i64], s: layout::Style] return[i64] {
    @unsafe {
        focusable[a, i];
        mut off = deref[offset];
        if[a.wheel_id != 0 && inside[a, i, a.wheel_id]] {
            set off += a.wheel * 3;
        };
        if[a.focused[i]] {
            limit[take_key[a, input::KEY_UP, 0]] { set off -= 1; };
            limit[take_key[a, input::KEY_DOWN, 0]] { set off += 1; };
            limit[take_key[a, input::KEY_PAGE_UP, 0]] { set off -= 10; };
            limit[take_key[a, input::KEY_PAGE_DOWN, 0]] { set off += 10; };
            if[take_key[a, input::KEY_HOME, 0]] { set off = 0; };
            if[take_key[a, input::KEY_END, 0]] { set off = 1000000000; };
        };
        set deref[offset] = max[off, 0];
        expr tp           = tree_of[a];
        expr n            = tp.open[i, s];
        tp.scroll[n, deref[offset]];
        if[n >= 0] {
            if[a.nscroll >= a.scroll_cap] {
                expr more        = next_cap[a.scroll_cap, a.nscroll + 1];
                set a.scrolls    = grow[a.scrolls, a.nscroll * 16, more * 16];
                set a.scroll_cap = more;
            };
            put[a.scrolls, a.nscroll * 2, bitcast[offset, i64]];
            put[a.scrolls, a.nscroll * 2 + 1, n];
            set a.nscroll += 1;
        };
        return n;
    };
}

// whether the element with id `inner` lies within the one with id `outer` on screen
private func inside[a: noescape ptr[app], outer: i64, inner: i64] return[bool] {
    if[outer == inner] {
        return true;
    };
    mut ox: i64 = 0 - 1;
    mut k: i64  = 0;
    limit[k < a.nhits][k += 1] {
        if[word[a.hits.from[k * 40], 0] == outer] {
            set ox = k;
        };
    };
    if[ox < 0] {
        return false;
    };
    expr o = a.hits.from[ox * 40];
    set k  = 0;
    limit[k < a.nhits][k += 1] {
        expr h = a.hits.from[k * 40];
        if[word[h, 0] == inner && word[h, 1] >= word[o, 1] && word[h, 2] >= word[o, 2] && word[h, 1] < word[o, 1] + word[o, 3] && word[h, 2] < word[o, 2] + word[o, 4]] {
            return true;
        };
    };
    return false;
}

// Tabs: one label per tab, *sel the open one; Left / Right while focused,
// or a click. True when it changed.
func widget_tabs[a: noescape ptr[app], i: i64, labels: slice[str], sel: noescape ptr[i64]] return[bool] {
    focusable[a, i];
    expr count = labels.len as i64;
    mut k      = deref[sel];
    if[a.focused[i]] {
        limit[take_key[a, input::KEY_LEFT, 0]] { set k -= 1; };
        limit[take_key[a, input::KEY_RIGHT, 0]] { set k += 1; };
    };
    mut r: i64 = 0;
    limit[r < count][r += 1] {
        if[a.pressed == idx_of[i, r]] {
            set k       = r;
            set a.focus = i;
        };
    };
    set k          = max[0, min[k, count - 1]];
    expr changed   = k != deref[sel];
    set deref[sel] = k;
    expr tp        = tree_of[a];
    tp.open[i, layout::style[].row[].gap[1]];
    set r = 0;
    limit[r < count][r += 1] {
        mut ts = layout::style[].pad_x[1];
        if[r == k && a.focused[i]] {
            set ts = ts.bg[a.theme.accent].fg[screen::default_bg[]].bold[];
        } elif[r == k] {
            set ts = ts.bold[].underline[];
        } else {
            set ts = ts.dim[];
        };
        tp.leaf_text[idx_of[i, r], ts, labels[r]];
    };
    tp.close[];
    return changed;
}

// A table: `headers`, then the cells row by row (cells.len / headers.len
// rows); columns as wide as their widest cell; rows select like a list.
func widget_table[
    a: noescape ptr[app],
    i: i64,
    headers: slice[str],
    cells: slice[str],
    lv: noescape ptr[listview],
    rows: i64,
] return[bool] {
    focusable[a, i];
    expr cols   = max[headers.len as i64, 1];
    expr count  = (cells.len as i64) / cols;
    mut visible = rows;
    if[visible <= 0] {
        set visible = max[last_height[a, i] - 1, 1];
    };
    expr chosen = select_rows[a, i, lv, count, visible];
    expr sel    = lv.selected;
    // column widths
    mut widths: array[i64, 32];
    mut c: i64 = 0;
    limit[c < cols && c < 32][c += 1] {
        set widths[c] = text::width[headers[c]];
        mut r: i64    = 0;
        limit[r < count][r += 1] {
            set widths[c] = max[widths[c], text::width[cells[r * cols + c]]];
        };
    };
    // too wide for where it was last frame: the widest column gives way
    expr room = last_width[a, i] - 2 - 2 * (min[cols, 32] - 1);
    if[room > 0] {
        mut total: i64 = 0;
        set c          = 0;
        limit[c < cols && c < 32][c += 1] {
            set total += widths[c];
        };
        limit[total > room] {
            mut widest: i64 = 0;
            set c           = 1;
            limit[c < cols && c < 32][c += 1] {
                if[widths[c] > widths[widest]] {
                    set widest = c;
                };
            };
            if[widths[widest] <= 1] {
                break;
            };
            set widths[widest] -= 1;
            set total -= 1;
        };
    };
    expr tp = tree_of[a];
    mut s   = layout::style[].column[].grow_x[1].clip[];
    if[rows > 0] {
        set s = s.height[rows + 1];
    } else {
        set s = s.grow_y[1];
    };
    tp.open[i, s];
    tp.open[0, layout::style[].row[].grow_x[1].pad_x[1].gap[2]];
    set c = 0;
    limit[c < cols && c < 32][c += 1] {
        tp.leaf_text[0, layout::style[].width[widths[c]].bold[].underline[], headers[c]];
    };
    tp.close[];
    mut r = lv.top;
    limit[r < count && r < lv.top + visible][r += 1] {
        tp.open[idx_of[i, r], row_style[a, i, r == sel].row[].gap[2]];
        set c = 0;
        limit[c < cols && c < 32][c += 1] {
            tp.leaf_text[0, layout::style[].width[widths[c]], cells[r * cols + c]];
        };
        tp.close[];
    };
    tp.close[];
    return chosen;
}

// A multi-line text field, `rows` tall (0: grow): Enter makes a new line,
// arrows move, the view follows the cursor. True when the text changed.
func widget_textarea[a: noescape ptr[app], i: i64, tb: noescape ptr[textbox], rows: i64] return[bool] {
    return widget_textarea_hint[a, i, tb, rows, ""];
}

func widget_textarea_hint[
    a: noescape ptr[app],
    i: i64,
    tb: noescape ptr[textbox],
    rows: i64,
    hint: str,
] return[bool] {
    focusable[a, i];
    expr before_len = tb.len;
    if[a.focused[i]] {
        edit_keys[a, tb, true];
    };
    draw_textarea[a, i, tb, rows, hint];
    return tb.len != before_len;
}

func widget_prompt[
    a: noescape ptr[app],
    i: i64,
    tb: noescape ptr[textbox],
    rows: i64,
    hint: str,
] return[bool] {
    focusable[a, i];
    mut submitted = false;
    if[a.focused[i]] {
        set submitted = edit_prompt[a, tb];
    };
    draw_textarea[a, i, tb, rows, hint];
    return submitted;
}

private func draw_textarea[
    a: noescape ptr[app],
    i: i64,
    tb: noescape ptr[textbox],
    rows: i64,
    hint: str,
] {
    expr all = tb.text[];
    expr n   = all.len as i64;
    // the cursor's line and column
    mut line: i64 = 0;
    mut k: i64    = 0;
    limit[k < tb.cursor][k += 1] {
        if[all[k] == 10] {
            set line += 1;
        };
    };
    expr col    = text::width[all[(line_start[all, tb.cursor, true] as u64) until (tb.cursor as u64)]];
    mut visible = rows;
    if[visible <= 0] {
        set visible = max[last_height[a, i], 1];
    };
    if[line < tb.top] {
        set tb.top = line;
    };
    if[line >= tb.top + visible] {
        set tb.top = line - visible + 1;
    };
    // no empty rows below the text while lines are hidden above it
    mut lines: i64 = 1;
    set k          = 0;
    limit[k < n][k += 1] {
        if[all[k] == 10] {
            set lines += 1;
        };
    };
    set tb.top = max[0, min[tb.top, lines - visible]];
    expr tp    = tree_of[a];
    mut s      = layout::style[].column[].grow_x[1].clip[].pad_x[1].bg[screen::indexed[236]];
    if[a.focused[i]] {
        set s = s.bg[screen::indexed[238]];
    };
    if[rows > 0] {
        set s = s.height[rows];
    } else {
        set s = s.grow_y[1];
    };
    tp.open[i, s];
    // the lines from the first visible one
    mut at: i64 = 0;
    mut l: i64  = 0;
    limit[l < tb.top && at < n] {
        if[all[at] == 10] {
            set l += 1;
        };
        set at += 1;
    };
    mut shown: i64 = 0;
    if[n == 0 && hint.len > 0] {
        expr ln = tp.leaf_text[0, layout::style[].grow_x[1].dim[], hint];
        if[a.focused[i]] {
            set a.cur_node = ln;
            set a.cur_col  = 0;
        };
        set shown = visible;
    };
    limit[shown < visible][shown += 1] {
        expr e  = line_stop[all, at, true];
        expr ln = tp.leaf_text[0, layout::style[].grow_x[1], all[(at as u64) until (e as u64)]];
        if[a.focused[i] && tb.top + shown == line] {
            set a.cur_node = ln;
            set a.cur_col  = col;
        };
        if[e >= n] {
            break;
        };
        set at = e + 1;
    };
    tp.close[];
}
