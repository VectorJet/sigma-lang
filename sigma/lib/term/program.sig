/*
 * term/program — Elm / Bubble Tea-style model → update → view application core.
 *
 * The application owns its model. `init` produces an optional command,
 * `update` consumes one queued Message and returns an optional command, and
 * `view` paints the current model into a caller-owned screen buffer.
 *
 * Commands are explicit effects: the host decides where/how to execute one
 * (inline, on a worker thread, or through an async runtime) and feeds its
 * returned Message back with `send`. This keeps the core deterministic and
 * avoids baking a scheduler or thread policy into the TUI library.
 *
 *   mut p = program::new[model_ptr, init, update, view, 128];
 *   expr pp = addr[p];
 *   expr init_cmd = pp.start[];        // host runs it if enabled
 *   pp.send[program::key[code, modifiers]];
 *   expr cmd = pp.step[];              // model updated; effect returned
 *   pp.draw[screen_buffer];
 */
mode[functional];
use[alloc, copy, release from term::heapbuf];
use[term::screen];

const MSG_NONE: i64   = 0;
const MSG_KEY: i64    = 1;
const MSG_MOUSE: i64  = 2;
const MSG_RESIZE: i64 = 3;
const MSG_TICK: i64   = 4;
const MSG_QUIT: i64   = 5;
const MSG_FOCUS: i64  = 6;
const MSG_BLUR: i64   = 7;
const MSG_PASTE: i64  = 8;

/*
 * Integer fields are event-specific: key=(code, modifiers, action, base code),
 * mouse=(action, x, y, modifiers), resize=(width, height), tick=(delta ms),
 * focus=(gained). `text` is a borrowed view (not copied by send), used by paste
 * and focus events; its backing bytes must outlive queue processing.
 */
store Message {
    kind: i64;
    a:    i64;
    b:    i64;
    c:    i64;
    d:    i64;
    text: str;
}

func message[kind: i64, a: i64, b: i64, c: i64, d: i64, text: str] return[Message] {
    return Message[kind = kind, a = a, b = b, c = c, d = d, text = text];
}

func key[code: i64, modifiers: i64] return[Message] {
    return message[MSG_KEY, code, modifiers, 1, 0, ""];
}

func key_event[code: i64, modifiers: i64, action: i64, base_code: i64] return[Message] {
    return message[MSG_KEY, code, modifiers, action, base_code, ""];
}

func mouse[kind: i64, x: i64, y: i64] return[Message] {
    return message[MSG_MOUSE, kind, x, y, 0, ""];
}

func mouse_event[kind: i64, x: i64, y: i64, modifiers: i64] return[Message] {
    return message[MSG_MOUSE, kind, x, y, modifiers, ""];
}

func resize[width: i64, height: i64] return[Message] {
    return message[MSG_RESIZE, width, height, 0, 0, ""];
}

func tick[elapsed_ms: i64] return[Message] {
    return message[MSG_TICK, elapsed_ms, 0, 0, 0, ""];
}

func paste[text: str] return[Message] {
    return message[MSG_PASTE, 0, 0, 0, 0, text];
}

func focus[] return[Message] { return message[MSG_FOCUS, 1, 0, 0, 0, ""]; }
func blur[] return[Message] { return message[MSG_BLUR, 0, 0, 0, 0, ""]; }
func focus_event[gained: bool, text: str] return[Message] {
    return message[MSG_FOCUS, gained as i64, 0, 0, 0, text];
}

func quit[] return[Message] { return message[MSG_QUIT, 0, 0, 0, 0, ""]; }

store Command {
    enabled: bool;
    context: i64;
    run_fn:  func[i64] return[Message];

    op run[self: Command] return[Message] {
        if[!self.enabled] { return message[MSG_NONE, 0, 0, 0, 0, ""]; };
        return self.run_fn[self.context];
    }
}

private func empty_effect[context: i64] return[Message] {
    return message[MSG_NONE, 0, 0, 0, 0, ""];
}

func none_command[] return[Command] {
    return Command[enabled = false, context = 0, run_fn = empty_effect];
}

func command[context: i64, run_fn: func[i64] return[Message]] return[Command] {
    return Command[enabled = true, context = context, run_fn = run_fn];
}

store Program {
    model:        i64;
    init_fn:      func[i64] return[Command];
    update_fn:    func[i64, Message] return[Command];
    view_fn:      func[i64, i64] return[void];
    mut messages: i64;
    mut capacity: i64;
    mut head:     i64;
    mut count:    i64;
    mut updates:  i64;
    mut started:  bool;

    // Init runs once and returns an effect for the host to execute.
    op start[self: noescape ptr[Program]] return[Command] {
        if[self.started] { return none_command[]; };
        set self.started = true;
        return self.init_fn[self.model];
    }

    // Enqueue a message from input, a command, a timer, or another subsystem.
    op send[self: noescape ptr[Program], msg: Message] return[bool] {
        @unsafe {
            if[self.count >= self.capacity] { return false; };
            mut at = self.head + self.count;
            if[at >= self.capacity] { set at -= self.capacity; };
            expr size = sizeof(Message) as i64;
            copy[self.messages + at * size, bitcast[addr[msg], i64], size];
            set self.count += 1;
            return true;
        };
    }

    // Consume one message, update the model, and return the resulting effect.
    // If the queue is empty, returns none_command[].
    op step[self: noescape ptr[Program]] return[Command] {
        @unsafe {
            if[self.count <= 0] { return none_command[]; };
            expr size     = sizeof(Message) as i64;
            expr at       = self.messages + self.head * size;
            expr msg      = deref[bitcast[at, ptr[Message]]];
            set self.head = (self.head + 1) % self.capacity;
            set self.count -= 1;
            set self.updates += 1;
            return self.update_fn[self.model, msg];
        };
    }

    // Execute a returned effect and feed its result back as another message.
    // Async hosts may instead run Command.run on a worker and call send later.
    op dispatch[self: noescape ptr[Program], cmd: Command] return[bool] {
        if[!cmd.enabled] { return false; };
        return self.send[cmd.run[]];
    }

    // Draw the current model. The destination buffer remains caller-owned.
    op draw[self: noescape ptr[Program], dst: noescape ptr[screen::buffer]] {
        @unsafe { self.view_fn[self.model, bitcast[dst, i64]]; };
    }

    op pending[self: Program] return[i64] { return self.count; }
    op update_count[self: Program] return[i64] { return self.updates; }

    // Free the bounded message queue. The model and callbacks are caller-owned.
    op deinit[self: noescape ptr[Program]] {
        @unsafe {
            if[self.messages != 0] { release[self.messages]; };
            set self.messages = 0;
            set self.count    = 0;
            set self.capacity = 0;
        };
    }
}

func new[
    model: i64,
    init_fn: func[i64] return[Command],
    update_fn: func[i64, Message] return[Command],
    view_fn: func[i64, i64] return[void],
    capacity: i64,
] return[Program] {
    mut cap = capacity;
    if[cap < 1] { set cap = 1; };
    expr queue = alloc[cap * (sizeof(Message) as i64)];
    if[queue == 0] { set cap = 0; };
    return Program[
        model = model,
        init_fn = init_fn,
        update_fn = update_fn,
        view_fn = view_fn,
        messages = queue,
        capacity = cap,
        head = 0,
        count = 0,
        updates = 0,
        started = false,
    ];
}
