/*
 * gba/packed — the runtime half of tools/gba/gba-pack.
 *
 * gba-pack turns artist files (PNG, Aseprite, Tiled, WAV) into one binary blob
 * that sits in ROM (symbol __gba_assets, linked by build_rom.sh) and a
 * generated Sigma module of constants and loader functions. Those loaders call
 * this module: resources are addressed as byte offsets into the blob, stored
 * raw (copied with DMA) or compressed with the BIOS formats (LZ77, RLE, Huffman; the
 * BIOS unpacks straight into VRAM).
 *
 *   use[gba::packed];
 *   packed::unpack[OFFSET, METHOD, BYTES, dst];
 */

use[gba::regs];
use[gba::dma];

foreign "C" {
    func __gba_assets_base[] return[u32];
    func __gba_lz77_vram[src: u32, dst: u32];
    func __gba_rle_vram[src: u32, dst: u32];
    func __gba_huff[src: u32, dst: u32];
}

// how a resource is stored
const RAW: u32     = 0;
const LZ77: u32    = 1;
const RLE: u32     = 2;
const HUFFMAN: u32 = 3;

// the address of the packed blob in ROM (0 if the ROM has none)
#[unsafe_ffi]
func blob[] return[u32] {
    return __gba_assets_base[];
}

// copy `bytes` (a multiple of 4) of raw resource data at blob offset `off` to dst
func copy[off: u32, bytes: u32, dst: u32] {
    dma::copy32[dst, blob[] + off, bytes / 4];
}

// put a resource at dst (word aligned; VRAM, palette RAM and work RAM all work):
// raw data is DMA-copied, LZ77, RLE and Huffman data is unpacked by the BIOS
#[unsafe_ffi]
func unpack[off: u32, method: u32, bytes: u32, dst: u32] {
    if[method == RAW] {
        copy[off, bytes, dst];
    };
    if[method == LZ77] {
        __gba_lz77_vram[blob[] + off, dst];
    };
    if[method == RLE] {
        __gba_rle_vram[blob[] + off, dst];
    };
    if[method == HUFFMAN] {
        __gba_huff[blob[] + off, dst];
    };
}

// ── tables ──────────────────────────────────────────────────────────────

// the u16 at index i of a table at blob offset `off`
func table16[off: u32, i: u32] return[u32] {
    return regs::read16[blob[] + off + i * 2] as u32;
}

func table32[off: u32, i: u32] return[u32] {
    return regs::read32[blob[] + off + i * 4];
}

/*
 * ── animations ──────────────────────────────────────────────────────────
 * An animation table (blob offset `a`): word 0 = frame count | looping << 16,
 * word 1 = total length in ticks (1/60 s), then one word per frame: the
 * sprite's first tile | duration in ticks << 16.
 */

// the first tile of the frame showing after `t` ticks; looping animations wrap,
// the others stay on their last frame
func anim_tile[a: u32, t: u32] return[u32] {
    expr p: u32     = blob[] + a;
    expr head: u32  = regs::read32[p];
    expr count: u32 = head & 65535;
    expr total: u32 = regs::read32[p + 4];
    mut time: u32   = t;
    if[(head >> 16) != 0] {
        set time = t % total;
    } else {
        if[t >= total] {
            set time = total - 1;
        };
    };
    mut acc: u32  = 0;
    mut tile: u32 = regs::read32[p + 8] & 65535;
    limit[i = 0][i < count as i64][i += 1] {
        expr e: u32 = regs::read32[p + 8 + (i as u32) * 4];
        if[time >= acc] {
            set tile = e & 65535;
        };
        set acc = acc + (e >> 16);
    };
    return tile;
}

// the animation's length in ticks
func anim_ticks[a: u32] return[u32] {
    return regs::read32[blob[] + a + 4];
}

// true once a non-looping animation has played to its end after `t` ticks
func anim_done[a: u32, t: u32] return[bool] {
    expr head: u32 = regs::read32[blob[] + a];
    return ((head >> 16) == 0) && (t >= anim_ticks[a]);
}

/*
 * ── ADPCM ───────────────────────────────────────────────────────────────
 * IMA ADPCM, 4 bits per sample (tools/gba/pack/adpcm.py is the encoder): it
 * decodes to signed 8-bit samples for sound::pcm_play[]. One stream at a time;
 * adpcm_run[] may be called again to continue (decode a long sound in pieces).
 */

// A decoder's state is three words in memory (predictor, step index, position): adpcm_start /
// adpcm_run use a built-in one; adpcm_start_at / adpcm_run_at keep it where you say, so several
// streams can decode at once (gba::stream does).

mut adpcm_default: array[u32, 4];

func adpcm_default_state[] return[u32] {
    @unsafe {
        return bitcast[addr[adpcm_default[0]], u32];
    };
}

func adpcm_start_at[state: u32] {
    regs::write32[state, 0];
    regs::write32[state + 4, 0];
    regs::write32[state + 8, 0];
}

func adpcm_start[] {
    adpcm_start_at[adpcm_default_state[]];
}

