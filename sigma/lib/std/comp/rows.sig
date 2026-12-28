/*
 * std/comp/rows — which places of a row in std/comp/matcher are worth a look,
 * found for all of them at once.
 */

mode[functional];

use[std::core::integers];
use[UNALIGNED, peek64 from std::comp::wire];

const EACH_BYTE: u64         = 0x0101010101010101;
private const LOW_SEVEN: u64 = 0x7f7f7f7f7f7f7f7f;
// brings bit 0 of every byte together in the top one
private const GATHER: u64 = 0x0102040810204080;

/*
 * Have the cache lines at three addresses on their way before they are
 * needed. It is only a hint, and any address will do, so nothing can go
 * wrong. The assembler does not know the instructions by name:
 * prfm pldl1keep, [x0], [x1] and [x2]; prefetcht0 [rdi], [rsi] and [rdx];
 * prefetch.r 0(a0), 0(a1) and 0(a2), which do nothing on processors without.
 */
// unsafe: only a hint, any addresses will do
internal isolated @unsafe func fetch_row[a: i64, b: i64, c: i64] = @asm aarch64 {
    .word 0xf9800000
    .word 0xf9800020
    .word 0xf9800040
};

// unsafe: only a hint, any addresses will do
internal isolated @unsafe func fetch_row[a: i64, b: i64, c: i64] = @asm x86_64 {
    .byte 0x0f, 0x18, 0x0f
    .byte 0x0f, 0x18, 0x0e
    .byte 0x0f, 0x18, 0x0a
};

// unsafe: only a hint, any addresses will do
internal isolated @unsafe func fetch_row[a: i64, b: i64, c: i64] = @asm riscv64 {
    .word 0x00156013
    .word 0x0015e013
    .word 0x00166013
};

// unsafe: only a hint, any addresses will do
internal isolated @unsafe func fetch_row[a: i64, b: i64, c: i64] = @asm arm32 {
    mov r0, r0
};

// Whether fetch_line does anything; where it does not, there is fetch_row.
const FETCHES_LINES: bool = @ctx[].target == "amd64" || @ctx[].target == "arm64";

// One cache line, without a call.
// unsafe: only a hint, any address will do
internal isolated @unsafe func fetch_line[a: i64] = @sigil {
    %a = arg a
    %p = bitcast i64 %a to ptr(u8)
    prefetch ptr(u8) %p
    ret void
};

// a bit for each byte that is the same in both words
internal isolated func bytes_same[a: u64, b: u64] return[u64] {
    expr x  = a ^^ b;
    expr no = ((x & LOW_SEVEN) +% LOW_SEVEN) | x | LOW_SEVEN;
    return ((~no >> 7) *% GATHER) >> 56;
}

/*
 * A bit for each place of a wide row that has this tag, and above those a bit
 * for each that has this sixth byte. The row's tags are at `tags`, one for
 * each place, and as many sixth bytes come right after them.
 */
// unsafe: the tags and sixth bytes of the whole row must be readable
internal @unsafe func masks_by_words[tags: i64, places: i64, tag: i64, sixth: i64] return[u64] {
    mut both: u64 = 0;
    mut k: i64    = 0;
    limit[k < places << 1] {
        mut want = tag as u64;
        if[k >= places] { set want = sixth as u64; };
        set both = both | (bytes_same[peek64[tags +% k], want *% EACH_BYTE] << (k as[truncate, u64]));
        set k    = k +% 8;
    };
    return both;
}

/*
 * The same for rows of 32 and of 16, sixteen bytes at a time, with what every
 * arm64 and amd64 processor has. For arm64 the assembler does not know all of
 * it by name. The words of masks_of_32 are, around the constant with a bit
 * for each byte of eight:
 *
 *   ld1 {v0.16b-v3.16b}, [x0];  dup v4.16b, w1;  dup v5.16b, w2
 *   dup v6.2d, x3
 *   cmeq v0, v0, v4;  cmeq v1, v1, v4;  cmeq v2, v2, v5;  cmeq v3, v3, v5
 *   and v0, v0, v6;  and v1, v1, v6;  and v2, v2, v6;  and v3, v3, v6
 *   addp v0, v0, v1;  addp v2, v2, v3;  addp v0, v0, v2;  addp v0, v0, v0
 *   fmov x0, d0
 *
 * masks_of_16 loads v0 and v1 alone, compares them with v4 and v5, and adds
 * neighbours three times, which leaves the result twice, side by side. The
 * others are never called, see parse_rows in matcher.
 */
// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_32[tags: i64, tag: i64, sixth: i64] return[u64] = @asm aarch64 {
    .word 0x4c402000
    .word 0x4e010c24
    .word 0x4e010c45
    movz x3, #0x0201
    movk x3, #0x0804, lsl #16
    movk x3, #0x2010, lsl #32
    movk x3, #0x8040, lsl #48
    .word 0x4e080c66
    .word 0x6e248c00
    .word 0x6e248c21
    .word 0x6e258c42
    .word 0x6e258c63
    .word 0x4e261c00
    .word 0x4e261c21
    .word 0x4e261c42
    .word 0x4e261c63
    .word 0x4e21bc00
    .word 0x4e23bc42
    .word 0x4e22bc00
    .word 0x4e20bc00
    .word 0x9e660000
};

// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_32[tags: i64, tag: i64, sixth: i64] return[u64] = @asm x86_64 {
    movd xmm4, esi
    movd xmm5, edx
    punpcklbw xmm4, xmm4
    punpcklbw xmm5, xmm5
    pshuflw xmm4, xmm4, 0
    pshuflw xmm5, xmm5, 0
    pshufd xmm4, xmm4, 0
    pshufd xmm5, xmm5, 0
    movdqu xmm0, [rdi]
    movdqu xmm1, [rdi + 16]
    movdqu xmm2, [rdi + 32]
    movdqu xmm3, [rdi + 48]
    pcmpeqb xmm0, xmm4
    pcmpeqb xmm1, xmm4
    pcmpeqb xmm2, xmm5
    pcmpeqb xmm3, xmm5
    pmovmskb eax, xmm0
    pmovmskb ecx, xmm1
    shl ecx, 16
    or eax, ecx
    pmovmskb edx, xmm2
    pmovmskb ecx, xmm3
    shl ecx, 16
    or edx, ecx
    shl rdx, 32
    or rax, rdx
};

// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_32[tags: i64, tag: i64, sixth: i64] return[u64] = @asm riscv64 {
    li a0, 0
};

// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_32[tags: i64, tag: i64, sixth: i64] return[u64] = @asm arm32 {
    mov r0, #0
    mov r1, #0
};

// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_16[tags: i64, tag: i64, sixth: i64] return[u64] = @asm aarch64 {
    .word 0x4c40a000
    .word 0x4e010c24
    .word 0x4e010c45
    movz x3, #0x0201
    movk x3, #0x0804, lsl #16
    movk x3, #0x2010, lsl #32
    movk x3, #0x8040, lsl #48
    .word 0x4e080c66
    .word 0x6e248c00
    .word 0x6e258c21
    .word 0x4e261c00
    .word 0x4e261c21
    .word 0x4e21bc00
    .word 0x4e20bc00
    .word 0x4e20bc00
    .word 0x9e660000
};

// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_16[tags: i64, tag: i64, sixth: i64] return[u64] = @asm x86_64 {
    movd xmm4, esi
    movd xmm5, edx
    punpcklbw xmm4, xmm4
    punpcklbw xmm5, xmm5
    pshuflw xmm4, xmm4, 0
    pshuflw xmm5, xmm5, 0
    pshufd xmm4, xmm4, 0
    pshufd xmm5, xmm5, 0
    movdqu xmm0, [rdi]
    movdqu xmm1, [rdi + 16]
    pcmpeqb xmm0, xmm4
    pcmpeqb xmm1, xmm5
    pmovmskb eax, xmm0
    pmovmskb ecx, xmm1
    shl ecx, 16
    or eax, ecx
};

// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_16[tags: i64, tag: i64, sixth: i64] return[u64] = @asm riscv64 {
    li a0, 0
};

