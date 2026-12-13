/*
 * gba/vram — a run-time allocator for video memory.
 *
 * Two pools of 32-byte slots, tracked in a bitmap each:
 *   * background VRAM, 64 KiB = 2048 slots (character blocks hold 512, screen
 *     blocks 64; a 4-bit tile is one slot, an 8-bit tile two)
 *   * OBJ tile memory, 32 KiB = 1024 tiles (slot n = tile n)
 * alloc_* finds the first run of free slots with the requested alignment and
 * returns its first slot, or -1. Resources that gba-pack placed statically are
 * claimed with reserve_* (the generated claim_static[] does that for you), so
 * dynamic allocations never land on them.
 *
 *   vram::reset[];
 *   expr t: i32 = vram::alloc_obj[16, 1];          // 16 sprite tiles
 *   expr cb: i32 = vram::alloc_bg[512, 512];       // a whole character block
 *   vram::free_obj[t as u32, 16];
 */

const BG_SLOTS: u32  = 2048;
const OBJ_SLOTS: u32 = 1024;

mut bg_bits: array[u32, 64];
mut obj_bits: array[u32, 32];

func bit_get[pool: u32, i: u32] return[bool] {
    expr w: u32 = if_pool_word[pool, i / 32];
    return ((w >> (i & 31)) & 1) != 0;
}

func if_pool_word[pool: u32, k: u32] return[u32] {
    if[pool == 0] {
        return bg_bits[k];
    };
    return obj_bits[k];
}

func bit_put[pool: u32, i: u32, on: bool] {
    expr k: u32 = i / 32;
    expr m: u32 = (1 as u32) << (i & 31);
    expr w: u32 = if_pool_word[pool, k];
    mut v: u32  = w & (m ^^ 4294967295);
    if[on] {
        set v = w | m;
    };
    if[pool == 0] {
        set bg_bits[k] = v;
    } else {
        set obj_bits[k] = v;
    };
}

func slots_of[pool: u32] return[u32] {
    if[pool == 0] {
        return BG_SLOTS;
    };
    return OBJ_SLOTS;
}

// 16-colour palette banks, one pool for backgrounds and one for sprites (bit n = bank n used)
mut pal_bg_bits: u32;
mut pal_obj_bits: u32;

func reset[] {
    set pal_bg_bits  = 0;
    set pal_obj_bits = 0;
    limit[i = 0][i < 64][i += 1] { set bg_bits[i] = 0; };
    limit[i = 0][i < 32][i += 1] { set obj_bits[i] = 0; };
}

func mark[pool: u32, first: u32, count: u32, on: bool] {
    limit[i = 0][i < count as i64][i += 1] {
        bit_put[pool, first + (i as u32), on];
    };
}

// the first used slot inside [first, first + count), or -1 when the whole run is free
func first_used[pool: u32, first: u32, count: u32] return[i32] {
    limit[i = 0][i < count as i64][i += 1] {
        if[bit_get[pool, first + (i as u32)]] {
            return (first + (i as u32)) as i32;
        };
    };
    return 0 - 1;
}

func alloc[pool: u32, count: u32, align: u32] return[i32] {
    expr n: u32   = slots_of[pool];
    expr stp: u32 = if_zero[align];
    mut at: u32   = 0;
    limit[at + count <= n] {
        expr hit: i32 = first_used[pool, at, count];
        if[hit < 0] {
            mark[pool, at, count, true];
            return at as i32;
        };
        // skip past the used slot, to the next aligned start
        set at = ((hit as u32 + stp) / stp) * stp;
    };
    return 0 - 1;
}

func if_zero[align: u32] return[u32] {
    if[align == 0] {
        return 1;
    };
    return align;
}

// claim slots that are already in use (a no-op for slots that are claimed twice)
func reserve_bg[first: u32, count: u32] { mark[0, first, count, true]; }
func reserve_obj[first: u32, count: u32] { mark[1, first, count, true]; }

// `count` slots starting at a multiple of `align` slots; first slot or -1
func alloc_bg[count: u32, align: u32] return[i32] { return alloc[0, count, align]; }
func alloc_obj[count: u32, align: u32] return[i32] { return alloc[1, count, align]; }

func free_bg[first: u32, count: u32] { mark[0, first, count, false]; }
func free_obj[first: u32, count: u32] { mark[1, first, count, false]; }

func used_bg[] return[u32] { return used[0]; }
func used_obj[] return[u32] { return used[1]; }

func used[pool: u32] return[u32] {
    mut n: u32 = 0;
    limit[i = 0][i < slots_of[pool] as i64][i += 1] {
        if[bit_get[pool, i as u32]] {
            set n = n + 1;
        };
    };
    return n;
}

// ── palette banks ───────────────────────────────────────────────────────
func pal_bits[obj: bool] return[u32] {
    if[obj] {
        return pal_obj_bits;
    };
    return pal_bg_bits;
}

func pal_store[obj: bool, v: u32] {
    if[obj] {
        set pal_obj_bits = v;
    } else {
        set pal_bg_bits = v;
    };
}

func reserve_pal_bg[bank: u32] { pal_store[false, pal_bits[false] | ((1 as u32) << bank)]; }
func reserve_pal_obj[bank: u32] { pal_store[true, pal_bits[true] | ((1 as u32) << bank)]; }

func alloc_pal[obj: bool] return[i32] {
    expr bits: u32 = pal_bits[obj];
    limit[b = 0][b < 16][b += 1] {
        if[((bits >> (b as u32)) & 1) == 0] {
            pal_store[obj, bits | ((1 as u32) << (b as u32))];
            return b as i32;
        };
    };
    return 0 - 1;
}

// the first free bank, or -1
func alloc_pal_bg[] return[i32] { return alloc_pal[false]; }
func alloc_pal_obj[] return[i32] { return alloc_pal[true]; }

func free_pal_bg[bank: u32] { pal_store[false, pal_bits[false] & (((1 as u32) << bank) ^^ 4294967295)]; }
func free_pal_obj[bank: u32] { pal_store[true, pal_bits[true] & (((1 as u32) << bank) ^^ 4294967295)]; }

/*
 * ── large objects ───────────────────────────────────────────────────────
 * Small things fill memory from the bottom (alloc_obj), big ones from the top
 * (alloc_obj_high), so a 64-tile sprite does not split the free space that many
 * 4-tile ones need. Returns the first slot, or -1.
 */
func alloc_obj_high[count: u32, align: u32] return[i32] {
    if[count > OBJ_SLOTS] {
        return 0 - 1;
    };
    expr a: u32 = if_zero[align];
    mut at: i32 = ((((OBJ_SLOTS - count) / a) * a) as i32);
    limit[at >= 0] {
        expr hit: i32 = first_used[1, at as u32, count];
        if[hit < 0] {
            mark[1, at as u32, count, true];
            return at;
        };
        // the run must end before the used slot: next start below it, aligned down
        if[hit < count as i32] {
            return 0 - 1;
        };
        set at = (((hit as u32 - count) / a) * a) as i32;
    };
    return 0 - 1;
}
