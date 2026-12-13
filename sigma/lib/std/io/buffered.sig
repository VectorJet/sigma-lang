/*
 * std/io/buffered — buffering over any writer or reader (libsig io).
 *
 * Both take their buffer from the caller (an address and a capacity), so
 * they allocate nothing and work in freestanding programs; the *_alloc
 * constructors in std/io/format.sig-style callers can take it from any
 * allocator. A buffered value is itself a writer/reader (bufw_writer,
 * bufr_reader), so it plugs into everything that takes one, format
 * included. Not thread-safe; the value must not move while those views
 * are in use (their context is its address).
 */

mode[functional];

use[std::core::errors];
use[std::core::bytes];
use[std::io::writer];
use[std::io::reader];
use[std::io::fd];

// ---- output -----------------------------------------------------------------------------------

store bufw {
    mut inner: writer::writer;
    mut buf:   i64;
    mut cap:   i64;
    mut len:   i64;

    // bytes waiting in the buffer
    op pending[self: noescape ptr[bufw]] return[i64] {
        return self.len;
    }

    // push the buffer to the inner writer
    op flush[self: noescape ptr[bufw]] return[i64!errors::CoreError] {
        expr n = self.len;
        if[n == 0] {
            return Ok[0];
        };
        self.inner.write_all[self.buf, n]?;
        set self.len = 0;
        return Ok[n];
    }

    // all of src, buffered
    op write_bytes[self: noescape ptr[bufw], src: slice[u8]] return[i64!errors::CoreError] {
        if[src.len == 0] {
            return Ok[0];
        };
        @unsafe {
            expr n = self.write_bytes_addr[bitcast[addr[src[0]], i64], src.len as i64]?;
            return Ok[n];
        };
    }

    // n bytes from src: into the buffer, flushing first when they do not fit;
    // a write at least as big as the buffer goes straight through
    // unsafe: integer address parameter 'src' has no typed provenance
    private @unsafe op write_bytes_addr[self: noescape ptr[bufw], src: i64, n: i64] return[i64!errors::CoreError] {
        if[self.len + n > self.cap] {
            self.flush[]?;
        };
        if[n >= self.cap] {
            return self.inner.write_all[src, n];
        };
        bytes::copy[self.buf + self.len, src, n];
        set self.len += n;
        return Ok[n];
    }

    op write_str[self: noescape ptr[bufw], s: str] return[i64!errors::CoreError] {
        @unsafe {
            expr n = self.write_bytes_addr[bitcast[s.data, i64], s.len as i64]?;
            return Ok[n];
        };
    }
}

// buffer the cap bytes at buf in front of inner
func bufw_new[inner: writer::writer, buf: i64, cap: i64] return[bufw] {
    return bufw[inner = inner, buf = buf, cap = cap, len = 0];
}

// buffer the cap bytes at buf in front of inner, from a typed byte pointer
func bufw_new_at[inner: writer::writer, buf: noescape ptr[u8], cap: i64] return[bufw] {
    @unsafe {
        return bufw_new[inner, bitcast[buf, i64], cap];
    };
}

private @unsafe func bufw_write[impl: i64, src: i64, n: i64] return[i64] {
    match bufw_put[bitcast[impl, ptr[bufw]], src, n] {
        Ok[k] => { return k; },
        Err[e] => { return 0 - errors::EIO; },
    };
}

private @unsafe func bufw_put[b: noescape ptr[bufw], src: i64, n: i64] return[i64!errors::CoreError] {
    return b.write_bytes_addr[src, n];
}

// The writer of the buffered writer at address b (bitcast[ptr, i64]).
func bufw_writer[b: i64] return[writer::writer] {
    return writer::writer_new[b, bufw_write];
}

// The writer of the buffered writer b, for callers that hold its address and
// would otherwise need bitcast to get the integer form. The value must not
// move while the writer is in use.
func bufw_writer_of[b: noescape ptr[bufw]] return[writer::writer] {
    @unsafe {
        return writer::writer_new[bitcast[b, i64], bufw_write];
    };
}

// ---- input --------------------------------------------------------------------------------------

