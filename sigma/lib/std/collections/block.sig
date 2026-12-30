/*
 * std/collections/block — a heap block of 64-bit words, f64s and bytes with
 * every access bounds-checked: for records laid out by index.
 *
 *   mut b = block::alloc[4 * 8];
 *   block::put[b, 0, 7];              // word 0
 *   expr row = b.from[2 * 8];         // the block from byte 16 on
 *   block::word[row, 1];              // word 3 of b
 *   block::release[b];
 *
 * An index outside the block stops the program. The handle does not own the
 * memory: copies and from[] views name the same block and are dead once it
 * is released or grown, as is a str from text_at. Bounds are checked;
 * lifetimes are not. The fields are private, so only borrow (unsafe) makes a
 * block from an address.
 */

mode[functional];

use[std::alloc::heap];
use[max from std::core::order];

store Block {
    private mut base: i64; // 0: no block
    private mut len:  i64; // bytes

    op is_null[self: Block] return[bool] {
        return self.base == 0;
    }

    // the address of the first n bytes, for a typed pointer into the block
    // unsafe: the pointer is dead once the block is released or grown
    @unsafe op address[self: Block, n: i64] return[i64] {
        return checked[self, 0, n];
    }

    // the block from byte `off` on
    op from[self: Block, off: i64] return[Block] {
        if[off < 0 || off > self.len] {
            panic["block offset out of bounds"];
        };
        return Block[base = self.base + off, len = self.len - off];
    }
}

// no block: every access stops the program
func none[] return[Block] {
    return Block[base = 0, len = 0];
}

// Memory owned by someone else as a block.
// unsafe: the n bytes at `address` must stay readable and writable while used
@unsafe func borrow[address: i64, n: i64] return[Block] {
    return Block[base = address, len = n];
}

// the address of the n bytes at byte `off`
private func checked[b: Block, off: i64, n: i64] return[i64] {
    if[off < 0 || n < 0 || off > b.len - n] {
        panic["block index out of bounds"];
    };
    return b.base + off;
}

// a zero-length-safe block of at least n bytes (none when the heap is exhausted)
func alloc[n: i64] return[Block] {
    expr size = max[n, 8];
    @unsafe {
        match heap::malloc[size] {
            Ok[p] => {
                return Block[base = bitcast[p, i64], len = size];
            },
            Err[e] => {
                return none[];
            },
        };
    };
}

func release[b: Block] {
    @unsafe {
        if[b.base != 0] {
            heap::free[bitcast[b.base, voidptr]];
        };
    };
}

// the capacity (in units) to grow `cap` to so it holds `need` units
func next_cap[cap: i64, need: i64] return[i64] {
    mut c = max[cap, 16];
    limit[c < need] {
        set c = c * 2;
    };
    return c;
}

// a block of new_n bytes holding the first old_n bytes of b; b is released
func grow[b: Block, old_n: i64, new_n: i64] return[Block] {
    expr q = alloc[new_n];
    if[q.base == 0] {
        return q;
    };
    copy[q, b, old_n];
    release[b];
    return q;
}

// the first n bytes of src into dst
func copy[dst: Block, src: Block, n: i64] {
    expr d = checked[dst, 0, n];
    expr s = checked[src, 0, n];
    @unsafe {
        mut i: i64 = 0;
        limit[i + 8 <= n][i += 8] {
            set deref[bitcast[d + i, rawptr], i64] = deref[bitcast[s + i, rawptr], i64];
        };
        limit[i < n][i += 1] {
            set deref[bitcast[d + i, rawptr], u8] = deref[bitcast[s + i, rawptr], u8];
        };
    };
}

func word[b: Block, i: i64] return[i64] {
    expr a = checked[b, i * 8, 8];
    @unsafe {
        return deref[bitcast[a, rawptr], i64];
    };
}

func put[b: Block, i: i64, v: i64] {
    expr a = checked[b, i * 8, 8];
    @unsafe {
        set deref[bitcast[a, rawptr], i64] = v;
    };
}

func fword[b: Block, i: i64] return[f64] {
    expr a = checked[b, i * 8, 8];
    @unsafe {
        return deref[bitcast[a, rawptr], f64];
    };
}

func fput[b: Block, i: i64, v: f64] {
    expr a = checked[b, i * 8, 8];
    @unsafe {
        set deref[bitcast[a, rawptr], f64] = v;
    };
}

func byte_at[b: Block, i: i64] return[i64] {
    expr a = checked[b, i, 1];
    @unsafe {
        return deref[bitcast[a, rawptr], u8] as i64;
    };
}

func put_byte[b: Block, i: i64, v: i64] {
    expr a = checked[b, i, 1];
    @unsafe {
        set deref[bitcast[a, rawptr], u8] = v as u8;
    };
}

// the first n bytes as a str
func text_at[b: Block, n: i64] return[str] {
    if[n <= 0] {
        return "";
    };
    expr a = checked[b, 0, n];
    @unsafe {
        return view[bitcast[a, ptr[u8]], n] as str;
    };
}

// the first n bytes, writable
func bytes_of[b: Block, n: i64] return[mut slice[u8]] {
    expr a = checked[b, 0, n];
    @unsafe {
        return view[bitcast[a, ptr[u8]], n] as mut slice[u8];
    };
}
