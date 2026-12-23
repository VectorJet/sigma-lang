/*
 * std/io/writer — the writer interface (libsig io; after Zig's std.Io.Writer
 * and Rust's io::Write, built the way alloc/allocator is: a context plus a
 * function pointer, so any sink is a writer and nothing is global).
 *
 *   write_fn[impl, buf, len] -> bytes written (may be short), or -errno
 *
 * Addresses are i64, as everywhere in libsig. Errors are core::CoreError.
 * Sinks provided here: a file descriptor (built on io::write), a growing
 * text builder, a fixed memory buffer, and a discarding sink. buffered.sig layers a buffer over
 * any writer.
 */

mode[functional];

use[std::io::fd];
use[std::core::errors];
use[std::core::bytes];
use[std::collections::text];

store writer {
    mut impl:     i64;
    mut write_fn: func[i64, i64, i64] return[i64];

    // one write call: bytes written (possibly fewer than len), or an error
    op write_some[self: writer, buf: i64, len: i64] return[i64!errors::CoreError] {
        return errors::check_syscall[self.write_fn[self.impl, buf, len]];
    }

    // all len bytes, looping over short writes
    op write_all[self: writer, buf: i64, len: i64] return[i64!errors::CoreError] {
        // formatting writes many small pieces, mostly to memory: a text
        // builder with room for this one takes it with no call through the
        // pointer (Zig's Writer shows its buffer for the same reason)
        @unsafe {
            if[bitcast[self.write_fn, i64] == bitcast[text_write, i64]] {
                expr b = bitcast[self.impl, ptr[text::builder]];
                if[b.append_fits[buf, len]] {
                    return Ok[len];
                };
            };
        };
        return self.write_loop[buf, len];
    }

    // Where the next n bytes go when the sink is memory with room for them,
    // else 0: digits are made there, not made elsewhere and copied. took
    // says how many were written.
    // unsafe: the address is good until the next write
    internal @unsafe op room[self: writer, n: i64] return[i64] {
        if[bitcast[self.write_fn, i64] != bitcast[text_write, i64]] {
            return 0;
        };
        expr b = bitcast[self.impl, ptr[text::builder]];
        return b.room[n];
    }

    // unsafe: only after room gave an address, with n bytes written there
    internal @unsafe op took[self: writer, n: i64] {
        expr b = bitcast[self.impl, ptr[text::builder]];
        b.took[n];
    }

    private op write_loop[self: writer, buf: i64, len: i64] return[i64!errors::CoreError] {
        mut done: i64 = 0;
        limit[done < len] {
            expr n = self.write_some[buf + done, len - done]?;
            if[n == 0] {
                return Err[errors::CoreError.Io];
            };
            set done += n;
        };
        return Ok[done];
    }

    op write_str[self: writer, s: str] return[i64!errors::CoreError] {
        @unsafe {
            return self.write_all[bitcast[s.data, i64], s.len as i64];
        };
    }

    op write_byte[self: writer, c: u8] return[i64!errors::CoreError] {
        @unsafe {
            mut one: array[u8, 1] = [c];
            return self.write_all[bitcast[addr[one[0]], i64], 1];
        };
    }

    // n copies of byte c
    op repeat[self: writer, c: u8, n: i64] return[i64!errors::CoreError] {
        @unsafe {
            mut chunk: array[u8, 32];
            bytes::fill[bitcast[addr[chunk[0]], i64], c, 32];
            mut left = n;
            limit[left > 0] {
                mut k: i64 = 32;
                if[left < k] {
                    set k = left;
                };
                self.write_all[bitcast[addr[chunk[0]], i64], k]?;
                set left -= k;
            };
            return Ok[n];
        };
    }
}

func writer_new[impl: i64, write_fn: func[i64, i64, i64] return[i64]] return[writer] {
    return writer[impl = impl, write_fn = write_fn];
}

// ---- file descriptors -----------------------------------------------------------------------

// unsafe: integer address parameter 'impl' has no typed provenance
internal @unsafe func fd_write[impl: i64, buf: i64, len: i64] return[i64] {
    return fd::write_addr[impl, bitcast[buf, ptr[u8]], len];
}

func fd_writer[fd: i64] return[writer] {
    return writer_new[fd, fd_write];
}

func stdout[] return[writer] {
    return fd_writer[1];
}

func stderr[] return[writer] {
    return fd_writer[2];
}

// ---- a text builder ---------------------------------------------------------------------------------

private @unsafe func text_write[impl: i64, buf: i64, len: i64] return[i64] {
    expr b = bitcast[impl, ptr[text::builder]];
    match b.append[view[bitcast[buf, ptr[u8]], len] as str] {
        Ok[_] => { return len; },
        Err[e] => { return 0 - errors::ENOMEM; },
    };
}

// Appends to the builder b, which must stay where it is while the writer is
// in use (the writer's context is its address). A failed allocation is an
// OutOfMemory error.
func text_writer[b: noescape ptr[text::builder]] return[writer] {
    @unsafe {
        return writer_new[bitcast[b, i64], text_write];
    };
}

// ---- a fixed memory buffer ---------------------------------------------------------------------------

// Collects bytes into buf (cap bytes). A write that does not fit is cut
// short, so write_all reports the failure. The sink must not move while its
// writer is in use (the writer's context is its address).
store sink {
    mut buf: i64;
    mut cap: i64;
    mut len: i64;

    op used[self: noescape ptr[sink]] return[i64] {
        return self.len;
    }

    op clear[self: noescape ptr[sink]] {
        set self.len = 0;
    }

    // the collected text (a view of the buffer)
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op text[self: noescape ptr[sink]] return[str] {
        return view[bitcast[self.buf, ptr[u8]], self.len] as str;
    }
}

func sink_new[buf: i64, cap: i64] return[sink] {
    return sink[buf = buf, cap = cap, len = 0];
}

private @unsafe func sink_write[impl: i64, buf: i64, len: i64] return[i64] {
    expr s = bitcast[impl, ptr[sink]];
    mut n  = len;
    if[s.len + n > s.cap] {
        set n = s.cap - s.len;
    };
    bytes::copy[s.buf + s.len, buf, n];
    set s.len += n;
    return n;
}

// The writer of the sink at address s (bitcast[ptr, i64]).
func sink_writer[s: i64] return[writer] {
    return writer_new[s, sink_write];
}

// ---- discard ------------------------------------------------------------------------------------------------

func null_write[impl: i64, buf: i64, len: i64] return[i64] {
    return len;
}

func null_writer[] return[writer] {
    return writer_new[0, null_write];
}
