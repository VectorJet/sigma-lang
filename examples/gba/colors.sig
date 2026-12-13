// First Sigma program on a Game Boy Advance: mode 3 (240x160, 15-bit colour)
// filled with a diagonal gradient. Build with tools/gba/build_rom.sh.
const REG_DISPCNT: u32 = 67108864;
const VRAM: u32        = 100663296;

func put[x: u32, y: u32, c: u16] {
    @unsafe {
        expr px = bitcast[VRAM + (y * 240 + x) * 2, ptr[u16]];
        volatile_store[px, c];
    };
}

func main[] {
    @unsafe {
        volatile_store[bitcast[REG_DISPCNT, ptr[u16]], 1027];
    };
    limit[y = 0][y < 160][y += 1] {
        limit[x = 0][x < 240][x += 1] {
            expr xs     = x as u32;
            expr ys     = y as u32;
            expr r: u16 = (xs >> 3) as u16;
            expr g: u16 = (ys >> 2) as u16;
            expr b: u16 = ((xs + ys) >> 4) as u16;
            put[xs, ys, r | (g << 5) | (b << 10)];
        };
    };
}
