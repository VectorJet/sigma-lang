/*
 * term/keymap — a small, host-independent command map for terminal apps.
 * Bindings are grouped into enableable layers, scoped to a context (0 is
 * global), ordered by priority and binding age, and may be multi-key chords.
 * An exact binding can coexist with a longer sequence; it is deferred until
 * the sequence continues or its timeout expires. Binding flags are reserved
 * for forward compatibility. The replay slot is single-entry; consume it via
 * take_replay[] immediately after executing the deferred command.
 *
 * Commands are stable integer ids owned by the application. Dispatch returns
 * an id, PENDING, or NONE; the keymap never calls application code itself.
 */

mode[functional];

use[max from std::core::order];
use[alloc, put, word from term::heapbuf];

const NONE: i64               = 0;
const PENDING: i64            = 0 - 1;
const MAX_KEYS: i64           = 4;
const DEFAULT_TIMEOUT_MS: i64 = 500;
const B_WORDS: i64            = 16; // layer, context, priority, command, len, flags, enabled, serial, then 4 keys

store KeyInput {
    mut context: i64;
    mut code:    i64;
    mut mods:    i64;
}

store Keymap {
    mut records:          i64;
    mut count:            i64;
    mut capacity:         i64;
    mut serial:           i64;
    mut pending:          array[i64, MAX_KEYS];
    mut pending_mods:     array[i64, MAX_KEYS];
    mut pending_len:      i64;
    mut pending_context:  i64;
    mut pending_since:    i64;
    mut timeout_ms:       i64;
    mut deferred_command: i64;
    mut replay_ready:     bool;
    mut replay_context:   i64;
    mut replay_code:      i64;
    mut replay_mods:      i64;

    // Add/replace a binding. `codes` and `mods` must have the same length
    // between 1 and MAX_KEYS. A context of 0 matches every active context.
    op bind[
        self: noescape ptr[Keymap],
        layer: i64,
        context: i64,
        priority: i64,
        codes: slice[i64],
        mods: slice[i64],
        command: i64,
        flags: i64,
    ] return[bool] {
        @unsafe {
            expr n = codes.len as i64;
            if[n < 1 || n > MAX_KEYS || mods.len as i64 != n || command <= 0] { return false; };
            mut slot: i64 = 0 - 1;
            mut i: i64    = 0;
            limit[i < self.count][i += 1] {
                expr r = self.records + i * B_WORDS * 8;
                if[word[r, 0] == layer && word[r, 1] == context && word[r, 4] == n] {
                    mut same   = true;
                    mut k: i64 = 0;
                    limit[k < n][k += 1] {
                        if[word[r, 8 + k] != codes[k] || word[r, 8 + MAX_KEYS + k] != mods[k]] { set same = false; };
                    };
                    if[same] { set slot = i; break; };
                };
            };
            if[slot < 0] {
                if[self.count >= self.capacity] { return false; };
                set slot = self.count;
                set self.count += 1;
            };
            expr r = self.records + slot * B_WORDS * 8;
            put[r, 0, layer]; put[r, 1, context]; put[r, 2, priority];
            put[r, 3, command]; put[r, 4, n]; put[r, 5, flags];
            put[r, 6, 1];
            set self.serial += 1;
            put[r, 7, self.serial];
            mut k: i64 = 0;
            limit[k < MAX_KEYS][k += 1] {
                mut key: i64      = 0;
                mut modifier: i64 = 0;
                if[k < n] {
                    set key      = codes[k];
                    set modifier = mods[k];
                };
                put[r, 8 + k, key];
                put[r, 8 + MAX_KEYS + k, modifier];
            };
            return true;
        }
    }

    op enable_layer[self: noescape ptr[Keymap], layer: i64, enabled: bool] {
        @unsafe {
            mut i: i64 = 0;
            limit[i < self.count][i += 1] {
                expr r = self.records + i * B_WORDS * 8;
                if[word[r, 0] == layer] { put[r, 6, enabled as i64]; };
            };
            self.clear_pending[];
        }
    }

    op set_timeout[self: noescape ptr[Keymap], ms: i64] {
        set self.timeout_ms = max[ms, 0];
    }

    op clear_pending[self: noescape ptr[Keymap]] {
        set self.pending_len      = 0;
        set self.pending_context  = 0;
        set self.pending_since    = 0;
        set self.deferred_command = 0;
    }

    op has_replay[self: noescape ptr[Keymap]] return[bool] {
        return self.replay_ready;
    }

    // A key which arrived after a deferred command is returned separately so
    // the caller can dispatch it again after executing that command.
    op take_replay[self: noescape ptr[Keymap]] return[KeyInput] {
        if[!self.replay_ready] { return KeyInput[context = 0, code = 0, mods = 0]; };
        set self.replay_ready = false;
        return KeyInput[context = self.replay_context, code = self.replay_code, mods = self.replay_mods];
    }

    // A matching prefix returns PENDING. An exact command returns its id.
    // If an exact command also prefixes a longer binding, the exact command
    // is deferred until a mismatch or timeout.
    op dispatch[self: noescape ptr[Keymap], context: i64, code: i64, mods: i64, now_ms: i64] return[i64] {
        @unsafe {
            if[self.pending_len > 0] {
                if[self.pending_context != context || now_ms - self.pending_since >= self.timeout_ms] {
                    expr old = self.deferred_command;
                    self.clear_pending[];
                    if[old > 0] {
                        self.defer_replay[context, code, mods];
                        return old;
                    };
                } else {
                    if[self.pending_len >= MAX_KEYS] {
                        expr old = self.deferred_command;
                        self.clear_pending[];
                        if[old > 0] {
                            self.defer_replay[context, code, mods];
                            return old;
                        };
                    } else {
                        expr fallback                           = self.deferred_command;
                        set self.pending[self.pending_len]      = code;
                        set self.pending_mods[self.pending_len] = mods;
                        set self.pending_len += 1;
                        expr result = resolve[self, context];
                        if[result != 0] { return result; };
                        self.clear_pending[];
                        if[fallback > 0] {
                            self.defer_replay[context, code, mods];
                            return fallback;
                        };
                    };
                };
            };
            set self.pending[0]      = code;
            set self.pending_mods[0] = mods;
            set self.pending_len     = 1;
            set self.pending_context = context;
            set self.pending_since   = now_ms;
            return resolve[self, context];
        }
    }

    op defer_replay[self: noescape ptr[Keymap], context: i64, code: i64, mods: i64] {
        set self.replay_context = context;
        set self.replay_code    = code;
        set self.replay_mods    = mods;
        set self.replay_ready   = true;
    }

    op flush[self: noescape ptr[Keymap], now_ms: i64] return[i64] {
        if[self.pending_len == 0] { return NONE; };
        if[now_ms - self.pending_since < self.timeout_ms] { return PENDING; };
        expr cmd = self.deferred_command;
        self.clear_pending[];
        if[cmd > 0] { return cmd; };
        return NONE;
    }
}

