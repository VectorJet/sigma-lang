/*
 * std/git/index — a reader for git's index file (.git/index, the staging
 * area), for fast repository-aware file listing and change detection: the
 * tracked paths, their blob ids, modes and the stat data git compares with
 * the work tree.
 *
 *   mut ix = index::open[".git/index"]?;
 *   over[i = 0 until ix.count[]] {
 *       expr e = ix.entry[i];                // index::Entry: mode, size, mtime, stage ...
 *       io::print[ix.name[i], "\n"];         // path, '/'-separated, repo-relative
 *   };
 *   expr k = ix.find["src/main.sig"];        // binary search: entry index or -1
 *   mut hex: array[u8, 64];
 *   expr n = ix.oid_hex[k, hex[..]];         // "e69de29b..." (n = 40, or 64)
 *   ix.deinit[];
 *
 * Versions 2, 3 (extended flags) and 4 (prefix-compressed paths) are read;
 * the trailing checksum is verified (SHA-1, or SHA-256 for repositories with
 * objectformat sha256: pass HASH_SHA256 to open_with). Optional extensions
 * (TREE, REUC, UNTR, FSMN, EOIE, IEOT ...) are skipped; a split index
 * ("link") or a sparse index ("sdir") is refused as Unsupported, since its
 * entry list alone is not the whole index. Entries stay in index order:
 * by path bytes, then stage (0 merged, 1-3 conflict sides).
 */
mode[functional];

use[std::alloc::heap];
use[std::core::strings];
use[std::collections::vector];
use[std::collections::text];
use[std::crypto::sha1];
use[std::crypto::sha2];
use[std::fs::file];
use[std::fs::error as fserror];

const HASH_SHA1: i64   = 20;
const HASH_SHA256: i64 = 32;

// mode values
const MODE_FILE: i64    = 33188; // 0100644
const MODE_EXEC: i64    = 33261; // 0100755
const MODE_SYMLINK: i64 = 40960; // 0120000
const MODE_GITLINK: i64 = 57344; // 0160000 (a submodule commit)

// flag bits
const FLAG_ASSUME_VALID: i64  = 32768; // 0x8000
const FLAG_SKIP_WORKTREE: i64 = 16384; // extended 0x4000
const FLAG_INTENT_TO_ADD: i64 = 8192;  // extended 0x2000

store[enum] IndexError {
    Io,
    NotAnIndex, // no "DIRC" signature
    BadVersion,
    Truncated,
    Corrupt,
    BadChecksum,
    Unsupported, // split or sparse index
    OutOfMemory,
}

store Entry {
    ctime_s:  i64;
    ctime_ns: i64;
    mtime_s:  i64;
    mtime_ns: i64;
    dev:      i64;
    ino:      i64;
    mode:     i64;
    uid:      i64;
    gid:      i64;
    size:     i64; // low 32 bits of the file size, as git stores it
    stage:    i64; // 0 normal, 1 base, 2 ours, 3 theirs
    flags:    i64; // FLAG_* bits (assume-valid, and extended ones on v3+)
    name_off: i64;
    name_len: i64;
}

store index {
    mut version:  i64;
    mut hash_len: i64;
    mut entries:  vector::vector[Entry];
    mut names:    text::builder;
    mut oids:     vector::vector[u8];
    mut has_tree: bool; // a cache-tree (TREE) extension was present

    op count[self: index] return[i64] {
        return self.entries.count[];
    }

    op entry[self: index, i: i64] return[Entry] {
        return self.entries.get[i];
    }

    // entry i's path (a view into the index; valid until deinit)
    op name[self: index, i: i64] return[str from self] {
        expr e = self.entries.get[i];
        @unsafe {
            return self.names.text[][e.name_off until e.name_off + e.name_len] as str;
        };
    }

    // entry i's object id, raw (hash_len bytes) into out; the length
    op oid[self: index, i: i64, out: mut slice[u8]] return[i64] {
        expr h = self.hash_len;
        over[k = 0 until h] {
            set out[k] = self.oids.get[i * h + k];
        };
        return h;
    }

    // entry i's object id as lowercase hex into out (2 * hash_len bytes)
    op oid_hex[self: index, i: i64, out: mut slice[u8]] return[i64] {
        expr h      = self.hash_len;
        expr digits = "0123456789abcdef";
        over[k = 0 until h] {
            expr b             = self.oids.get[i * h + k] as i64;
            set out[2 * k]     = digits[b >> 4];
            set out[2 * k + 1] = digits[b & 15];
        };
        return 2 * h;
    }

    // the first entry (lowest stage) for path, or -1
    op find[self: index, path: str] return[i64] {
        mut lo = 0;
        mut hi = self.entries.count[];
        limit[lo < hi] {
            expr mid = (lo + hi) / 2;
            if[strings::compare[self.name[mid], path] < 0] {
                set lo = mid + 1;
            } else {
                set hi = mid;
            };
        };
        if[lo < self.entries.count[] && strings::equal[self.name[lo], path]] {
            return lo;
        };
        return -1;
    }

    // does any path have a conflict stage (1-3)?
    op has_conflicts[self: index] return[bool] {
        over[i = 0 until self.entries.count[]] {
            if[self.entries.get[i].stage != 0] {
                return true;
            };
        };
        return false;
    }

    op deinit[self: inout index] {
        self.entries.deinit[];
        self.names.release[];
        self.oids.deinit[];
    }
}

