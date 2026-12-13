/*
 * term/event — generic event targets, listeners and DOM-style propagation.
 *
 * Targets are identified by caller-owned integer ids. Register a target's
 * parent once, then attach capture and bubble listeners to any target. A
 * dispatch walks root -> target (capture), target, then target -> root
 * (bubble). Stop and prevent-default are separate controls.
 */

mode[functional];

use[max, min from std::core::order];
use[alloc, put, word from term::heapbuf];

const PHASE_NONE: i64     = 0;
const PHASE_CAPTURE: i64  = 1;
const PHASE_TARGET: i64   = 2;
const PHASE_BUBBLE: i64   = 3;
const TARGET_MAX: i64     = 256;
const LISTENER_MAX: i64   = 1024;
const PATH_MAX: i64       = 128;
const NODE_WORDS: i64     = 2;
const LISTENER_WORDS: i64 = 7;

store Event {
    mut kind:                i64;
    mut target:              i64;
    mut current_target:      i64;
    mut payload:             i64;
    mut phase:               i64;
    mut bubbles:             bool;
    mut cancelable:          bool;
    mut default_prevented:   bool;
    mut propagation_stopped: bool;
    mut immediate_stopped:   bool;

    // Opaque borrowed application data. Its lifetime is owned by the caller;
    // synchronous dispatch is the safe default for pointer-backed payloads.
    op set_payload[self: noescape ptr[Event], value: i64] {
        set self.payload = value;
    }

    op stop_propagation[self: noescape ptr[Event]] {
        set self.propagation_stopped = true;
    }

    op stop_immediate[self: noescape ptr[Event]] {
        set self.immediate_stopped   = true;
        set self.propagation_stopped = true;
    }

    op prevent_default[self: noescape ptr[Event]] {
        if[self.cancelable] { set self.default_prevented = true; };
    }
}

store Dispatcher {
    mut nodes:          i64;
    mut node_count:     i64;
    mut listeners:      i64;
    mut listener_count: i64;
    mut path:           i64;
    mut path_count:     i64;
    mut handlers:       i64;
    mut dispatch_seq:   i64;

    op add_target[self: noescape ptr[Dispatcher], id: i64, parent: i64] return[bool] {
        @unsafe {
            if[id == 0 || find_target[self, id] >= 0 || (parent != 0 && find_target[self, parent] < 0) || self.node_count >= TARGET_MAX] { return false; };
            expr at = self.nodes + self.node_count * NODE_WORDS * 8;
            put[at, 0, id]; put[at, 1, parent];
            set self.node_count += 1;
            return true;
        }
    }

    op listen[
        self: noescape ptr[Dispatcher],
        target: i64,
        kind: i64,
        capture: bool,
        priority: i64,
        context: i64,
        handler: func[i64, i64] return[void],
    ] return[bool] {
        @unsafe {
            if[find_target[self, target] < 0 || self.listener_count >= LISTENER_MAX] { return false; };
            expr i  = self.listener_count;
            expr at = self.listeners + i * LISTENER_WORDS * 8;
            put[at, 0, target]; put[at, 1, kind]; put[at, 2, capture as i64];
            put[at, 3, 1]; put[at, 4, priority]; put[at, 5, context];
            put[self.handlers, i, bitcast[handler, i64]];
            set self.listener_count += 1;
            return true;
        }
    }

    op remove_listener[self: noescape ptr[Dispatcher], target: i64, kind: i64, context: i64] return[i64] {
        @unsafe {
            mut removed: i64 = 0;
            mut i: i64       = 0;
            limit[i < self.listener_count][i += 1] {
                expr at = self.listeners + i * LISTENER_WORDS * 8;
                if[word[at, 0] == target && word[at, 1] == kind && word[at, 5] == context && word[at, 3] != 0] {
                    put[at, 3, 0];
                    set removed += 1;
                };
            };
            return removed;
        }
    }

    op dispatch[self: noescape ptr[Dispatcher], ev: noescape ptr[Event]] return[bool] {
        @unsafe {
            if[find_target[self, ev.target] < 0] { return false; };
            set self.dispatch_seq += 1;
            if[self.dispatch_seq <= 0] { set self.dispatch_seq = 1; };
            set ev.current_target      = 0;
            set ev.phase               = PHASE_NONE;
            set ev.default_prevented   = false;
            set ev.propagation_stopped = false;
            set ev.immediate_stopped   = false;
            set self.path_count        = 0;
            mut current                = ev.target;
            limit[current != 0 && self.path_count < PATH_MAX] {
                put[self.path, self.path_count, current];
                set self.path_count += 1;
                expr node   = find_target[self, current];
                expr at     = self.nodes + node * NODE_WORDS * 8;
                set current = word[at, 1];
            };
            if[current != 0] { return false; };
            // Capture from the outermost ancestor to the target's parent.
            mut p = self.path_count - 1;
            limit[p > 0][p -= 1] {
                if[ev.propagation_stopped] { break; };
                set ev.current_target = word[self.path, p];
                set ev.phase          = PHASE_CAPTURE;
                dispatch_listeners[self, ev, true];
            };
            // An ancestor can stop the event before the target is reached.
            // At the target, stopPropagation still allows its peer listeners;
            // stopImmediatePropagation suppresses the remaining peers.
            if[!ev.propagation_stopped] {
                set ev.current_target    = ev.target;
                set ev.phase             = PHASE_TARGET;
                set ev.immediate_stopped = false;
                dispatch_listeners[self, ev, true];
                if[!ev.immediate_stopped] {
                    dispatch_listeners[self, ev, false];
                };
            };
            // Bubble toward the root unless the event does not bubble or was stopped.
            if[ev.bubbles && !ev.propagation_stopped] {
                mut k: i64 = 1;
                limit[k < self.path_count][k += 1] {
                    if[ev.propagation_stopped] { break; };
                    set ev.current_target = word[self.path, k];
                    set ev.phase          = PHASE_BUBBLE;
                    dispatch_listeners[self, ev, false];
                };
            };
            set ev.current_target = 0;
            set ev.phase          = PHASE_NONE;
            return !ev.default_prevented;
        }
    }
}