private func resolve[m: noescape ptr[Keymap], context: i64] return[i64] {
    @unsafe {
        mut exact: i64          = 0;
        mut exact_priority: i64 = 0 - 9223372036854775807;
        mut exact_serial: i64   = 0 - 1;
        mut prefix              = false;
        mut i: i64              = 0;
        limit[i < m.count][i += 1] {
            expr r = m.records + i * B_WORDS * 8;
            if[word[r, 6] == 0] { continue; };
            if[word[r, 1] != 0 && word[r, 1] != context] { continue; };
            expr n = word[r, 4];
            if[n < m.pending_len] { continue; };
            mut same   = true;
            mut k: i64 = 0;
            limit[k < m.pending_len][k += 1] {
                if[word[r, 8 + k] != m.pending[k] || word[r, 8 + MAX_KEYS + k] != m.pending_mods[k]] { set same = false; };
            };
            if[!same] { continue; };
            if[n > m.pending_len] {
                set prefix = true;
            } else {
                expr p   = word[r, 2];
                expr ser = word[r, 7];
                if[p > exact_priority || (p == exact_priority && ser > exact_serial)] {
                    set exact          = word[r, 3];
                    set exact_priority = p;
                    set exact_serial   = ser;
                };
            };
        };
        if[prefix] {
            set m.deferred_command = exact;
            return PENDING;
        };
        set m.pending_len      = 0;
        set m.pending_context  = 0;
        set m.pending_since    = 0;
        set m.deferred_command = 0;
        return exact;
    }
}

func keymap_new[capacity: i64] return[Keymap] {
    expr cap = max[capacity, 1];
    return Keymap[
        records = alloc[cap * B_WORDS * 8],
        count = 0,
        capacity = cap,
        serial = 0,
        pending = [0, 0, 0, 0],
        pending_mods = [0, 0, 0, 0],
        pending_len = 0,
        pending_context = 0,
        pending_since = 0,
        timeout_ms = DEFAULT_TIMEOUT_MS,
        deferred_command = 0,
        replay_ready = false,
        replay_context = 0,
        replay_code = 0,
        replay_mods = 0,
    ];
}
