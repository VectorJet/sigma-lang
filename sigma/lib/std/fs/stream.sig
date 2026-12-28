/*
 * std/fs/stream — buffered streams, after musl's stdio FILE (src/stdio). A
 * stream is a buffer over four backend functions, as in musl's FILE
 * (f->read / write / seek / close), so one implementation serves a file
 * descriptor, fmemopen's fixed memory and open_memstream's growing memory.
 *
 *   expr f = stream::fopen["/tmp/notes.txt", "r"]?;
 *   expr line = f.getline[]?;               // own str, with its '\n'; "" at end of file
 *   f.fclose[];
 *
 * C conventions where C has them: fgetc / fputc return the byte or -1, fread /
 * fwrite count items, fseek returns 0 or -1; after -1 ask feof / ferror. The
 * open functions return IOError instead of NULL + errno. Modes are fopen's:
 * "r" "w" "a", with "+" (both), "x" (exclusive create), "e" (close-on-exec),
 * "b" accepted and ignored.
 *
 * One buffer serves both directions, as musl's does: writing after reading
 * seeks back over what was read ahead; reading after writing flushes first.
 * setvbuf picks fully buffered (_IOFBF 0), line buffered (_IOLBF 1) or
 * unbuffered (_IONBF 2); a descriptor stream is fully buffered by default.
 * As a writer / reader (as_writer, as_reader) a stream takes part in io/format
 * and everything else that wants one: format::write_i64[f.as_writer[], 42] is fprintf("%ld").
 * Not thread-safe (no flockfile).
 */

mode[functional];

use[std::alloc::heap];
use[std::core::bytes];
use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::syscall::errno];
use[std::io::writer];
use[std::io::reader];
use[std::fs::error];
use[std::fs::file];
use[std::fs::link];

const F_READ: i64   = 1;
const F_WRITE: i64  = 2;
const F_APPEND: i64 = 4;
const F_EOF: i64    = 8;
const F_ERR: i64    = 16;
const F_LINE: i64   = 32;
const F_OWN: i64    = 64;  // the buffer was allocated by the stream
const F_FD: i64     = 128; // the backend is a file descriptor

const IOFBF: i64  = 0;
const IOLBF: i64  = 1;
const IONBF: i64  = 2;
const BUFSIZ: i64 = 4096;