func s32_of[v: u32] return[i32] {
    if[v >= 2147483648] {
        return ((v as i64) - 4294967296) as i32;
    };
    return v as i32;
}

func bits_of[v: i32] return[u32] {
    expr lo: u32 = (v & 65535) as u32;
    expr hi: u32 = ((v >> 16) & 65535) as u32;
    return (hi << 16) | lo;
}

// decode `count` more samples with the decoder at `state`: the stream is at blob offset
// `src`, the step table at blob offset `steps`; one signed byte per sample goes to dst
func adpcm_run_at[state: u32, steps: u32, src: u32, dst: u32, count: u32] {
    expr data: u32 = blob[] + src;
    mut pv: i32    = s32_of[regs::read32[state]];
    mut si: i32    = s32_of[regs::read32[state + 4]];
    mut pos: u32   = regs::read32[state + 8];
    limit[i = 0][i < count as i64][i += 1] {
        expr b: u32  = regs::read8[data + pos / 2] as u32;
        mut nib: u32 = b & 15;
        if[(pos & 1) != 0] {
            set nib = b >> 4;
        };
        expr stp: i32 = regs::read16[blob[] + steps + (si as u32) * 2] as i32;
        mut diff: i32 = stp >> 3;
        if[(nib & 1) != 0] { set diff = diff + (stp >> 2); };
        if[(nib & 2) != 0] { set diff = diff + (stp >> 1); };
        if[(nib & 4) != 0] { set diff = diff + stp; };
        if[(nib & 8) != 0] {
            set pv = pv - diff;
        } else {
            set pv = pv + diff;
        };
        if[pv > 32767] { set pv = 32767; };
        if[pv < 0 - 32768] { set pv = 0 - 32768; };
        if[(nib & 7) < 4] {
            set si = si - 1;
        } else {
            set si = si + 2 * ((nib & 7) as i32 - 3);
        };
        if[si < 0] { set si = 0; };
        if[si > 88] { set si = 88; };
        regs::write8[dst + (i as u32), ((pv >> 8) & 255) as u8];
        set pos = pos + 1;
    };
    regs::write32[state, bits_of[pv]];
    regs::write32[state + 4, bits_of[si]];
    regs::write32[state + 8, pos];
}

func adpcm_run[steps: u32, src: u32, dst: u32, count: u32] {
    adpcm_run_at[adpcm_default_state[], steps, src, dst, count];
}

// ── nine-patch panels ───────────────────────────────────────────────────

// which source cell (along one axis) target cell i of n shows: the first `lo` cells are the
// near margin, the last `hi` the far margin, everything between repeats the `mid` middle cells
func patch_axis[i: u32, n: u32, lo: u32, hi: u32, mid: u32, total: u32] return[u32] {
    if[i < lo] {
        return i;
    };
    if[i + hi >= n] {
        return total - (n - i);
    };
    return lo + (i - lo) % mid;
}

// index into a panel's source grid (gw cells wide) for target cell (i, j) of a w x h panel
func patch_index[
    i: u32,
    w: u32,
    left: u32,
    right: u32,
    mid_w: u32,
    gw: u32,
    j: u32,
    h: u32,
    top: u32,
    bottom: u32,
    mid_h: u32,
    gh: u32,
] return[u32] {
    return patch_axis[j, h, top, bottom, mid_h, gh] * gw + patch_axis[i, w, left, right, mid_w, gw];
}

/*
 * ── palette bank remapping ──────────────────────────────────────────────
 * Art packed with dynamic_palette refers to banks 0..k-1 of its own palette; once the
 * run-time allocator has chosen the physical banks (a table of k u32), the map entries
 * are rewritten to use them.
 */

// one text-background map entry with its bank (bits 12-15) replaced through `table`
func remap_entry[e: u32, table: u32] return[u32] {
    return (e & 4095) | (regs::read32[table + (e >> 12) * 4] << 12);
}

// rewrite `count` u16 map entries at `at` (VRAM or RAM)
func remap_banks[at: u32, count: u32, table: u32] {
    limit[i = 0][i < count as i64][i += 1] {
        expr a: u32 = at + (i as u32) * 2;
        expr e: u32 = regs::read16[a] as u32;
        regs::write16[a, remap_entry[e, table] as u16];
    };
}

// 8-bit art on a dynamic palette: rewrite `bytes` of pixel data at `at` (VRAM or RAM, a multiple
// of 2) through a 256-byte table of palette entries (VRAM takes 16-bit writes only)
func remap_pixels8[at: u32, bytes: u32, table: u32] {
    limit[i = 0][i < (bytes / 2) as i64][i += 1] {
        expr a: u32  = at + (i as u32) * 2;
        expr h: u32  = regs::read16[a] as u32;
        expr lo: u32 = regs::read8[table + (h & 255)] as u32;
        expr hi: u32 = regs::read8[table + (h >> 8)] as u32;
        regs::write16[a, (lo | (hi << 8)) as u16];
    };
}
