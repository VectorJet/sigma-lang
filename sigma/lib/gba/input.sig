// gba/input — the ten buttons. KEYINPUT reads 0 for a pressed key; held
// flips that so a set bit means pressed.

use[gba::regs];

const KEY_A: u16      = 1;
const KEY_B: u16      = 2;
const KEY_SELECT: u16 = 4;
const KEY_START: u16  = 8;
const KEY_RIGHT: u16  = 16;
const KEY_LEFT: u16   = 32;
const KEY_UP: u16     = 64;
const KEY_DOWN: u16   = 128;
const KEY_R: u16      = 256;
const KEY_L: u16      = 512;

func held[] return[u16] {
    return (regs::read16[regs::REG_KEYINPUT] ^^ 1023) & 1023;
}

// keys that went down between two samples
func pressed[now: u16, before: u16] return[u16] {
    return now & (before ^^ 1023);
}