store stream {
    mut handle:   i64; // the backend's context: a descriptor, or a memory block
    mut flags:    i64;
    mut buf:      i64;
    mut bufsz:    i64;
    mut rpos:     i64;                             // unread input is buf[rpos .. rend)
    mut rend:     i64;
    mut wlen:     i64;                             // pending output is buf[0 .. wlen)
    mut unget:    i64;                             // a pushed-back byte, or -1
    mut err_no:   i64;                             // the errno behind the last F_ERR
    mut read_fn:  func[i64, i64, i64] return[i64]; // handle, dst, n -> bytes, 0 at the end, -errno
    mut write_fn: func[i64, i64, i64] return[i64]; // handle, src, n -> bytes written, -errno
    mut seek_fn:  func[i64, i64, i64] return[i64]; // handle, offset, whence -> position, -errno
    mut close_fn: func[i64] return[i64];

    // ---- internals -------------------------------------------------------------------------

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op set_err[self: noescape ptr[stream], e: i64] {
        set self.flags  = self.flags | F_ERR;
        set self.err_no = e;
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op ensure_buf[self: noescape ptr[stream]] return[bool] {
        if[self.buf != 0] {
            return true;
        };
        mut sz = self.bufsz;
        if[sz <= 0] {
            set sz = BUFSIZ;
        };
        match heap::malloc[sz] {
            Ok[p] => {
                set self.buf   = bitcast[p, i64];
                set self.bufsz = sz;
                set self.flags = self.flags | F_OWN;
                return true;
            },
            Err[e] => {
                self.set_err[errno::ENOMEM];
                return false;
            },
        };
    }

    // push pending output to the backend
    op flush_out[self: noescape ptr[stream]] return[bool] {
        @unsafe {
            mut off: i64 = 0;
            limit[off < self.wlen] {
                expr w = self.write_fn[self.handle, self.buf + off, self.wlen - off];
                if[w <= 0] {
                    self.set_err[0 - w];
                    set self.wlen = 0;
                    return false;
                };
                set off += w;
            };
            set self.wlen = 0;
            return true;
        };
    }

    // leave write mode before reading: flush; false if this stream cannot read
    op to_read[self: noescape ptr[stream]] return[bool] {
        @unsafe {
            if[(self.flags & F_READ) == 0] {
                self.set_err[errno::EBADF];
                return false;
            };
            if[self.wlen > 0 && !self.flush_out[]] {
                return false;
            };
            return true;
        };
    }

    // leave read mode before writing: give back what was read ahead
    op to_write[self: noescape ptr[stream]] return[bool] {
        @unsafe {
            if[(self.flags & F_WRITE) == 0] {
                self.set_err[errno::EBADF];
                return false;
            };
            if[self.rend > self.rpos] {
                self.seek_fn[self.handle, self.rpos - self.rend, 1];
            };
            set self.rpos  = 0;
            set self.rend  = 0;
            set self.unget = 0 - 1;
            return self.ensure_buf[];
        };
    }

    // refill an empty input buffer; the bytes now available (0 at the end or on error)
    op fill[self: noescape ptr[stream]] return[i64] {
        @unsafe {
            if[self.rpos < self.rend] {
                return self.rend - self.rpos;
            };
            if[!self.ensure_buf[]] {
                return 0;
            };
            expr n        = self.read_fn[self.handle, self.buf, self.bufsz];
            set self.rpos = 0;
            set self.rend = 0;
            if[n == 0] {
                set self.flags = self.flags | F_EOF;
                return 0;
            };
            if[n < 0] {
                self.set_err[0 - n];
                return 0;
            };
            set self.rend = n;
            return n;
        };
    }

    // ---- reading -------------------------------------------------------------------------------

    // the next byte, or -1 at the end of the file / on an error (feof / ferror tell which)
    op fgetc[self: noescape ptr[stream]] return[i64] {
        @unsafe {
            if[self.unget >= 0] {
                expr c         = self.unget;
                set self.unget = 0 - 1;
                return c;
            };
            if[!self.to_read[]] {
                return 0 - 1;
            };
            if[self.fill[] == 0] {
                return 0 - 1;
            };
            expr c = deref[bitcast[self.buf + self.rpos, rawptr], u8] as i64;
            set self.rpos += 1;
            return c;
        };
    }

    // push one byte back (one level, as the C minimum); c; -1 if c is -1
    op ungetc[self: noescape ptr[stream], c: i64] return[i64] {
        if[c < 0 || (self.flags & F_READ) == 0] {
            return 0 - 1;
        };
        set self.unget = c & 255;
        set self.flags = self.flags & (0 - 1 - F_EOF);
        return c & 255;
    }

    // fill buf with whole items of isz bytes; the number of items read
    op fread[self: noescape ptr[stream], buf: mut slice[u8], isz: i64] return[i64] {
        if[buf.len == 0 || isz <= 0] {
            return 0;
        };
        @unsafe {
            return self.fread_addr[bitcast[addr[buf[0]], i64], isz, (buf.len as i64) / isz];
        };
    }

    // write the whole items of isz bytes in src; the number of items written
    op fwrite[self: noescape ptr[stream], src: slice[u8], isz: i64] return[i64] {
        if[src.len == 0 || isz <= 0] {
            return 0;
        };
        @unsafe {
            return self.fwrite_addr[bitcast[addr[src[0]], i64], isz, (src.len as i64) / isz];
        };
    }

    // one line into buf, at most buf.len - 1 bytes, NUL-terminated; the length read
    op fgets[self: noescape ptr[stream], buf: mut slice[u8]] return[i64] {
        if[buf.len == 0] {
            return 0;
        };
        @unsafe {
            return self.fgets_addr[bitcast[addr[buf[0]], i64], buf.len as i64];
        };
    }

    // whatever is available, at most buf.len bytes
    op read_some[self: noescape ptr[stream], buf: mut slice[u8]] return[i64] {
        if[buf.len == 0] {
            return 0;
        };
        @unsafe {
            return self.read_some_addr[bitcast[addr[buf[0]], i64], buf.len as i64];
        };
    }

    // up to isz * nmemb bytes into dst; the whole items read
    // unsafe: integer address parameter 'dst' has no typed provenance
    internal @unsafe op fread_addr[self: noescape ptr[stream], dst: i64, isz: i64, nmemb: i64] return[i64] {
        if[isz <= 0 || nmemb <= 0 || !self.to_read[]] {
            return 0;
        };
        expr want    = isz * nmemb;
        mut got: i64 = 0;
        if[self.unget >= 0 && want > 0] {
            set deref[bitcast[dst, rawptr], u8] = self.unget as u8;
            set self.unget                      = 0 - 1;
            set got                             = 1;
        };
        limit[got < want] {
            if[self.rpos < self.rend] {
                mut k = self.rend - self.rpos;
                if[k > want - got] {
                    set k = want - got;
                };
                bytes::copy[dst + got, self.buf + self.rpos, k];
                set self.rpos += k;
                set got += k;
            } elif[want - got >= self.bufsz && self.bufsz > 1] {
                // a big read bypasses the buffer
                expr n = self.read_fn[self.handle, dst + got, want - got];
                if[n == 0] {
                    set self.flags = self.flags | F_EOF;
                    break;
                };
                if[n < 0] {
                    self.set_err[0 - n];
                    break;
                };
                set got += n;
            } else {
                if[self.fill[] == 0] {
                    break;
                };
            };
        };
        return got / isz;
    }

    // a line (or n-1 bytes) into dst, NUL-terminated; the bytes stored, 0 at the end of file with nothing read
    // unsafe: integer address parameter 'dst' has no typed provenance
    internal @unsafe op fgets_addr[self: noescape ptr[stream], dst: i64, n: i64] return[i64] {
        if[n <= 0] {
            return 0;
        };
        mut k: i64 = 0;
        limit[k < n - 1] {
            expr c = self.fgetc[];
            if[c < 0] {
                break;
            };
            set deref[bitcast[dst + k, rawptr], u8] = c as u8;
            set k += 1;
            if[c == 10] {
                break;
            };
        };
        set deref[bitcast[dst + k, rawptr], u8] = 0;
        return k;
    }

    // up to and including the delimiter, as a heap string (musl's getdelim); "" at the end of file
    op getdelim[self: noescape ptr[stream], delim: i64] return[own str!error::IOError] {
        @unsafe {
            mut cap: i64  = 128;
            mut data: i64 = 0;
            mut len: i64  = 0;
            match heap::malloc[cap] {
                Ok[p] => { set data = bitcast[p, i64]; },
                Err[e] => { return Err[error::IOError.OutOfMemory]; },
            };
            limit {
                expr c = self.fgetc[];
                if[c < 0] {
                    break;
                };
                if[len + 1 >= cap] {
                    expr ncap = cap * 2;
                    match heap::malloc[ncap] {
                        Ok[np] => {
                            bytes::copy[bitcast[np, i64], data, len];
                            heap::free[bitcast[data, voidptr]];
                            set data = bitcast[np, i64];
                            set cap  = ncap;
                        },
                        Err[e] => {
                            heap::free[bitcast[data, voidptr]];
                            return Err[error::IOError.OutOfMemory];
                        },
                    };
                };
                set deref[bitcast[data + len, rawptr], u8] = c as u8;
                set len += 1;
                if[c == delim] {
                    break;
                };
            };
            if[(self.flags & F_ERR) != 0] {
                heap::free[bitcast[data, voidptr]];
                return Err[error::io_error[self.err_no]];
            };
            return Ok[view[bitcast[data, ptr[u8]], len] as str];
        };
    }

    op getline[self: noescape ptr[stream]] return[own str!error::IOError] {
        match self.getdelim[10] {
            Ok[s] => { return Ok[s]; },
            Err[e] => { return Err[e]; },
        };
    }

    // up to n bytes into dst without waiting for more than one backend read; 0 at the end (the reader view)
    // unsafe: integer address parameter 'dst' has no typed provenance
    private @unsafe op read_some_addr[self: noescape ptr[stream], dst: i64, n: i64] return[i64] {
        if[n <= 0 || !self.to_read[]] {
            return 0;
        };
        if[self.unget >= 0] {
            set deref[bitcast[dst, rawptr], u8] = self.unget as u8;
            set self.unget                      = 0 - 1;
            return 1;
        };
        if[self.fill[] == 0] {
            return 0;
        };
        mut k = self.rend - self.rpos;
        if[k > n] {
            set k = n;
        };
        bytes::copy[dst, self.buf + self.rpos, k];
        set self.rpos += k;
        return k;
    }

    // ---- writing ---------------------------------------------------------------------------------

    // isz * nmemb bytes from src; the whole items written
    // unsafe: integer address parameter 'src' has no typed provenance
    internal @unsafe op fwrite_addr[self: noescape ptr[stream], src: i64, isz: i64, nmemb: i64] return[i64] {
        if[isz <= 0 || nmemb <= 0 || !self.to_write[]] {
            return 0;
        };
        expr total   = isz * nmemb;
        mut off: i64 = 0;
        limit[off < total] {
            if[self.wlen == 0 && total - off >= self.bufsz] {
                // a block as big as the buffer goes straight to the backend
                expr w = self.write_fn[self.handle, src + off, total - off];
                if[w <= 0] {
                    self.set_err[0 - w];
                    break;
                };
                set off += w;
            } else {
                mut room = self.bufsz - self.wlen;
                if[room > total - off] {
                    set room = total - off;
                };
                bytes::copy[self.buf + self.wlen, src + off, room];
                set self.wlen += room;
                set off += room;
                if[self.wlen == self.bufsz && !self.flush_out[]] {
                    break;
                };
            };
        };
        // line buffered (or unbuffered): do not sit on a completed line
        if[off > 0 && (self.flags & F_LINE) != 0 && self.wlen > 0 && bytes::find[src, total, 10] >= 0] {
            self.flush_out[];
        };
        if[self.bufsz == 1 && self.wlen > 0] {
            self.flush_out[];
        };
        return off / isz;
    }

    // the byte c (as an unsigned char), or -1
    op fputc[self: noescape ptr[stream], c: i64] return[i64] {
        @unsafe {
            mut b: array[u8, 1] = [0];
            set b[0]            = (c & 255) as u8;
            if[self.fwrite_addr[bitcast[addr[b[0]], i64], 1, 1] != 1] {
                return 0 - 1;
            };
            return c & 255;
        };
    }

    // the string, without a terminating newline; bytes written, or -1
    op fputs[self: noescape ptr[stream], s: str] return[i64] {
        @unsafe {
            if[s.len == 0] {
                return 0;
            };
            if[self.fwrite_addr[bitcast[s.data, i64], 1, s.len as i64] != s.len as i64] {
                return 0 - 1;
            };
            return s.len as i64;
        };
    }

    // push buffered output to the backend; 0, or -1 on an error. On an input stream, discard read-ahead
    // so the backend's position is the stream's (musl's fflush).
    op fflush[self: noescape ptr[stream]] return[i64] {
        if[self.wlen > 0 && !self.flush_out[]] {
            return 0 - 1;
        };
        if[self.rend > self.rpos] {
            self.seek_fn[self.handle, self.rpos - self.rend, 1];
            set self.rpos = 0;
            set self.rend = 0;
        };
        return 0;
    }

    // ---- position ----------------------------------------------------------------------------------

    // 0, or -1 (not seekable / bad whence)
    op fseek[self: noescape ptr[stream], off: i64, whence: i64] return[i64] {
        @unsafe {
            if[whence < 0 || whence > 2] {
                self.set_err[errno::EINVAL];
                return 0 - 1;
            };
            mut o = off;
            if[whence == 1 && self.rend > self.rpos] {
                set o -= self.rend - self.rpos;
            };
            if[whence == 1 && self.unget >= 0] {
                set o -= 1;
            };
            if[self.wlen > 0 && !self.flush_out[]] {
                return 0 - 1;
            };
            expr r = self.seek_fn[self.handle, o, whence];
            if[r < 0] {
                self.set_err[0 - r];
                return 0 - 1;
            };
            set self.rpos  = 0;
            set self.rend  = 0;
            set self.unget = 0 - 1;
            set self.flags = self.flags & (0 - 1 - F_EOF);
            return 0;
        };
    }

    // the logical position, or -1
    op ftell[self: noescape ptr[stream]] return[i64] {
        @unsafe {
            mut whence: i64 = 1;
            if[(self.flags & F_APPEND) != 0 && self.wlen > 0] {
                set whence = 2;
            };
            expr pos = self.seek_fn[self.handle, 0, whence];
            if[pos < 0] {
                self.set_err[0 - pos];
                return 0 - 1;
            };
            mut p = pos;
            if[self.rend > 0] {
                set p += self.rpos - self.rend;
            } else {
                set p += self.wlen;
            };
            if[self.unget >= 0] {
                set p -= 1;
            };
            return p;
        };
    }

    op rewind[self: noescape ptr[stream]] {
        self.fseek[0, 0];
        set self.flags = self.flags & (0 - 1 - F_ERR);
    }

    // fgetpos / fsetpos: the position is an offset
    op fgetpos[self: noescape ptr[stream]] return[i64] {
        return self.ftell[];
    }

    op fsetpos[self: noescape ptr[stream], pos: i64] return[i64] {
        return self.fseek[pos, 0];
    }

    // ---- state --------------------------------------------------------------------------------------

    op feof[self: noescape ptr[stream]] return[bool] {
        return (self.flags & F_EOF) != 0;
    }

    op ferror[self: noescape ptr[stream]] return[bool] {
        return (self.flags & F_ERR) != 0;
    }

    // the errno behind the last error (0 if none)
    op error_number[self: noescape ptr[stream]] return[i64] {
        return self.err_no;
    }

    op clearerr[self: noescape ptr[stream]] {
        set self.flags  = self.flags & (0 - 1 - F_EOF - F_ERR);
        set self.err_no = 0;
    }

    // the descriptor behind a file stream, -1 for memory streams
    op fileno[self: noescape ptr[stream]] return[i64] {
        if[(self.flags & F_FD) != 0] {
            return self.handle;
        };
        return 0 - 1;
    }

    // buffering: IOFBF, IOLBF or IONBF; isz 0 keeps the default. Call before any I/O.
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op setvbuf[self: noescape ptr[stream], kind: i64, isz: i64] return[i64] {
        if[kind < 0 || kind > 2] {
            return 0 - 1;
        };
        if[self.wlen > 0 || self.rend > self.rpos] {
            return 0 - 1;
        };
        if[(self.flags & F_OWN) != 0 && self.buf != 0] {
            heap::free[bitcast[self.buf, voidptr]];
        };
        set self.buf   = 0;
        set self.flags = self.flags & (0 - 1 - F_OWN - F_LINE);
        set self.bufsz = BUFSIZ;
        if[isz > 0 && kind != IONBF] {
            set self.bufsz = isz;
        };
        if[kind == IONBF] {
            set self.bufsz = 1;
        };
        if[kind == IOLBF] {
            set self.flags = self.flags | F_LINE;
        };
        return 0;
    }

    // flush, close the backend, free the buffer and the stream itself. 0, or -1.
    op fclose[self: own ptr[stream]] return[i64] {
        @unsafe {
            mut rc: i64 = 0;
            if[self.wlen > 0 && !self.flush_out[]] {
                set rc = 0 - 1;
            };
            if[self.close_fn[self.handle] < 0] {
                set rc = 0 - 1;
            };
            if[(self.flags & F_OWN) != 0 && self.buf != 0] {
                heap::free[bitcast[self.buf, voidptr]];
            };
            heap::free[bitcast[self, voidptr]];
            return rc;
        };
    }

    // ---- as a writer / reader -----------------------------------------------------------------------

    op as_writer[self: noescape ptr[stream]] return[writer::writer] {
        @unsafe {
            return writer::writer_new[bitcast[self, i64], stream_write];
        };
    }

    op as_reader[self: noescape ptr[stream]] return[reader::reader] {
        @unsafe {
            return reader::reader_new[bitcast[self, i64], stream_read];
        };
    }
}

// the writer / reader callbacks: impl is the stream's address
private @unsafe func stream_write[impl: i64, src: i64, n: i64] return[i64] {
    expr s = bitcast[impl, ptr[stream]];
    if[s.fwrite_addr[src, 1, n] != n] {
        return 0 - errno::EIO;
    };
    return n;
}

private @unsafe func stream_read[impl: i64, dst: i64, n: i64] return[i64] {
    expr s = bitcast[impl, ptr[stream]];
    expr k = s.read_some_addr[dst, n];
    if[k == 0 && s.ferror[]] {
        return 0 - s.error_number[];
    };
    return k;
}

// ---- the descriptor backend -----------------------------------------------------------------------------------------------

// unsafe: integer address parameter 'h' has no typed provenance
internal @unsafe func fd_read[h: i64, dst: i64, n: i64] return[i64] {
    return calls::sys_read[h, dst, n];
}

// unsafe: integer address parameter 'h' has no typed provenance
internal @unsafe func fd_write[h: i64, src: i64, n: i64] return[i64] {
    return calls::sys_write[h, src, n];
}

private @unsafe func fd_seek[h: i64, off: i64, whence: i64] return[i64] {
    return calls::sys_lseek[h, off, whence];
}

private @unsafe func fd_close[h: i64] return[i64] {
    return calls::sys_close[h];
}

// ---- opening -----------------------------------------------------------------------------------------------------------------------

// the open(2) flags for a mode string (musl's __fmodeflags)
func mode_flags[m: str] return[i64] {
    mut plus    = false;
    mut excl    = false;
    mut cloexec = false;
    over[i = 0 until m.len] {
        if[m[i] == 43] { set plus = true; };
        if[m[i] == 120] { set excl = true; };
        if[m[i] == 101] { set cloexec = true; };
    };
    mut flags: i64 = 0;
    if[plus] {
        set flags = consts::O_RDWR;
    } elif[m.len > 0 && m[0] == 114] {
        set flags = consts::O_RDONLY;
    } else {
        set flags = consts::O_WRONLY;
    };
    if[excl] { set flags = flags | consts::O_EXCL; };
    if[cloexec] { set flags = flags | consts::O_CLOEXEC; };
    if[m.len > 0 && m[0] != 114] { set flags = flags | consts::O_CREAT; };
    if[m.len > 0 && m[0] == 119] { set flags = flags | consts::O_TRUNC; };
    if[m.len > 0 && m[0] == 97] { set flags = flags | consts::O_APPEND; };
    return flags;
}

// the stream flags for a mode string
func mode_stream_flags[m: str] return[i64] {
    mut plus = false;
    over[i = 0 until m.len] {
        if[m[i] == 43] { set plus = true; };
    };
    mut f: i64 = 0;
    if[m.len > 0 && m[0] == 114] { set f = F_READ; } else { set f = F_WRITE; };
    if[plus] { set f = F_READ | F_WRITE; };
    if[m.len > 0 && m[0] == 97] { set f = f | F_APPEND; };
    return f;
}

func valid_mode[m: str] return[bool] {
    return m.len > 0 && (m[0] == 114 || m[0] == 119 || m[0] == 97);
}

// a heap-allocated stream over a backend; flags from the mode
// noalias: every stream is a fresh block (book 29.4.5)
noalias func new_stream[
    handle: i64,
    stream_flags: i64,
    rd: func[i64, i64, i64] return[i64],
    wr: func[i64, i64, i64] return[i64],
    sk: func[i64, i64, i64] return[i64],
    cl: func[i64] return[i64],
] return[ptr[stream]!error::IOError] {
    @unsafe {
        match heap::malloc[sizeof(stream) as i64] {
            Ok[p] => {
                expr s = bitcast[p, ptr[stream]];
                set deref[s] = stream[
                    handle = handle,
                    flags = stream_flags,
                    buf = 0,
                    bufsz = BUFSIZ,
                    rpos = 0,
                    rend = 0,
                    wlen = 0,
                    unget = 0 - 1,
                    err_no = 0,
                    read_fn = rd,
                    write_fn = wr,
                    seek_fn = sk,
                    close_fn = cl,
                ];
                return Ok[s];
            },
            Err[e] => { return Err[error::IOError.OutOfMemory]; },
        };
    };
}

// a stream on an open descriptor (it takes ownership: fclose closes it)
noalias func fdopen[fd: i64, m: str] return[ptr[stream]!error::IOError] {
    if[!valid_mode[m]] {
        return Err[error::IOError.InvalidInput];
    };
    return new_stream[fd, mode_stream_flags[m] | F_FD, fd_read, fd_write, fd_seek, fd_close];
}

noalias func fopen[path: str, m: str] return[ptr[stream]!error::IOError from m] {
    @unsafe {
        if[!valid_mode[m]] {
            return Err[error::IOError.InvalidInput];
        };
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr fd = posix::open[bitcast[addr[cbuf[0]], i64], mode_flags[m], 438];
        if[fd < 0] {
            return Err[error::io_error[0 - fd]];
        };
        match fdopen[fd, m] {
            Ok[s] => { return Ok[s]; },
            Err[e] => { calls::sys_close[fd]; return Err[e]; },
        };
    };
}

// reuse a stream for another file (freopen): the old one is flushed and closed first
func freopen[s: noescape ptr[stream], path: str, m: str] return[i64!error::IOError] {
    @unsafe {
        if[!valid_mode[m]] {
            return Err[error::IOError.InvalidInput];
        };
        s.fflush[];
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr fd = posix::open[bitcast[addr[cbuf[0]], i64], mode_flags[m], 438];
        if[fd < 0] {
            return Err[error::io_error[0 - fd]];
        };
        s.close_fn[s.handle];
        set s.handle   = fd;
        set s.flags    = (s.flags & F_OWN) | mode_stream_flags[m] | F_FD;
        set s.rpos     = 0;
        set s.rend     = 0;
        set s.wlen     = 0;
        set s.unget    = 0 - 1;
        set s.err_no   = 0;
        set s.read_fn  = fd_read;
        set s.write_fn = fd_write;
        set s.seek_fn  = fd_seek;
        set s.close_fn = fd_close;
        return Ok[0];
    };
}

// an anonymous read/write file that vanishes when closed (in /tmp)
noalias func tmpfile[] return[ptr[stream]!error::IOError] {
    @unsafe {
        mut fd: i64 = 0 - 1;
        match link::tmpfile_in["/tmp"] {
            Ok[f] => { set fd = f; },
            Err[e] => {
                // no O_TMPFILE here: a named temporary, unlinked at once
                mut tmpl: array[u8, 24];
                bytes::copy[bitcast[addr[tmpl[0]], i64], bitcast["/tmp/sigma-XXXXXX\0".data, i64], 18];
                match link::mkstemp[bitcast[addr[tmpl[0]], i64], 17] {
                    Ok[f2] => {
                        posix::unlink[bitcast[addr[tmpl[0]], i64]];
                        set fd = f2;
                    },
                    Err[e2] => { return Err[e2]; },
                };
            },
        };
        return new_stream[fd, F_READ | F_WRITE | F_FD, fd_read, fd_write, fd_seek, fd_close];
    };
}

// ---- memory streams ----------------------------------------------------------------------------------------------------------------

// a block: buf, isz (fixed) or capacity (growing), len (bytes in use), pos, growing?
const M_BUF: i64   = 0;
const M_SIZE: i64  = 8;
const M_LEN: i64   = 16;
const M_POS: i64   = 24;
const M_GROW: i64  = 32;
const M_BYTES: i64 = 40;

private @unsafe func m_get[blk: i64, off: i64] return[i64] {
    return deref[bitcast[blk + off, rawptr], i64];
}

private @unsafe func m_set[blk: i64, off: i64, v: i64] {
    set deref[bitcast[blk + off, rawptr], i64] = v;
}

private @unsafe func mem_read[h: i64, dst: i64, n: i64] return[i64] {
    mut k = n;
    if[m_get[h, M_POS] + k > m_get[h, M_LEN]] {
        set k = m_get[h, M_LEN] - m_get[h, M_POS];
    };
    if[k <= 0] {
        return 0;
    };
    bytes::copy[dst, m_get[h, M_BUF] + m_get[h, M_POS], k];
    m_set[h, M_POS, m_get[h, M_POS] + k];
    return k;
}

private @unsafe func mem_write[h: i64, src: i64, n: i64] return[i64] {
    expr end = m_get[h, M_POS] + n;
    if[end > m_get[h, M_SIZE] && m_get[h, M_GROW] == 0] {
        // fixed memory: write what fits
        expr fit = m_get[h, M_SIZE] - m_get[h, M_POS];
        if[fit <= 0] {
            return 0 - errno::ENOSPC;
        };
        bytes::copy[m_get[h, M_BUF] + m_get[h, M_POS], src, fit];
        m_set[h, M_POS, m_get[h, M_POS] + fit];
        if[m_get[h, M_POS] > m_get[h, M_LEN]] { m_set[h, M_LEN, m_get[h, M_POS]]; };
        return fit;
    };
    if[end > m_get[h, M_SIZE]] {
        mut ncap = m_get[h, M_SIZE] * 2;
        if[ncap < end + 1] {
            set ncap = end + 1;
        };
        match heap::malloc[ncap] {
            Ok[p] => {
                bytes::copy[bitcast[p, i64], m_get[h, M_BUF], m_get[h, M_LEN]];
                if[m_get[h, M_BUF] != 0] {
                    heap::free[bitcast[m_get[h, M_BUF], voidptr]];
                };
                m_set[h, M_BUF, bitcast[p, i64]];
                m_set[h, M_SIZE, ncap];
            },
            Err[e] => { return 0 - errno::ENOMEM; },
        };
    };
    bytes::copy[m_get[h, M_BUF] + m_get[h, M_POS], src, n];
    m_set[h, M_POS, end];
    if[end > m_get[h, M_LEN]] {
        m_set[h, M_LEN, end];
    };
    // keep a NUL after the data where there is room (open_memstream promises one)
    if[m_get[h, M_LEN] < m_get[h, M_SIZE]] {
        set deref[bitcast[m_get[h, M_BUF] + m_get[h, M_LEN], rawptr], u8] = 0;
    };
    return n;
}

private @unsafe func mem_seek[h: i64, off: i64, whence: i64] return[i64] {
    mut base_pos: i64 = 0;
    if[whence == 1] { set base_pos = m_get[h, M_POS]; };
    if[whence == 2] { set base_pos = m_get[h, M_LEN]; };
    expr np = base_pos + off;
    if[np < 0 || np > m_get[h, M_SIZE]] {
        return 0 - errno::EINVAL;
    };
    m_set[h, M_POS, np];
    return np;
}

private @unsafe func mem_close_fixed[h: i64] return[i64] {
    heap::free[bitcast[h, voidptr]];
    return 0;
}

// the growing buffer belongs to the caller after close (as open_memstream's does): only the block is freed
private @unsafe func mem_close_grow[h: i64] return[i64] {
    heap::free[bitcast[h, voidptr]];
    return 0;
}

private @unsafe func new_mem_block[buf: i64, isz: i64, len: i64, pos: i64, grow: i64] return[i64] {
    match heap::malloc[M_BYTES] {
        Ok[p] => {
            expr h = bitcast[p, i64];
            m_set[h, M_BUF, buf];
            m_set[h, M_SIZE, isz];
            m_set[h, M_LEN, len];
            m_set[h, M_POS, pos];
            m_set[h, M_GROW, grow];
            return h;
        },
        Err[e] => { return 0; },
    };
}

// a stream over the isz bytes at buf (fmemopen): "r" reads them all, "w" starts empty, "a" starts
// at the first NUL; reads stop at the data's end, writes at isz
// unsafe: integer address parameter 'buf' has no typed provenance
internal @unsafe noalias func fmemopen[buf: i64, isz: i64, m: str] return[ptr[stream]!error::IOError] {
    if[!valid_mode[m] || isz < 0] {
        return Err[error::IOError.InvalidInput];
    };
    mut len: i64 = isz;
    mut pos: i64 = 0;
    if[m[0] == 119] {
        set len = 0;
        if[isz > 0] { set deref[bitcast[buf, rawptr], u8] = 0; };
    } elif[m[0] == 97] {
        set len = bytes::find[buf, isz, 0];
        if[len < 0] { set len = isz; };
        set pos = len;
    };
    expr h = new_mem_block[buf, isz, len, pos, 0];
    if[h == 0] {
        return Err[error::IOError.OutOfMemory];
    };
    match new_stream[h, mode_stream_flags[m], mem_read, mem_write, mem_seek, mem_close_fixed] {
        Ok[s] => { return Ok[s]; },
        Err[e] => { heap::free[bitcast[h, voidptr]]; return Err[e]; },
    };
}

// a write-only stream that collects into growing heap memory (open_memstream). After fflush,
// memstream_data / memstream_len give the bytes (NUL-terminated); the buffer is the caller's
// to free with heap::free[bitcast[data, voidptr]] once the stream is closed.
noalias func open_memstream[] return[ptr[stream]!error::IOError] {
    @unsafe {
        expr h = new_mem_block[0, 0, 0, 0, 1];
        if[h == 0] {
            return Err[error::IOError.OutOfMemory];
        };
        match new_stream[h, F_WRITE, mem_read, mem_write, mem_seek, mem_close_grow] {
            Ok[s] => { return Ok[s]; },
            Err[e] => { heap::free[bitcast[h, voidptr]]; return Err[e]; },
        };
    };
}

// unsafe: returns or consumes a raw address/handle into the object's storage
internal @unsafe func memstream_data[s: noescape ptr[stream]] return[i64] {
    return m_get[s.handle, M_BUF];
}

// unsafe: returns or consumes a raw address/handle into the object's storage
internal @unsafe func memstream_len[s: noescape ptr[stream]] return[i64] {
    return m_get[s.handle, M_LEN];
}

// ---- the standard streams ----------------------------------------------------------------------------------------------------------

mut g_stdin: i64  = 0;
mut g_stdout: i64 = 0;
mut g_stderr: i64 = 0;

// created on first use; stdout is line buffered, stderr unbuffered, stdin fully buffered
func std_stream[fd: i64, m: str, kind: i64] return[ptr[stream]] {
    @unsafe {
        match fdopen[fd, m] {
            Ok[s] => {
                s.setvbuf[kind, 0];
                return s;
            },
            Err[e] => { return bitcast[0, ptr[stream]]; },
        };
    };
}

func stdin_stream[] return[ptr[stream]] {
    @unsafe {
        if[g_stdin == 0] {
            set g_stdin = bitcast[std_stream[0, "r", IOFBF], i64];
        };
        return bitcast[g_stdin, ptr[stream]];
    };
}

func stdout_stream[] return[ptr[stream]] {
    @unsafe {
        if[g_stdout == 0] {
            set g_stdout = bitcast[std_stream[1, "w", IOLBF], i64];
        };
        return bitcast[g_stdout, ptr[stream]];
    };
}

func stderr_stream[] return[ptr[stream]] {
    @unsafe {
        if[g_stderr == 0] {
            set g_stderr = bitcast[std_stream[2, "w", IONBF], i64];
        };
        return bitcast[g_stderr, ptr[stream]];
    };
}

// ---- cstdio's path functions ----------------------------------------------------------------------------------------------------------

// remove(): a file, or an empty directory
func remove[path: str] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        mut r = posix::unlink[bitcast[addr[cbuf[0]], i64]];
        if[r == 0 - errno::EISDIR] {
            set r = posix::rmdir[bitcast[addr[cbuf[0]], i64]];
        };
        if[r < 0] {
            return Err[error::io_error[0 - r]];
        };
        return Ok[0];
    };
}
