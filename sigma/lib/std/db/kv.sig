/*
 * std/db/kv — a small atomic key-value store: one append-only log file and
 * an in-memory index of every live key.
 *
 *   mut db = kv::open["state.db"]?;
 *   db.put["user", "ada"]?;               // one write = one transaction
 *   db.begin[];
 *   db.put["a", "1"]; db.delete["b"];
 *   db.commit[]?;                           // both, or neither
 *   expr v = db.get["user"];            // "" when missing; has[] tells
 *   db.compact[]?;                          // rewrite without dead records
 *   db.close[];
 *
 * The file is a 64-byte header, then frames: [len u32][crc32c u32][payload].
 * A payload is PUT (op 1, klen u32, vlen u32, key, value), DELETE (op 2,
 * klen u32, key) or COMMIT (op 3). A transaction's frames and its COMMIT go
 * out in one write followed by fdatasync. On open the log is replayed and
 * only committed transactions are applied; a torn or corrupt tail (a crash
 * mid-write) is cut off, so a reader sees exactly the last committed state.
 *
 * Compaction writes the live keys to `<path>.tmp`, syncs it and renames it
 * over the log. A writer holds an exclusive flock on `<path>.lock` (not on
 * the log, whose inode compaction replaces); a second open fails with Locked.
 *
 * Sealed stores (open_sealed) encrypt every payload with AES-256-GCM under a
 * key derived from a password with Argon2id; the salt, cost and a key check
 * live in the header, so a wrong password is BadKey rather than garbage.
 * rekey re-seals the whole store under a new password (a compaction).
 *
 * Everything is held in memory, so this is for small state (configuration,
 * sessions, credentials), not bulk data. get returns a view that stays valid
 * until the next write to that key.
 */

mode[functional];

use[std::alloc::allocator];
use[std::alloc::heap];
use[alloc_slice from std::alloc::allocator];
use[free_slice from std::alloc::allocator];
use[std::collections::text];
use[std::collections::stringmap];
use[vector, vector_new from std::collections::vector];
use[std::comp::checksum];
use[std::crypto::argon2];
use[std::crypto::gcm];
use[std::crypto::random];
use[std::crypto::ct];
use[std::fs::file];
use[std::fs::link];
use[std::fs::dir];
use[std::fs::path];

errset DbError {
    Io;
    Locked;
    Corrupt; // not a store, or a header this version cannot read
    BadKey;  // wrong password, or sealed/plain mismatch
    NoTxn;
    OutOfMemory;
    TooLarge;
}

const MAGIC: str       = "SIGMADB1";
const HEADER: i64      = 64;
const FLAG_SEALED: i64 = 1;
const OP_PUT: u8       = 1;
const OP_DELETE: u8    = 2;
const OP_COMMIT: u8    = 3;
const NONCE: i64       = 12;
const TAG: i64         = 16;
const MAX_FRAME: i64   = 1073741824;

// Argon2id cost for sealed stores; tests may lower it
store Kdf {
    mut t: i64; // passes
    mut m: i64; // KiB
}

func default_kdf[] return[Kdf] {
    return Kdf[t = 3, m = 65536];
}

store Entry {
    mut key:  text::builder;
    mut val:  text::builder;
    mut live: bool;
}

// ---- little-endian helpers -----------------------------------------------

private func put32[b: inout text::builder, v: i64] return[bool] {
    mut x: array[u8, 4];
    over[i = 0 until 4] {
        set x[i] = ((v >> (8 * (i as i64))) & 255) as u8;
    };
    match b.append[x[..] as str] {
        Ok[n] => { return true; },
        Err[e] => { return false; },
    };
}

private func get32[s: str, at: i64] return[i64] {
    mut v: i64 = 0;
    over[i = 0 until 4] {
        set v = v | ((s[at + (i as i64)] as i64) << (8 * (i as i64)));
    };
    return v;
}

private func add[b: inout text::builder, s: str] return[bool] {
    match b.append[s] {
        Ok[n] => { return true; },
        Err[e] => { return false; },
    };
}

private func add_byte[b: inout text::builder, v: u8] return[bool] {
    mut x: array[u8, 1] = [v];
    return add[b, x[..] as str];
}

// ---- the store -----------------------------------------------------------