store bufr {
    mut inner: reader::reader;
    mut buf:   i64;
    mut cap:   i64;
    mut pos:   i64;
    mut len:   i64;

    // bytes buffered and not yet consumed
    op available[self: noescape ptr[bufr]] return[i64] {
        return self.len - self.pos;
    }

    // refill an empty buffer: the bytes now buffered, 0 at end of input
    op fill[self: noescape ptr[bufr]] return[i64!errors::CoreError] {
        if[self.pos < self.len] {
            return Ok[self.len - self.pos];
        };
        expr n       = self.inner.read_some[self.buf, self.cap]?;
        set self.pos = 0;
        set self.len = n;
        return Ok[n];
    }

    // the next byte (0..255) without consuming it, or -1 at end of input
    op peek_byte[self: noescape ptr[bufr]] return[i64!errors::CoreError] {
        @unsafe {
            expr n = self.fill[]?;
            if[n == 0] {
                return Ok[0 - 1];
            };
            return Ok[deref[bitcast[self.buf + self.pos, rawptr], u8] as i64];
        };
    }

    op read_byte[self: noescape ptr[bufr]] return[i64!errors::CoreError] {
        expr c = self.peek_byte[]?;
        if[c >= 0] {
            set self.pos += 1;
        };
        return Ok[c];
    }

    // up to buf.len bytes
    op read_bytes[self: noescape ptr[bufr], buf: mut slice[u8]] return[i64!errors::CoreError] {
        if[buf.len == 0] {
            return Ok[0];
        };
        @unsafe {
            expr n = self.read_bytes_addr[bitcast[addr[buf[0]], i64], buf.len as i64]?;
            return Ok[n];
        };
    }

    // bytes up to (not including) delim, at most buf.len; the delimiter is consumed
    op read_until[self: noescape ptr[bufr], buf: mut slice[u8], delim: u8] return[i64!errors::CoreError] {
        if[buf.len == 0] {
            return Ok[0];
        };
        @unsafe {
            expr n = self.read_until_addr[bitcast[addr[buf[0]], i64], buf.len as i64, delim]?;
            return Ok[n];
        };
    }

    // one line without its newline; -1 at the end of input
    op read_line[self: noescape ptr[bufr], buf: mut slice[u8]] return[i64!errors::CoreError] {
        if[buf.len == 0] {
            return Ok[0];
        };
        @unsafe {
            expr n = self.read_line_addr[bitcast[addr[buf[0]], i64], buf.len as i64]?;
            return Ok[n];
        };
    }

    // up to n bytes into dst: from the buffer, or directly when the buffer is
    // empty and the request is at least as big; 0 at end of input
    // unsafe: integer address parameter 'dst' has no typed provenance
    private @unsafe op read_bytes_addr[self: noescape ptr[bufr], dst: i64, n: i64] return[i64!errors::CoreError] {
        if[self.pos == self.len && n >= self.cap] {
            return self.inner.read_some[dst, n];
        };
        expr have = self.fill[]?;
        if[have == 0] {
            return Ok[0];
        };
        mut k = n;
        if[have < k] {
            set k = have;
        };
        bytes::copy[dst, self.buf + self.pos, k];
        set self.pos += k;
        return Ok[k];
    }

    // bytes up to delim (consumed, not stored) or until dst's cap is full:
    // the bytes stored, or -1 when the input was already at its end
    // unsafe: integer address parameter 'dst' has no typed provenance
    private @unsafe op read_until_addr[
        self: noescape ptr[bufr],
        dst: i64,
        cap: i64,
        delim: u8,
    ] return[i64!errors::CoreError] {
        mut n: i64   = 0;
        mut any_read = false;
        limit[n < cap] {
            expr c = self.read_byte[]?;
            if[c < 0] {
                break;
            };
            set any_read = true;
            if[c == (delim as i64)] {
                return Ok[n];
            };
            set deref[bitcast[dst + n, rawptr], u8] = c as u8;
            set n += 1;
        };
        if[!any_read] {
            return Ok[0 - 1];
        };
        return Ok[n];
    }

    // one line without its '\n'; -1 at the end of input
    // unsafe: integer address parameter 'dst' has no typed provenance
    internal @unsafe op read_line_addr[self: noescape ptr[bufr], dst: i64, cap: i64] return[i64!errors::CoreError] {
        expr n = self.read_until_addr[dst, cap, 10]?;
        return Ok[n];
    }
}

// buffer the cap bytes at buf behind inner
func bufr_new[inner: reader::reader, buf: i64, cap: i64] return[bufr] {
    return bufr[inner = inner, buf = buf, cap = cap, pos = 0, len = 0];
}

private @unsafe func bufr_read[impl: i64, dst: i64, n: i64] return[i64] {
    match bufr_get[bitcast[impl, ptr[bufr]], dst, n] {
        Ok[k] => { return k; },
        Err[e] => { return 0 - errors::EIO; },
    };
}

private @unsafe func bufr_get[b: noescape ptr[bufr], dst: i64, n: i64] return[i64!errors::CoreError] {
    return b.read_bytes_addr[dst, n];
}

// The reader of the buffered reader at address b (bitcast[ptr, i64]).
func bufr_reader[b: i64] return[reader::reader] {
    return reader::reader_new[b, bufr_read];
}

/*
 * ---- self-contained buffered streams on a descriptor -------------------------------------------------
 * bufw / bufr above take their buffer from the caller; these two carry a 4 KiB
 * one inside the store, which is simpler when the stream is a local
 * (book 25.5.2).
 */

// buffered output (book 25.5.2): bytes collect in the store and reach the
// file descriptor when the buffer fills or on flush
store buf_writer {
    fd:       i64;
    mut len:  i64;
    mut data: array[u8, 4096];

    op write[self: buf_writer, s: str] {
        mut i: u64 = 0;
        limit[i < s.len][i += 1] {
            if[self.len == 4096] {
                self.flush[];
            };
            set self.data[self.len] = s[i];
            set self.len += 1;
        };
    }

    op flush[self: buf_writer] {
        @unsafe {
            if[self.len > 0] {
                fd::write_addr[self.fd, addr[self.data[0]], self.len];
                set self.len = 0;
            };
        };
    }
}

// buffered input: one read fills the buffer, bytes are handed out from it
store buf_reader {
    fd:       i64;
    mut pos:  i64;
    mut len:  i64;
    mut data: array[u8, 4096];

    // the next byte, or -1 at end of input
    op read_byte[self: buf_reader] return[i64] {
        @unsafe {
            if[self.pos == self.len] {
                expr n = fd::read_addr[self.fd, addr[self.data[0]], 4096];
                if[n <= 0] {
                    return 0 - 1;
                };
                set self.pos = 0;
                set self.len = n;
            };
            expr c = self.data[self.pos] as i64;
            set self.pos += 1;
            return c;
        };
    }

    // one line into buf (without its newline), at most buf.len bytes; the
    // number of bytes, or -1 at end of input
    op read_line[self: buf_reader, buf: mut slice[u8]] return[i64] {
        mut n: i64 = 0;
        limit[n < (buf.len as i64)] {
            expr c = self.read_byte[];
            if[c < 0] {
                if[n == 0] {
                    return 0 - 1;
                };
                break;
            };
            if[c == 10] {
                break;
            };
            set buf[n] = c as u8;
            set n += 1;
        };
        return n;
    }
}