private func dispatch_listeners[d: noescape ptr[Dispatcher], ev: noescape ptr[Event], capture: bool] {
    @unsafe {
        mut dispatched: i64 = 0;
        limit[dispatched < d.listener_count] {
            if[ev.immediate_stopped] { break; };
            mut selected: i64 = 0 - 1;
            mut priority: i64 = 0 - 9223372036854775807;
            mut i: i64        = 0;
            limit[i < d.listener_count][i += 1] {
                expr at = d.listeners + i * LISTENER_WORDS * 8;
                if[word[at, 3] == 0 || word[at, 0] != ev.current_target || word[at, 1] != ev.kind || (word[at, 2] != 0) != capture || word[at, 6] == d.dispatch_seq] { continue; };
                if[selected < 0 || word[at, 4] > priority] {
                    set selected = i;
                    set priority = word[at, 4];
                };
            };
            if[selected < 0] { break; };
            expr at = d.listeners + selected * LISTENER_WORDS * 8;
            put[at, 6, d.dispatch_seq];
            expr handler = bitcast[word[d.handlers, selected], func[i64, i64] return[void]];
            handler[word[at, 5], bitcast[ev, i64]];
            set dispatched += 1;
        };
    }
}

private func find_target[d: noescape ptr[Dispatcher], id: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < d.node_count][i += 1] {
        if[word[d.nodes, i * NODE_WORDS] == id] { return i; };
    };
    return 0 - 1;
}

func dispatcher_new[] return[Dispatcher] {
    return Dispatcher[
        nodes = alloc[TARGET_MAX * NODE_WORDS * 8],
        node_count = 0,
        listeners = alloc[LISTENER_MAX * LISTENER_WORDS * 8],
        listener_count = 0,
        path = alloc[PATH_MAX * 8],
        path_count = 0,
        handlers = alloc[LISTENER_MAX * 8],
        dispatch_seq = 0,
    ];
}

func event_new[kind: i64, target: i64, bubbles: bool, cancelable: bool] return[Event] {
    return Event[
        kind = kind,
        target = target,
        current_target = 0,
        payload = 0,
        phase = PHASE_NONE,
        bubbles = bubbles,
        cancelable = cancelable,
        default_prevented = false,
        propagation_stopped = false,
        immediate_stopped = false,
    ];
}

private func noop_handler[context: i64, ev: i64] return[void] {}
