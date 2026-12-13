// Mode-3 framebuffer smoke test. Check the origin and the two adjacent
// gradient values at x=15 and x=16; the full-screen gradient lives in
// examples/gba/colors.sig, while this fixture keeps the emulator test fast.
const REG_DISPCNT: u32 = 67108864;
const VRAM: u32 = 100663296;

func main[] {
    @unsafe {
        volatile_store[bitcast[REG_DISPCNT, ptr[u16]], 1027];
        volatile_store[bitcast[VRAM, ptr[u16]], 0];
        volatile_store[bitcast[VRAM + 30, ptr[u16]], 1];
        volatile_store[bitcast[VRAM + 32, ptr[u16]], 1026];
    };
}
