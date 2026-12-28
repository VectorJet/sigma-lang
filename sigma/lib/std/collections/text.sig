/*
 * std/collections/text — strings that allocate (book 25.2, 25.5.3): a growing
 * byte buffer over any allocator, and the ownership-typed helpers that build
 * whole strings on the process heap. Every allocating call returns
 * `own str!AllocError`; free the result with text::free[s].
 *
 * The allocation-free half of strings (compare, search, trim, parse, hash)
 * is std/core/strings; this module is only what needs memory.
 */

mode[functional];

use[std::core::bytes];
use[std::alloc::allocator];
use[std::alloc::heap];

// ---- a growing buffer ----------------------------------------------------------------------------

// Appends strings, doubling when full. The allocator is the one it was built
// with; release returns the memory to it.
store builder {
    mut alloc: allocator::allocator;
    mut data:  i64;
    mut len:   i64;
    mut cap:   i64;

    // append s, growing the buffer when needed; the new length
    op append[self: inout builder, s: str] return[i64!heap::AllocError] {
        @unsafe {
            expr n = s.len as i64;
            if[self.len + n > self.cap] {
                mut ncap = self.cap * 2;
                if[ncap < self.len + n] {
                    set ncap = self.len + n + 16;
                };
                match self.alloc.realloc_addr[self.data, self.cap, 1, ncap] {
                    Ok[np] => {
                        set self.data = np;
                        set self.cap  = ncap;
                    },
                    Err[e] => {
                        return Err[heap::AllocError.OutOfMemory];
                    },
                };
            };
            bytes::copy[self.data + self.len, bitcast[s.data, i64], n];
            set self.len += n;
            return Ok[self.len];
        };
    }

    // append the n bytes at address at when they fit as it is; false, and
    // nothing done, when they do not
    // unsafe: integer address parameter 'at' has no typed provenance
    internal @unsafe op append_fits[self: inout builder, at: i64, n: i64] return[bool] {
        expr len = self.len;
        if[n > self.cap -% len] {
            return false;
        };
        set self.len = len +% n;
        bytes::copy[self.data +% len, at, n];
        return true;
    }

    // where the next n bytes go, for a caller that makes them in place and
    // then says how many with took; 0 when they do not fit as it is
    // unsafe: the address is good until the next append or release
    internal @unsafe op room[self: inout builder, n: i64] return[i64] {
        if[n > self.cap -% self.len] {
            return 0;
        };
        return self.data +% self.len;
    }

    // unsafe: the n bytes at the address room gave must be written
    internal @unsafe op took[self: builder, n: i64] {
        set self.len = self.len +% n;
    }

    // the text so far (the builder keeps owning it)
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op text[self: builder] return[str from self] {
        if[self.data == 0] {
            return "";
        };
        return view[bitcast[self.data, ptr[u8]], self.len] as str;
    }

    // a copy of the text so far, owned by the caller (free it with text::free)
    op to_owned[self: builder] return[own str!heap::AllocError] {
        @unsafe {
            expr v = self.text[];
            return concat[v, ""];
        };
    }

    // the bytes so far, borrowed: valid until the next append or release
    op as_str[self: builder] return[str from self] {
        @unsafe {
            if[self.data == 0 || self.len == 0] {
                return "";
            };
            return view[bitcast[self.data, ptr[u8]], self.len] as str;
        };
    }

    op clear[self: inout builder] {
        set self.len = 0;
    }

    // Number of bytes currently held. This is also a valid checkpoint for
    // rewind, mirroring nob.h's save/rewind pattern without global scratch.
    op count[self: builder] return[i64] {
        return self.len;
    }

    op capacity[self: builder] return[i64] {
        return self.cap;
    }

    op is_empty[self: builder] return[bool] {
        return self.len == 0;
    }

    // Discard bytes appended after checkpoint. Invalid checkpoints leave
    // the builder unchanged.
    op rewind[self: inout builder, checkpoint: i64] return[bool] {
        if[checkpoint < 0 || checkpoint > self.len] {
            return false;
        };
        set self.len = checkpoint;
        return true;
    }

    op release[self: inout builder] {
        @unsafe {
            if[self.data != 0] {
                self.alloc.free_addr[self.data, self.cap, 1];
            };
            set self.data = 0;
            set self.len  = 0;
            set self.cap  = 0;
        };
    }
}

func builder_new[a: allocator::allocator] return[builder] {
    return builder[alloc = a, data = 0, len = 0, cap = 0];
}

// ---- whole strings on the heap ---------------------------------------------------------------------

// a heap block holding the n bytes at src, plus room for more; the address, or 0
private @unsafe func heap_copy[total: i64] return[i64] {
    match heap::malloc[total] {
        Ok[p] => { return bitcast[p, i64]; },
        Err[e] => { return 0; },
    };
}

func concat[a: str, b: str] return[own str!heap::AllocError] {
    @unsafe {
        expr na = a.len as i64;
        expr nb = b.len as i64;
        expr at = heap_copy[na + nb + 1];
        if[at == 0] {
            return Err[heap::AllocError.OutOfMemory];
        };
        bytes::copy[at, bitcast[a.data, i64], na];
        bytes::copy[at + na, bitcast[b.data, i64], nb];
        return Ok[view[bitcast[at, ptr[u8]], na + nb] as str];
    };
}

// the parts with sep between them
func join[parts: noescape slice[str], sep: str] return[own str!heap::AllocError] {
    @unsafe {
        mut total: i64 = 0;
        over[i = 0 until parts.len] {
            set total += parts[i].len as i64;
            if[i > 0] {
                set total += sep.len as i64;
            };
        };
        expr at = heap_copy[total + 1];
        if[at == 0] {
            return Err[heap::AllocError.OutOfMemory];
        };
        mut o: i64 = 0;
        over[i = 0 until parts.len] {
            if[i > 0] {
                bytes::copy[at + o, bitcast[sep.data, i64], sep.len as i64];
                set o += sep.len as i64;
            };
            bytes::copy[at + o, bitcast[parts[i].data, i64], parts[i].len as i64];
            set o += parts[i].len as i64;
        };
        return Ok[view[bitcast[at, ptr[u8]], total] as str];
    };
}

// the memory of a str this module allocated
func free[s: own str] {
    @unsafe {
        if[s.len > 0] {
            heap::free[bitcast[bitcast[s.data, i64], voidptr]];
        };
    };
}
