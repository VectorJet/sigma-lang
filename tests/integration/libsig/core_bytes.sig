// libsig core: memory (alignment, typed access) and bytes (bulk ops, endian).
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::core::memory];
use[std::core::bytes];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func main[] {
    // ---- memory: arithmetic ----
    check[memory::is_pow2[64] && !memory::is_pow2[0] && !memory::is_pow2[12], "is_pow2"];
    check[memory::align_up[13, 8] == 16 && memory::align_up[16, 8] == 16, "align_up"];
    check[memory::align_down[13, 8] == 8, "align_down"];
    check[memory::is_aligned[24, 8] && !memory::is_aligned[25, 8], "is_aligned"];
    check[memory::padding_for[13, 8] == 3, "padding_for"];
    check[memory::log2_floor[1] == 0 && memory::log2_floor[4096] == 12 && memory::log2_floor[5000] == 12 && memory::log2_floor[0] == 0 - 1, "log2_floor"];
    check[memory::next_pow2[0] == 1 && memory::next_pow2[5] == 8 && memory::next_pow2[64] == 64, "next_pow2"];
    check[memory::overlaps[0, 10, 9, 5] && !memory::overlaps[0, 10, 10, 5] && !memory::overlaps[10, 5, 0, 10], "overlaps"];

    // ---- buffers ----
    mut a: array[u8, 64];
    mut b: array[u8, 64];
    expr pa = bitcast[addr[a], i64];
    expr pb = bitcast[addr[b], i64];
    bytes::fill[pa, 0, 64];
    check[bytes::is_zero[pa, 64], "fill zero"];
    bytes::fill[pa + 3, 170, 41];     // unaligned start, word body, byte tail
    check[memory::load_u8[pa + 2] == 0 && memory::load_u8[pa + 3] == 170 && memory::load_u8[pa + 43] == 170 && memory::load_u8[pa + 44] == 0, "fill edges"];
    check[!bytes::is_zero[pa, 64], "not zero"];

    // copy: aligned fast path and unaligned slow path
    mut i: i64 = 0;
    limit[i < 64][i += 1] { memory::store_u8[pa + i, i as u8]; };
    bytes::fill[pb, 0, 64];
    bytes::copy[pb, pa, 64];
    check[bytes::equal[pa, pb, 64], "copy aligned"];
    bytes::fill[pb, 0, 64];
    bytes::copy[pb + 1, pa + 3, 20];
    check[memory::load_u8[pb] == 0 && memory::load_u8[pb + 1] == 3 && memory::load_u8[pb + 20] == 22 && memory::load_u8[pb + 21] == 0, "copy unaligned"];

    // move with overlap, both directions
    limit[i < 64][i += 1] { memory::store_u8[pa + i, i as u8]; };
    set i = 0;
    limit[i < 64][i += 1] { memory::store_u8[pa + i, i as u8]; };
    bytes::move[pa + 4, pa, 20];       // forward overlap (dst > src)
    check[memory::load_u8[pa + 4] == 0 && memory::load_u8[pa + 23] == 19 && memory::load_u8[pa + 24] == 24, "move up"];
    bytes::move[pa, pa + 2, 20];       // backward overlap (dst < src)
    check[memory::load_u8[pa] == 2 && memory::load_u8[pa + 2] == 0 && memory::load_u8[pa + 19] == 17, "move down"];

    // compare is by unsigned byte
    memory::store_u8[pb, 200];
    memory::store_u8[pa, 100];
    check[bytes::compare[pb, pa, 1] > 0 && bytes::compare[pa, pb, 1] < 0 && bytes::compare[pa, pa, 8] == 0, "compare"];

    // find / rfind
    bytes::fill[pa, 7, 64];
    memory::store_u8[pa + 10, 9];
    memory::store_u8[pa + 50, 9];
    check[bytes::find[pa, 64, 9] == 10 && bytes::rfind[pa, 64, 9] == 50 && bytes::find[pa, 64, 1] == 0 - 1 && bytes::rfind[pa, 64, 1] == 0 - 1, "find"];

    // endian: wire formats at odd addresses
    bytes::write_le32[pa + 1, 0x01020304];
    check[memory::load_u8[pa + 1] == 4 && memory::load_u8[pa + 4] == 1, "write_le32"];
    check[bytes::read_le32[pa + 1] == 0x01020304 && bytes::read_be32[pa + 1] == 0x04030201, "read 32"];
    bytes::write_be32[pa + 1, 0x01020304];
    check[memory::load_u8[pa + 1] == 1 && bytes::read_be32[pa + 1] == 0x01020304, "write_be32"];
    bytes::write_le16[pa + 3, 0xA1B2];
    check[bytes::read_le16[pa + 3] == 0xA1B2 && bytes::read_be16[pa + 3] == 0xB2A1, "16 bit"];
    bytes::write_be16[pa + 3, 0xA1B2];
    check[bytes::read_be16[pa + 3] == 0xA1B2, "be16"];
    bytes::write_le64[pa + 5, 0x1122334455667788];
    check[memory::load_u8[pa + 5] == 0x88 && bytes::read_le64[pa + 5] == 0x1122334455667788, "le64"];
    bytes::write_be64[pa + 5, 0x1122334455667788];
    check[memory::load_u8[pa + 5] == 0x11 && bytes::read_be64[pa + 5] == 0x1122334455667788, "be64"];
    check[bytes::swap16[0x1234] == 0x3412 && bytes::swap32[0x01020304] == 0x04030201, "swap"];

    // typed word access and swap_i64
    memory::store_i64[pa, 5];
    memory::store_i64[pa + 8, 9];
    memory::swap_i64[pa, pa + 8];
    check[memory::load_i64[pa] == 9 && memory::load_i64[pa + 8] == 5, "swap_i64"];
    io::out["ok\n"];
}
