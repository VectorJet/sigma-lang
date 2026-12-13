/*
 * std/fmt/buffer — allocator-backed formatting buffer.
 *
 * This is the Sigma-flavoured equivalent of the useful Nob_String_Builder
 * pattern: explicit allocator, append, checkpoint/rewind, and a writer view.
 * It deliberately has no process-global temporary allocator. The Buffer must
 * stay at a stable address while its writer is in use.
 */

mode[functional];

use[std::alloc::allocator];
use[std::alloc::heap];
use[std::collections::text];
use[std::io::writer];
use[std::core::errors];
use[std::fmt::error];
use[std::fmt::format];
use[formatf_to from std::fmt::printf];
use[std::fmt::named];
use[std::fmt::value];
use[std::fmt::spec];

store Buffer {
    mut inner: text::builder;

    op append[self: Buffer, value: str] return[i64!heap::AllocError] {
        return self.inner.append[value];
    }

    op clear[self: Buffer] {
        self.inner.clear[];
    }

    op count[self: Buffer] return[i64] {
        return self.inner.count[];
    }

    op capacity[self: Buffer] return[i64] {
        return self.inner.capacity[];
    }

    op checkpoint[self: Buffer] return[i64] {
        return self.inner.count[];
    }

    op rewind[self: Buffer, mark: i64] return[bool] {
        return self.inner.rewind[mark];
    }

    op is_empty[self: Buffer] return[bool] {
        return self.inner.is_empty[];
    }

    // Format directly into this buffer through the ordinary writer interface.
    // A failed append is surfaced as FormatError.OutOfMemory.
    op format[self: noescape ptr[Buffer], pattern: str, args: noescape slice[any]] return[i64!error::FormatError] {
        @unsafe {
            expr w = writer::writer_new[bitcast[self, i64], buffer_write];
            return format::format_to[w, pattern, args];
        };
    }

    op format_named[
        self: noescape ptr[Buffer],
        pattern: str,
        args: noescape slice[any],
        named_args: noescape slice[named::NamedArg],
    ] return[i64!error::FormatError] {
        @unsafe {
            expr w = writer::writer_new[bitcast[self, i64], buffer_write];
            return format::format_to_named[w, pattern, args, named_args];
        };
    }

    // Go-style percent directives into this same allocator-backed buffer.
    op formatf[self: noescape ptr[Buffer], pattern: str, args: noescape slice[any]] return[i64!error::FormatError] {
        @unsafe {
            expr w = writer::writer_new[bitcast[self, i64], buffer_write];
            return formatf_to[w, pattern, args];
        };
    }

    op to_owned[self: Buffer] return[own str!heap::AllocError] {
        return self.inner.to_owned[];
    }

    op release[self: Buffer] {
        self.inner.release[];
    }

    // A borrowed view of the current contents. It is invalidated by any
    // mutating operation and does not transfer ownership.
    // unsafe: the caller must keep this Buffer alive and avoid mutation or release while the returned view is used.
    internal @unsafe op text[self: noescape ptr[Buffer]] return[str] {
        return self.inner.text[];
    }
}

func buffer_new[a: allocator::allocator] return[Buffer] {
    return Buffer[inner = text::builder_new[a]];
}

// Sprintf-style convenience: build a result in a caller-selected allocator.
// The caller can keep the Buffer for further appends or call to_owned for an
// independent owned string.
func format_buffer[a: allocator::allocator, pattern: str, args: noescape slice[any]] return[Buffer!error::FormatError] {
    mut out   = buffer_new[a];
    expr outp = addr[out];
    match outp.format[pattern, args] {
        Ok[n] => { return Ok[out]; },
        Err[e] => {
            outp.release[];
            return Err[e];
        },
    };
}

func formatf_buffer[
    a: allocator::allocator,
    pattern: str,
    args: noescape slice[any],
] return[Buffer!error::FormatError] {
    mut out   = buffer_new[a];
    expr outp = addr[out];
    match outp.formatf[pattern, args] {
        Ok[n] => { return Ok[out]; },
        Err[e] => {
            outp.release[];
            return Err[e];
        },
    };
}

// Raw writer callback. io::writer expects a short byte count or -errno;
// ENOMEM is translated from the text builder's allocator error.
private @unsafe func buffer_write[impl: i64, src: i64, len: i64] return[i64] {
    expr b     = bitcast[impl, ptr[Buffer]];
    expr value = view[bitcast[src, ptr[u8]], len] as str;
    match b.inner.append[value] {
        Ok[n] => { return n; },
        Err[e] => { return 0 - errors::ENOMEM; },
    };
}

func buffer_writer[b: i64] return[writer::writer] {
    return writer::writer_new[b, buffer_write];
}

func buffer_writer_at[b: noescape ptr[Buffer]] return[writer::writer] {
    @unsafe {
        return buffer_writer[bitcast[b, i64]];
    };
}

// The whole result as one owned string on the process heap (Rust's format!):
//   expr s = fmt::format_text["{} of {}", [i, n]]?;   ...   text::free[s];
func format_text[pattern: str, args: noescape slice[any]] return[own str!error::FormatError] {
    expr b   = format_buffer[heap::default_allocator[], pattern, args]?;
    expr out = b.to_owned[];
    b.release[];
    match out {
        Ok[s] => { return Ok[s]; },
        Err[e] => { return Err[error::FormatError.OutOfMemory]; },
    };
}

// The items one after another, each as "{}" would write it: the owned string
// an f-string's items make (book 4.6.1):
//   expr s = fmt::cat[[f"{name}: {n}\n"]]?;   ...   text::free[s];
func cat[items: noescape slice[any]] return[own str!error::FormatError] {
    mut b      = buffer_new[heap::default_allocator[]];
    expr w     = buffer_writer_at[addr[b]];
    mut i: i64 = 0;
    limit[i < items.len as i64][i += 1] {
        match value::write_value[w, items[i], spec::default_spec[]] {
            Ok[_] => {},
            Err[e] => {
                b.release[];
                return Err[e];
            },
        };
    };
    expr out = b.to_owned[];
    b.release[];
    match out {
        Ok[s] => { return Ok[s]; },
        Err[e] => { return Err[error::FormatError.OutOfMemory]; },
    };
}

// One value as text, "{}" (Rust's to_string): fmt::to_text[42] is "42"
func to_text[v: noescape any] return[own str!error::FormatError] {
    expr one: array[any, 1] = [v];
    return format_text["{}", one];
}