private func be32[d: str, at: i64] return[i64] {
    return ((d[at] as i64) << 24) | ((d[at + 1] as i64) << 16) | ((d[at + 2] as i64) << 8) | (d[at + 3] as i64);
}

private func be16[d: str, at: i64] return[i64] {
    return ((d[at] as i64) << 8) | (d[at + 1] as i64);
}

// an empty index for hash_len (HASH_SHA1 or HASH_SHA256) bytes per object id
func new[hash_len: i64] return[index] {
    return index[
        version = 0,
        hash_len = hash_len,
        entries = vector::vector_new[Entry][heap::default_allocator[]],
        names = text::builder_new[heap::default_allocator[]],
        oids = vector::vector_new[u8][heap::default_allocator[]],
        has_tree = false,
    ];
}

// the index in d (a whole index file); its own copy of everything
func parse[d: noescape str, hash_len: i64] return[index!IndexError] {
    mut ix = new[hash_len];
    match load_into[ix, d] {
        Ok[_] => { return Ok[ix]; },
        Err[e] => {
            ix.deinit[];
            return Err[e];
        },
    };
}

// d into ix (made by new[], empty); the entry count
func load_into[ix: inout index, d: noescape str] return[i64!IndexError] {
    expr hash_len = ix.hash_len;
    expr n        = strings::len[d];
    if[n < 12 + hash_len] {
        return Err[IndexError.Truncated];
    };
    if[d[0] != 68 || d[1] != 73 || d[2] != 82 || d[3] != 67] {
        return Err[IndexError.NotAnIndex];
    };
    expr version = be32[d, 4];
    if[version < 2 || version > 4] {
        return Err[IndexError.BadVersion];
    };
    expr body = n - hash_len;
    // the checksum over everything before it
    mut sum: array[u8, 32];
    if[hash_len == HASH_SHA1] {
        mut h = sha1::sha1_new[];
        h.update[d[0 until body] as slice[u8]];
        h.final[sum[..]];
    } else {
        mut h = sha2::sha256_new[];
        h.update[d[0 until body] as slice[u8]];
        h.final[sum[..]];
    };
    mut zero = true;
    over[k = 0 until hash_len] {
        if[d[body + k] != 0] {
            set zero = false;
        };
    };
    // an all-zero trailer is index.skipHash: not checked
    if[!zero] {
        over[k = 0 until hash_len] {
            if[sum[k] != d[body + k]] {
                return Err[IndexError.BadChecksum];
            };
        };
    };
    expr count     = be32[d, 8];
    set ix.version = version;
    return fill[ix, d, body, count];
}

