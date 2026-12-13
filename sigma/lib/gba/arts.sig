/*
 * gba/arts — pixel art from text into 4-bit tile memory (used for sprites
 * and background tiles). A picture is rows of wt * 8 characters separated by
 * newlines; its tiles are numbered row by row from `first` (1D layout).
 * '.' (or any other character) is colour 0, '1'..'9' colours 1..9, 'a'..'f'
 * colours 10..15.
 */

use[gba::regs];

func digit[ch: u8] return[u32] {
    if[ch >= 49 && ch <= 57] {
        return (ch - 48) as u32;
    };
    if[ch >= 97 && ch <= 102] {
        return (ch - 87) as u32;
    };
    return 0;
}

func art_to[mem: u32, first: u32, wt: u32, s: str] {
    mut pos: u32 = 0;
    mut ly: u32  = 0;
    limit[pos < len[s] as u32] {
        limit[tx = 0][tx < wt as i64][tx += 1] {
            mut px: u32 = 0;
            limit[k = 0][k < 8][k += 1] {
                set px = px | (digit[s[pos + (tx as u32) * 8 + (k as u32)]] << ((k as u32) * 4));
            };
            expr tile: u32 = first + (ly / 8) * wt + (tx as u32);
            regs::write32[mem + tile * 32 + (ly % 8) * 4, px];
        };
        set pos = pos + wt * 8 + 1;
        set ly  = ly + 1;
    };
}
