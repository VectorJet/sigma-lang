// gba/regs — Game Boy Advance memory map and register access (GBATEK).
// Every access is volatile: the optimizer never merges, reorders or drops
// them. Addresses are u32 (the GBA has 32-bit pointers).

const IO: u32           = 67108864; // 0x04000000
const REG_DISPCNT: u32  = 67108864; // display control
const REG_DISPSTAT: u32 = 67108868; // vblank/hblank flags and irq enables
const REG_VCOUNT: u32   = 67108870; // current scanline 0..227 (160.. = vblank)
const REG_KEYINPUT: u32 = 67109168; // buttons, 0 = pressed
const REG_IME: u32      = 67109384; // interrupt master enable
const REG_IE: u32       = 67109376; // interrupt enable
const REG_IF: u32       = 67109378; // interrupt flags

const PALRAM: u32      = 83886080;  // 0x05000000, 1 KiB
const VRAM: u32        = 100663296; // 0x06000000, 96 KiB
const OAM: u32         = 117440512; // 0x07000000, 1 KiB
const FRAME_COUNT: u32 = 50364404;  // 0x03007FF4: vblanks counted by the irq handler
const EWRAM: u32       = 33554432;  // 0x02000000, 256 KiB
const IWRAM: u32       = 50331648;  // 0x03000000, 32 KiB

func read8[a: u32] return[u8] {
    @unsafe {
        return volatile_load[bitcast[a, ptr[u8]]];
    };
}

func read16[a: u32] return[u16] {
    @unsafe {
        return volatile_load[bitcast[a, ptr[u16]]];
    };
}

func read32[a: u32] return[u32] {
    @unsafe {
        return volatile_load[bitcast[a, ptr[u32]]];
    };
}

func write8[a: u32, v: u8] {
    @unsafe {
        volatile_store[bitcast[a, ptr[u8]], v];
    };
}

func write16[a: u32, v: u16] {
    @unsafe {
        volatile_store[bitcast[a, ptr[u16]], v];
    };
}

func write32[a: u32, v: u32] {
    @unsafe {
        volatile_store[bitcast[a, ptr[u32]], v];
    };
}
