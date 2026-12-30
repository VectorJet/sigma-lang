/*
 * term/styled_buffer — growable styled output buffers (after termcolor and
 * anstream's buffered writers).
 *
 * Each buffer owns a growable byte block and implements std::io::writer, so
 * any style/output routine can target it. Build independent buffers in
 * parallel and merge them later to avoid interleaved terminal writes.
 *
 * A returned `text` view is borrowed: it stays valid until the buffer grows,
 * is cleared, or is deinitialized. Buffers themselves are not shared mutable
 * objects; use one per worker, then merge on the owning thread.
 */
mode[functional];
use[std::core::errors];
use[writer, writer_new from std::io::writer];
use[term::style];
use[Block, alloc, borrow, copy, grow, next_cap, none, release, text_at from term::heapbuf];

store Buffer {
    mut data: Block;
    mut len:  i64;
    mut cap:  i64;

    op clear[self: noescape ptr[Buffer]] { set self.len = 0; }
    op length[self: Buffer] return[i64] { return self.len; }
    op capacity[self: Buffer] return[i64] { return self.cap; }
    op text[self: Buffer] return[str] { return text_at[self.data, self.len]; }

    // A writer whose context is this buffer's stable address.
    op writer[self: noescape ptr[Buffer]] return[writer] {
        @unsafe { return writer_new[bitcast[self, i64], buffer_write]; }
    }

    op plain[self: noescape ptr[Buffer], value: str] return[i64!errors::CoreError] {
        @unsafe {
            return errors::check_syscall[buffer_write[bitcast[self, i64], bitcast[value.data, i64], value.len as i64]];
        };
    }

    op styled[
        self: noescape ptr[Buffer],
        s: style::Style,
        value: str,
        level: i64,
    ] return[i64!errors::CoreError] {
        expr w = self.writer[];
        mut n  = style::write_start[w, s, level]?;
        @unsafe {
            set n += errors::check_syscall[buffer_write[
                bitcast[self, i64],
                bitcast[value.data, i64],
                value.len as i64,
            ]]?;
        };
        set n += style::write_end[w, s, level]?;
        return Ok[n];
    }

    // Append another worker's buffer in one contiguous write.
    op merge[self: noescape ptr[Buffer], other: Buffer] return[i64!errors::CoreError] {
        expr w = self.writer[];
        return w.write_str[other.text[]];
    }

    op write_to[self: Buffer, w: writer] return[i64!errors::CoreError] {
        return w.write_str[self.text[]];
    }

    op deinit[self: noescape ptr[Buffer]] {
        release[self.data];
        set self.data = none[];
        set self.len  = 0;
        set self.cap  = 0;
    }
}

func buffer_write[impl: i64, src: i64, n: i64] return[i64] {
    @unsafe {
        expr b = bitcast[impl, ptr[Buffer]];
        if[n <= 0] { return 0; };
        if[b.len + n > b.cap] {
            expr nc = next_cap[b.cap, b.len + n];
            expr np = grow[b.data, b.cap, nc];
            if[np.is_null[]] { return 0 - 12; };
            set b.data = np;
            set b.cap  = nc;
        };
        copy[b.data.from[b.len], borrow[src, n], n];
        set b.len += n;
        return n;
    };
}

func new[initial_capacity: i64] return[Buffer] {
    mut cap = initial_capacity;
    if[cap < 0] { set cap = 0; };
    mut data = none[];
    if[cap > 0] { set data = alloc[cap]; };
    return Buffer[data = data, len = 0, cap = if_cap[cap, data]];
}

private func if_cap[requested: i64, data: Block] return[i64] {
    if[data.is_null[]] { return 0; };
    return requested;
}