store Db {
    mut path:    text::builder;
    mut fd:      i64;
    mut lock_fd: i64;
    mut size:    i64; // bytes of committed log (the append offset)
    mut entries: vector[Entry];
    mut index:   stringmap::stringmap;
    mut live:    i64;
    mut pending: text::builder; // frames of the open transaction
    mut in_txn:  bool;
    mut sealed:  bool;
    mut key:     array[u8, 32];
    mut salt:    array[u8, 16];
    mut kdf:     Kdf;
    mut dead:    i64; // superseded records, a hint for compaction

    // ---- reading ----

    op count[self: Db] return[i64] {
        return self.live;
    }

    op has[self: Db, k: str] return[bool] {
        expr i = self.index.get_or[k, 0 - 1];
        return i >= 0 && self.entries.get[i].live;
    }

    // the value, or "" when k is missing (has tells the two apart)
    op get[self: Db, k: str] return[str from self] {
        expr i = self.index.get_or[k, 0 - 1];
        if[i < 0] {
            return "";
        };
        if[!self.entries.get[i].live] {
            return "";
        };
        return self.val_at[i];
    }

    // the number of slots scan walks; key_at/val_at are "" for a dead slot
    op slots[self: Db] return[i64] {
        return self.entries.count[];
    }

    op live_at[self: Db, i: i64] return[bool] {
        return self.entries.get[i].live;
    }

    op key_at[self: Db, i: i64] return[str from self] {
        return self.entries.get[i].key.as_str[];
    }

    op val_at[self: Db, i: i64] return[str from self] {
        return self.entries.get[i].val.as_str[];
    }

    // ---- writing ----

    op begin[self: inout Db] {
        set self.in_txn = true;
    }

    // drop the open transaction's writes
    op rollback[self: inout Db] {
        self.pending.clear[];
        set self.in_txn = false;
    }

    op put[self: inout Db, k: str, v: str] return[i64!DbError] {
        expr auto       = !self.in_txn;
        set self.in_txn = true;
        mut body        = text::builder_new[heap::default_allocator[]];
        mut ok          = add_byte[body, OP_PUT] && put32[body, k.len as i64] && put32[body, v.len as i64];
        set ok          = ok && add[body, k] && add[body, v];
        if[ok] {
            set ok = self.frame[body.as_str[]];
        };
        body.release[];
        if[!ok] {
            self.rollback[];
            return Err[DbError.OutOfMemory];
        };
        if[auto] {
            return self.commit[];
        };
        return Ok[0];
    }

    op delete[self: inout Db, k: str] return[i64!DbError] {
        expr auto       = !self.in_txn;
        set self.in_txn = true;
        mut body        = text::builder_new[heap::default_allocator[]];
        mut ok          = add_byte[body, OP_DELETE] && put32[body, k.len as i64] && add[body, k];
        if[ok] {
            set ok = self.frame[body.as_str[]];
        };
        body.release[];
        if[!ok] {
            self.rollback[];
            return Err[DbError.OutOfMemory];
        };
        if[auto] {
            return self.commit[];
        };
        return Ok[0];
    }

    // write the transaction, sync it, then apply it; the new log size
    op commit[self: inout Db] return[i64!DbError] {
        if[!self.in_txn] {
            return Err[DbError.NoTxn];
        };
        mut c: array[u8, 1] = [OP_COMMIT];
        if[!self.frame[c[..] as str]] {
            self.rollback[];
            return Err[DbError.OutOfMemory];
        };
        // the frames through a handle of their own: replay changes the rest of
        // self and leaves pending alone
        expr frames = self.pending;
        expr bytes  = frames.as_str[];
        mut wrote   = true;
        match file::write_all_at[self.fd, bytes, self.size] {
            Ok[n] => {},
            Err[e] => { set wrote = false; },
        };
        if[wrote] {
            match file::sync_data[self.fd] {
                Ok[n] => {},
                Err[e] => { set wrote = false; },
            };
        };
        if[!wrote] {
            // cut whatever part reached the file; the log stays as it was
            match file::set_len[self.fd, self.size] { Ok[n] => {}, Err[e] => {}, };
            self.rollback[];
            return Err[DbError.Io];
        };
        set self.size += bytes.len as i64;
        // replaying our own frames is the one way state changes
        expr r = self.replay[bytes, 0];
        self.rollback[];
        if[r < 0] {
            return Err[DbError.OutOfMemory];
        };
        return Ok[self.size];
    }

    // ---- framing ----

    // append one frame (sealed when the store is) to the open transaction
    private op frame[self: inout Db, body: str] return[bool] {
        if[!self.sealed] {
            expr crc = checksum::crc32c[body as slice[u8]] as i64;
            return put32[self.pending, body.len as i64] && put32[self.pending, crc] && add[self.pending, body];
        };
        expr n = (body.len as i64) + NONCE + TAG;
        expr a = heap::default_allocator[];
        mut ok = false;
        match alloc_slice[u8][a, n] {
            Ok[buf] => {
                match random::fill[buf[0 until (NONCE as u64)]] {
                    Ok[k] => {
                        match gcm::new[self.key[..]] {
                            Ok[g] => {
                                match g.seal[
                                    buf[0 until (NONCE as u64)],
                                    MAGIC as slice[u8],
                                    body as slice[u8],
                                    buf[(NONCE as u64) until (n as u64)],
                                ] {
                                    Ok[k2] => {
                                        expr sealed = buf[..] as str;
                                        expr crc    = checksum::crc32c[buf[..]] as i64;
                                        set ok = put32[
                                            self.pending,
                                            n,
                                        ] && put32[self.pending, crc] && add[self.pending, sealed];
                                    },
                                    Err[e] => {},
                                };
                            },
                            Err[e] => {},
                        };
                    },
                    Err[e] => {},
                };
                free_slice[u8][a, buf];
            },
            Err[e] => {},
        };
        return ok;
    }

    // apply one decoded payload to the index; false on memory or format
    private op apply[self: inout Db, p: str] return[bool] {
        if[p.len < 1] {
            return false;
        };
        expr op_ = p[0];
        if[op_ == OP_PUT] {
            if[p.len < 9] { return false; };
            expr kl = get32[p, 1];
            expr vl = get32[p, 5];
            if[9 + kl + vl != p.len as i64] { return false; };
            return self.set_entry[p[9 until ((9 + kl) as u64)] as str, p[((9 + kl) as u64) until p.len] as str, true];
        };
        if[op_ == OP_DELETE] {
            if[p.len < 5] { return false; };
            expr kl = get32[p, 1];
            if[5 + kl != p.len as i64] { return false; };
            return self.set_entry[p[5 until p.len] as str, "", false];
        };
        return op_ == OP_COMMIT && p.len == 1;
    }

    private op set_entry[self: inout Db, k: str, v: str, live: bool] return[bool] {
        expr i = self.index.get_or[k, 0 - 1];
        if[i >= 0] {
            mut e = self.entries.get[i];
            set self.dead += 1;
            if[e.live && !live] { set self.live -= 1; };
            if[!e.live && live] { set self.live += 1; };
            e.val.clear[];
            set e.live = live;
            mut ok     = add[e.val, v];
            self.entries.put[i, e];
            return ok;
        };
        if[!live] {
            set self.dead += 1;
            return true;
        };
        expr a = heap::default_allocator[];
        mut e  = Entry[key = text::builder_new[a], val = text::builder_new[a], live = true];
        if[!add[e.key, k] || !add[e.val, v]] {
            e.key.release[];
            e.val.release[];
            return false;
        };
        match self.entries.push[e] {
            Ok[at] => {
                if[!self.index.put[k, at]] {
                    return false;
                };
            },
            Err[err] => {
                e.key.release[];
                e.val.release[];
                return false;
            },
        };
        set self.live += 1;
        return true;
    }

    // the payload of the frame at off, or "" with ok=false when it is torn,
    // corrupt or (sealed) does not authenticate; end receives the next offset
    private op decode[self: Db, log: str, off: i64, out: inout text::builder, end: noescape ptr[i64]] return[bool] {
        expr total = log.len as i64;
        if[off + 8 > total] { return false; };
        expr n   = get32[log, off];
        expr crc = get32[log, off + 4];
        if[n < 1 || n > MAX_FRAME || off + 8 + n > total] { return false; };
        expr raw = log[((off + 8) as u64) until ((off + 8 + n) as u64)];
        if[(checksum::crc32c[raw as slice[u8]] as i64) != crc] { return false; };
        set deref[end] = off + 8 + n;
        out.clear[];
        if[!self.sealed] {
            return add[out, raw as str];
        };
        if[n < NONCE + TAG + 1] { return false; };
        expr a  = heap::default_allocator[];
        expr pn = n - NONCE - TAG;
        mut ok  = false;
        match alloc_slice[u8][a, pn] {
            Ok[buf] => {
                match gcm::new[self.key[..]] {
                    Ok[g] => {
                        match g.open[
                            raw[0 until (NONCE as u64)] as slice[u8],
                            MAGIC as slice[u8],
                            raw[(NONCE as u64) until raw.len] as slice[u8],
                            buf,
                        ] {
                            Ok[k] => { set ok = add[out, buf[..] as str]; },
                            Err[e] => {},
                        };
                    },
                    Err[e] => {},
                };
                free_slice[u8][a, buf];
            },
            Err[e] => {},
        };
        return ok;
    }

    // Apply every committed transaction in log[from..]; the offset just past
    // the last COMMIT (the committed size), or -1 when memory ran out.
    private op replay[self: inout Db, log: str, from: i64] return[i64] {
        mut good = from;
        mut off  = from;
        mut body = text::builder_new[heap::default_allocator[]];
        mut txn  = from; // where the open transaction began
        mut ok   = true;
        limit[ok] {
            mut next: i64 = 0;
            if[!self.decode[log, off, body, addr[next]]] {
                break;
            };
            expr p = body.as_str[];
            if[p.len == 1 && p[0] == OP_COMMIT] {
                // a committed transaction: apply its frames from txn..off
                mut at = txn;
                limit[at < off] {
                    mut n2: i64 = 0;
                    if[!self.decode[log, at, body, addr[n2]] || !self.apply[body.as_str[]]] {
                        set ok = false;
                        break;
                    };
                    set at = n2;
                };
                set good = next;
                set txn  = next;
            };
            set off = next;
        };
        body.release[];
        if[!ok] {
            return 0 - 1;
        };
        return good;
    }

    // ---- maintenance ----

    // rewrite the log as the live keys alone
    op compact[self: inout Db] return[i64!DbError] {
        return self.rewrite[self.key, self.salt, self.kdf, self.sealed];
    }

    // re-seal the store under a new password (plain stores become sealed)
    op rekey[self: inout Db, password: str, kdf: Kdf] return[i64!DbError] {
        mut salt: array[u8, 16];
        match random::fill[salt[..]] {
            Ok[n] => {},
            Err[e] => { return Err[DbError.Io]; },
        };
        mut key: array[u8, 32];
        if[!derive[password, salt[..], kdf, key[..]]] {
            return Err[DbError.OutOfMemory];
        };
        return self.rewrite[key, salt, kdf, true];
    }

    private op rewrite[
        self: inout Db,
        key: array[u8, 32],
        salt: array[u8, 16],
        kdf: Kdf,
        sealed: bool,
    ] return[i64!DbError] {
        if[self.in_txn] {
            return Err[DbError.NoTxn];
        };
        expr a  = heap::default_allocator[];
        mut tmp = text::builder_new[a];
        mut ok  = add[tmp, self.path.as_str[]] && add[tmp, ".tmp"];
        // build the new log with the new key: swap it in for the framing
        expr old_key    = self.key;
        expr old_sealed = self.sealed;
        set self.key    = key;
        set self.sealed = sealed;
        mut hdr         = text::builder_new[a];
        set ok          = ok && header_bytes[hdr, sealed, salt[..], kdf, key[..]];
        set ok          = ok && add[self.pending, hdr.as_str[]];
        over[i = 0 until self.entries.count[]] {
            expr e = self.entries.get[i];
            if[ok && e.live] {
                mut body = text::builder_new[a];
                set ok   = add_byte[body, OP_PUT] && put32[body, e.key.count[]] && put32[body, e.val.count[]];
                set ok   = ok && add[body, e.key.as_str[]] && add[body, e.val.as_str[]];
                set ok   = ok && self.frame[body.as_str[]];
                body.release[];
            };
        };
        mut c: array[u8, 1] = [OP_COMMIT];
        set ok              = ok && self.frame[c[..] as str];
        hdr.release[];
        mut fd: i64 = 0 - 1;
        if[ok] {
            match file::save[tmp.as_str[], self.pending.as_str[]] {
                Ok[n] => {},
                Err[e] => { set ok = false; },
            };
        };
        if[ok] {
            match file::open[tmp.as_str[], 2] {
                Ok[f] => { set fd = f; },
                Err[e] => { set ok = false; },
            };
        };
        if[ok] {
            match file::sync_all[fd] { Ok[n] => {}, Err[e] => { set ok = false; }, };
        };
        if[ok] {
            match link::rename[tmp.as_str[], self.path.as_str[]] { Ok[n] => {}, Err[e] => { set ok = false; }, };
        };
        expr size = self.pending.count[];
        self.pending.clear[];
        tmp.release[];
        if[!ok] {
            set self.key    = old_key;
            set self.sealed = old_sealed;
            if[fd >= 0] { file::close[fd]; };
            return Err[DbError.Io];
        };
        sync_dir[self.path.as_str[]];
        file::close[self.fd];
        set self.fd   = fd;
        set self.size = size;
        set self.salt = salt;
        set self.kdf  = kdf;
        set self.dead = 0;
        return Ok[size];
    }

    // read (or write, for a new file) the header, then replay the log
    private op init_from[self: inout Db, log: str, password: str] return[i64!DbError] {
        expr total = log.len as i64;
        if[total < HEADER] {
            if[total != 0] {
                // a header torn on creation: nothing was ever committed
                match file::set_len[self.fd, 0] { Ok[n] => {}, Err[e] => { return Err[DbError.Io]; }, };
            };
            if[self.sealed] {
                match random::fill[self.salt[..]] { Ok[n] => {}, Err[e] => { return Err[DbError.Io]; }, };
                if[!derive[password, self.salt[..], self.kdf, self.key[..]]] {
                    return Err[DbError.OutOfMemory];
                };
            };
            mut hdr = text::builder_new[heap::default_allocator[]];
            mut ok  = header_bytes[hdr, self.sealed, self.salt[..], self.kdf, self.key[..]];
            if[ok] {
                match file::write_all_at[self.fd, hdr.as_str[], 0] { Ok[n] => {}, Err[e] => { set ok = false; }, };
            };
            if[ok] {
                match file::sync_all[self.fd] { Ok[n] => {}, Err[e] => { set ok = false; }, };
            };
            hdr.release[];
            if[!ok] {
                return Err[DbError.Io];
            };
            sync_dir[self.path.as_str[]];
            set self.size = HEADER;
            return Ok[0];
        };
        if[!(log[0 until 8] as str == MAGIC)] {
            return Err[DbError.Corrupt];
        };
        expr flags     = get32[log, 8];
        expr is_sealed = (flags & FLAG_SEALED) != 0;
        if[is_sealed != self.sealed] {
            return Err[DbError.BadKey];
        };
        if[is_sealed] {
            set self.kdf = Kdf[t = get32[log, 12], m = get32[log, 16]];
            over[i = 0 until 16] {
                set self.salt[i] = log[32 + (i as i64)];
            };
            if[!derive[password, self.salt[..], self.kdf, self.key[..]]] {
                return Err[DbError.OutOfMemory];
            };
            mut check: array[u8, 16];
            if[!key_check[self.key[..], check[..]] || !ct::eq[check[..], log[48 until 64] as slice[u8]]] {
                return Err[DbError.BadKey];
            };
        };
        expr good = self.replay[log, HEADER];
        if[good < 0] {
            return Err[DbError.OutOfMemory];
        };
        set self.size = good;
        if[good < total] {
            // a torn or corrupt tail: cut it so the next commit follows the last good one
            match file::set_len[self.fd, good] { Ok[n] => {}, Err[e] => { return Err[DbError.Io]; }, };
            match file::sync_data[self.fd] { Ok[n] => {}, Err[e] => { return Err[DbError.Io]; }, };
        };
        return Ok[0];
    }

    op close[self: inout Db] {
        if[self.fd >= 0] {
            file::close[self.fd];
            set self.fd = 0 - 1;
        };
        if[self.lock_fd >= 0] {
            match file::unlock[self.lock_fd] { Ok[n] => {}, Err[e] => {}, };
            file::close[self.lock_fd];
            set self.lock_fd = 0 - 1;
        };
        over[i = 0 until self.entries.count[]] {
            mut e = self.entries.get[i];
            e.key.release[];
            e.val.release[];
        };
        self.entries.deinit[];
        self.pending.release[];
        self.path.release[];
        mut z: array[u8, 32];
        set self.key = z;
    }
}