private func fill[ix: inout index, d: noescape str, body: i64, count: i64] return[i64!IndexError] {
    expr h       = ix.hash_len;
    expr fixed   = 40 + h + 2; // stat data, oid, flags
    mut at       = 12;
    mut prev_off = 0;
    mut prev_len = 0;
    match ix.entries.reserve[count] {
        Ok[_] => {},
        Err[e] => { return Err[IndexError.OutOfMemory]; },
    };
    over[i = 0 until count] {
        expr start = at;
        if[at + fixed > body] {
            return Err[IndexError.Truncated];
        };
        expr fl = be16[d, at + 40 + h];
        mut ext = 0;
        set at += fixed;
        if[(fl & 16384) != 0] {
            if[ix.version < 3 || at + 2 > body] {
                return Err[IndexError.Corrupt];
            };
            set ext = be16[d, at];
            set at += 2;
        };
        expr noff = ix.names.count[];
        mut nlen  = 0;
        if[ix.version == 4] {
            // varint: bytes to drop from the previous path, then a NUL-terminated suffix
            mut strip = 0;
            mut first = true;
            limit {
                if[at >= body] {
                    return Err[IndexError.Truncated];
                };
                expr c = d[at] as i64;
                set at += 1;
                if[first] {
                    set strip = c & 127;
                    set first = false;
                } else {
                    set strip = ((strip + 1) << 7) | (c & 127);
                };
                if[(c & 128) == 0] {
                    break;
                };
                if[strip > 4096] {
                    return Err[IndexError.Corrupt];
                };
            };
            if[strip > prev_len] {
                return Err[IndexError.Corrupt];
            };
            mut e = at;
            limit[e < body && d[e] != 0] {
                set e += 1;
            };
            if[e >= body] {
                return Err[IndexError.Truncated];
            };
            // previous path's kept prefix, then the suffix
            expr keep = prev_len - strip;
            if[keep > 0] {
                mut tmp: array[u8, 4096];
                if[keep > 4096] {
                    return Err[IndexError.Corrupt];
                };
                @unsafe {
                    expr pv = ix.names.text[][prev_off until prev_off + keep] as str;
                    over[k = 0 until keep] {
                        set tmp[k] = pv[k];
                    };
                };
                append[ix, tmp[0 until keep] as str]?;
            };
            append[ix, d[at until e] as str]?;
            set nlen = keep + (e - at);
            set at   = e + 1;
        } else {
            mut e = at;
            limit[e < body && d[e] != 0] {
                set e += 1;
            };
            if[e >= body] {
                return Err[IndexError.Truncated];
            };
            append[ix, d[at until e] as str]?;
            set nlen = e - at;
            // 1..8 NULs pad the entry to a multiple of 8 bytes
            expr used = e - start;
            set at    = start + ((used + 8) / 8) * 8;
            if[at > body] {
                return Err[IndexError.Truncated];
            };
        };
        over[k = 0 until h] {
            match ix.oids.push[d[start + 40 + k]] {
                Ok[_] => {},
                Err[e] => { return Err[IndexError.OutOfMemory]; },
            };
        };
        mut flags = fl & FLAG_ASSUME_VALID;
        if[(ext & 16384) != 0] { set flags = flags | FLAG_SKIP_WORKTREE; };
        if[(ext & 8192) != 0] { set flags = flags | FLAG_INTENT_TO_ADD; };
        expr en = Entry[
            ctime_s = be32[d, start],
            ctime_ns = be32[d, start + 4],
            mtime_s = be32[d, start + 8],
            mtime_ns = be32[d, start + 12],
            dev = be32[d, start + 16],
            ino = be32[d, start + 20],
            mode = be32[d, start + 24],
            uid = be32[d, start + 28],
            gid = be32[d, start + 32],
            size = be32[d, start + 36],
            stage = (fl >> 12) & 3,
            flags = flags,
            name_off = noff,
            name_len = nlen,
        ];
        match ix.entries.push[en] {
            Ok[_] => {},
            Err[e] => { return Err[IndexError.OutOfMemory]; },
        };
        set prev_off = noff;
        set prev_len = nlen;
    };
    // extensions: 4-byte signature, 4-byte size, data
    limit[at + 8 <= body] {
        expr sz = be32[d, at + 4];
        if[at + 8 + sz > body] {
            return Err[IndexError.Corrupt];
        };
        expr sig = d[at until at + 4] as str;
        if[strings::equal[sig, "link"] || strings::equal[sig, "sdir"]] {
            return Err[IndexError.Unsupported];
        };
        if[strings::equal[sig, "TREE"]] {
            set ix.has_tree = true;
        };
        // an uppercase first letter marks an optional extension; others are required
        if[d[at] < 65 || d[at] > 90] {
            return Err[IndexError.Unsupported];
        };
        set at += 8 + sz;
    };
    if[at != body] {
        return Err[IndexError.Corrupt];
    };
    return Ok[count];
}

private func append[ix: inout index, s: str] return[i64!IndexError] {
    match ix.names.append[s] {
        Ok[_] => { return Ok[0]; },
        Err[e] => { return Err[IndexError.OutOfMemory]; },
    };
}

func open_with[path: str, hash_len: i64] return[index!IndexError] {
    match file::load[path] {
        Ok[data] => {
            mut ix  = new[hash_len];
            mut err = IndexError.Io;
            mut ok  = false;
            match load_into[ix, data[..]] {
                Ok[_] => { set ok = true; },
                Err[e] => { set err = e; },
            };
            text::free[data];
            if[ok] {
                return Ok[ix];
            };
            ix.deinit[];
            return Err[err];
        },
        Err[e] => {
            if[e == fserror::IOError.OutOfMemory] {
                return Err[IndexError.OutOfMemory];
            };
            return Err[IndexError.Io];
        },
    };
}

// a SHA-1 repository's index file
func open[path: str] return[index!IndexError] {
    return open_with[path, HASH_SHA1];
}