// unsafe: the tags and sixth bytes of the whole row must be readable
internal isolated @unsafe func masks_of_16[tags: i64, tag: i64, sixth: i64] return[u64] = @asm arm32 {
    mov r0, #0
    mov r1, #0
};

/*
 * The first sixteen bits alone, for rows without sixth bytes; what is above
 * them means nothing. For arm64 it is as masks_of_16 is, with v0 only.
 */
/*
 * Which of the sixteen bytes at `tags` are `tag`, from the one `latest` on and
 * round: see first_place. The byte 0 is left out.
 */
// unsafe: sixteen bytes at `tags` must be readable, and latest must be below 16
internal @unsafe func tags_from[tags: i64, tag: i64, latest: i64] return[u64] {
    if[NARROWS] {
        // half a byte each, which takes one step instead of three
        expr set_ = halves_of_16[tags, tag] & 0x8888888888888880;
        return (set_ >> ((latest *% 4) as[truncate, u64])) | (set_ << (((64 -% latest *% 4) & 63) as u64));
    };
    mut both: u64 = 0;
    if[UNALIGNED] { set both = tags_of_16[tags, tag]; } else { set both = masks_by_words[tags, 8, tag, tag]; };
    expr set_ = both & 0xfffe;
    return ((set_ | (set_ << 16)) >> (latest as u64)) & 0xffff;
}

private const NARROWS: bool = @ctx[].target == "arm64";

// how far from `latest` the first of tags_from is, which must not be 0
internal isolated func first_place[hits: u64] return[i64] {
    if[NARROWS] { return (integers::ctz[hits] >> 2) as i64; };
    return integers::ctz[hits] as i64;
}

// for each of the sixteen bytes at `tags` four bits, all set if it is `tag`
// unsafe: sixteen bytes at `tags` must be readable
private isolated @unsafe func halves_of_16[tags: i64, tag: i64] return[u64] = @asm aarch64 {
    .word 0x4c407000
    .word 0x4e010c24
    .word 0x6e248c00
    .word 0x0f0c8400
    .word 0x9e660000
};

// unsafe: never called, see NARROWS
private isolated @unsafe func halves_of_16[tags: i64, tag: i64] return[u64] = @asm x86_64 {
    xor eax, eax
};

// unsafe: never called, see NARROWS
private isolated @unsafe func halves_of_16[tags: i64, tag: i64] return[u64] = @asm riscv64 {
    li a0, 0
};

// unsafe: never called, see NARROWS
private isolated @unsafe func halves_of_16[tags: i64, tag: i64] return[u64] = @asm arm32 {
    mov r0, #0
    mov r1, #0
};

// unsafe: sixteen bytes at `tags` must be readable
internal isolated @unsafe func tags_of_16[tags: i64, tag: i64] return[u64] = @asm aarch64 {
    .word 0x4c407000
    .word 0x4e010c24
    movz x3, #0x0201
    movk x3, #0x0804, lsl #16
    movk x3, #0x2010, lsl #32
    movk x3, #0x8040, lsl #48
    .word 0x4e080c66
    .word 0x6e248c00
    .word 0x4e261c00
    .word 0x4e20bc00
    .word 0x4e20bc00
    .word 0x4e20bc00
    .word 0x9e660000
};

// unsafe: sixteen bytes at `tags` must be readable
internal isolated @unsafe func tags_of_16[tags: i64, tag: i64] return[u64] = @asm x86_64 {
    movd xmm4, esi
    punpcklbw xmm4, xmm4
    pshuflw xmm4, xmm4, 0
    pshufd xmm4, xmm4, 0
    movdqu xmm0, [rdi]
    pcmpeqb xmm0, xmm4
    pmovmskb eax, xmm0
};

// unsafe: sixteen bytes at `tags` must be readable
internal isolated @unsafe func tags_of_16[tags: i64, tag: i64] return[u64] = @asm riscv64 {
    li a0, 0
};

// unsafe: sixteen bytes at `tags` must be readable
internal isolated @unsafe func tags_of_16[tags: i64, tag: i64] return[u64] = @asm arm32 {
    mov r0, #0
    mov r1, #0
};
