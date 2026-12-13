/*
 * std/io/reader — the reader interface (libsig io), the input counterpart of
 * writer: a context plus a function pointer.
 *
 *   read_fn[impl, buf, len] -> bytes read (0 at end of input), or -errno
 *
 * Sources provided here: a file descriptor (built on io::read) and a memory
 * range. buffered.sig layers a buffer over any reader, which is what line
 * and byte reads want.
 */

mode[functional];

use[std::io::fd];
use[std::core::errors];
use[std::core::bytes];

store reader {
    mut impl:    i64;
    mut read_fn: func[i64, i64, i64] return[i64];

    // one read call: bytes read (0 = end of input), or an error
    op read_some[self: reader, buf: i64, len: i64] return[i64!errors::CoreError] {
        return errors::check_syscall[self.read_fn[self.impl, buf, len]];
    }

    // fill len bytes or stop at end of input: the bytes read
    op read_full[self: reader, buf: i64, len: i64] return[i64!errors::CoreError] {
        mut done: i64 = 0;
        limit[done < len] {
            expr n = self.read_some[buf + done, len - done]?;
            if[n == 0] {
                return Ok[done];
            };
            set done += n;
        };
        return Ok[done];
    }

    // exactly len bytes, or EndOfStream
    op read_exact[self: reader, buf: i64, len: i64] return[i64!errors::CoreError] {
        expr n = self.read_full[buf, len]?;
        if[n < len] {
            return Err[errors::CoreError.EndOfStream];
        };
        return Ok[n];
    }

    // discard n bytes (fewer at end of input): the bytes skipped
    op skip[self: reader, n: i64] return[i64!errors::CoreError] {
        @unsafe {
            mut scratch: array[u8, 64];
            mut left = n;
            limit[left > 0] {
                mut k: i64 = 64;
                if[left < k] {
                    set k = left;
                };
                expr got = self.read_some[bitcast[addr[scratch[0]], i64], k]?;
                if[got == 0] {
                    return Ok[n - left];
                };
                set left -= got;
            };
            return Ok[n];
        };
    }
}

func reader_new[impl: i64, read_fn: func[i64, i64, i64] return[i64]] return[reader] {
    return reader[impl = impl, read_fn = read_fn];
}

// ---- file descriptors -----------------------------------------------------------------------

// unsafe: integer address parameter 'impl' has no typed provenance
internal @unsafe func fd_read[impl: i64, buf: i64, len: i64] return[i64] {
    return fd::read_addr[impl, bitcast[buf, ptr[u8]], len];
}

func fd_reader[fd: i64] return[reader] {
    return reader_new[fd, fd_read];
}

func stdin[] return[reader] {
    return fd_reader[0];
}

// ---- a memory range ---------------------------------------------------------------------------------------

// Reads the len bytes at buf once, front to back. The source must not move
// while its reader is in use.
store source {
    mut buf: i64;
    mut len: i64;
    mut pos: i64;

    op remaining[self: noescape ptr[source]] return[i64] {
        return self.len - self.pos;
    }

    op rewind[self: noescape ptr[source]] {
        set self.pos = 0;
    }
}

func source_new[buf: i64, len: i64] return[source] {
    return source[buf = buf, len = len, pos = 0];
}

private @unsafe func source_read[impl: i64, buf: i64, len: i64] return[i64] {
    expr s = bitcast[impl, ptr[source]];
    mut n  = len;
    if[s.pos + n > s.len] {
        set n = s.len - s.pos;
    };
    bytes::copy[buf, s.buf + s.pos, n];
    set s.pos += n;
    return n;
}

// The reader of the source at address s (bitcast[ptr, i64]).
func source_reader[s: i64] return[reader] {
    return reader_new[s, source_read];
}