// ---- header and keys -----------------------------------------------------

func derive[password: str, salt: slice[u8], kdf: Kdf, out: mut slice[u8]] return[bool] {
    expr p = argon2::Params[variant = argon2::Variant.Id, t = kdf.t, m = kdf.m, lanes = 1];
    match argon2::hash[
        p,
        password as slice[u8],
        salt,
        "" as slice[u8],
        "" as slice[u8],
        out,
        heap::default_allocator[],
    ] {
        Ok[n] => { return true; },
        Err[e] => { return false; },
    };
}

// the 16-byte key check: GCM's tag over nothing, under a fixed nonce
private func key_check[key: slice[u8], out: mut slice[u8]] return[bool] {
    mut nonce: array[u8, 12];
    match gcm::new[key] {
        Ok[g] => {
            match g.seal[nonce[..], "sigma-db-key" as slice[u8], "" as slice[u8], out] {
                Ok[n] => { return true; },
                Err[e] => {},
            };
        },
        Err[e] => {},
    };
    return false;
}

// magic 8 | flags 4 | kdf t 4 | kdf m 4 | reserved 12 | salt 16 | check 16
private func header_bytes[
    b: inout text::builder,
    sealed: bool,
    salt: slice[u8],
    kdf: Kdf,
    key: slice[u8],
] return[bool] {
    mut flags: i64 = 0;
    if[sealed] { set flags = FLAG_SEALED; };
    mut ok = add[b, MAGIC] && put32[b, flags] && put32[b, kdf.t] && put32[b, kdf.m];
    set ok = ok && put32[b, 0] && put32[b, 0] && put32[b, 0];
    mut check: array[u8, 16];
    if[sealed] {
        set ok = ok && add[b, salt as str] && key_check[key, check[..]];
    } else {
        mut z: array[u8, 16];
        set ok = ok && add[b, z[..] as str];
    };
    return ok && add[b, check[..] as str];
}

private func sync_dir[p: str] {
    mut d = path::dirname[p];
    if[d.len == 0] {
        set d = ".";
    };
    match dir::open_dir[d] {
        Ok[fd] => {
            match file::sync_all[fd] { Ok[n] => {}, Err[e] => {}, };
            file::close[fd];
        },
        Err[e] => {},
    };
}

// ---- opening -------------------------------------------------------------

func open[p: str] return[Db!DbError] {
    return open_with[p, "", false, default_kdf[]];
}

// a sealed store; created with `kdf` when the file is new
func open_sealed[p: str, password: str, kdf: Kdf] return[Db!DbError] {
    return open_with[p, password, true, kdf];
}

private func open_with[p: str, password: str, sealed: bool, kdf: Kdf] return[Db!DbError] {
    expr a = heap::default_allocator[];
    mut db = Db[
        path = text::builder_new[a],
        fd = 0 - 1,
        lock_fd = 0 - 1,
        size = 0,
        entries = vector_new[Entry][a],
        index = stringmap::stringmap[slots = 0, cap = 0, len = 0],
        live = 0,
        pending = text::builder_new[a],
        in_txn = false,
        sealed = sealed,
        key = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        salt = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        kdf = kdf,
        dead = 0,
    ];
    if[!add[db.path, p]] {
        db.close[];
        return Err[DbError.OutOfMemory];
    };

    // the writer lock
    mut lp = text::builder_new[a];
    if[!add[lp, p] || !add[lp, ".lock"]] {
        lp.release[];
        db.close[];
        return Err[DbError.OutOfMemory];
    };
    mut lo = file::open_options[];
    lo.read[true];
    lo.write[true];
    lo.create[true];
    lo.permissions[384];
    match file::open_with[lp.as_str[], lo] {
        Ok[fd] => { set db.lock_fd = fd; },
        Err[e] => {
            lp.release[];
            db.close[];
            return Err[DbError.Io];
        },
    };
    lp.release[];
    match file::try_lock_exclusive[db.lock_fd] {
        Ok[n] => {},
        Err[e] => {
            db.close[];
            return Err[DbError.Locked];
        },
    };

    mut o = file::open_options[];
    o.read[true];
    o.write[true];
    o.create[true];
    o.permissions[384];
    match file::open_with[p, o] {
        Ok[fd] => { set db.fd = fd; },
        Err[e] => {
            db.close[];
            return Err[DbError.Io];
        },
    };
    mut log: str = "";
    mut owned    = false;
    match file::read_all[db.fd] {
        Ok[s] => {
            set log   = s;
            set owned = true;
        },
        Err[e] => {
            db.close[];
            return Err[DbError.Io];
        },
    };
    expr r = db.init_from[log, password];
    if[owned] {
        text::free[log];
    };
    match r {
        Ok[n] => { return Ok[db]; },
        Err[e] => {
            db.close[];
            return Err[e];
        },
    };
}
