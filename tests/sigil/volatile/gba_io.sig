// MMIO from Sigma: volatile_load / volatile_store at a fixed address, built for
// arm32 by `tools/tasks/sigil/volatile.sigs` (never run: 0x4000000 is GBA video memory).
export func poke[a: u32, v: u16] {
    @unsafe {
        volatile_store[bitcast[a, ptr[u16]], v];
        volatile_store[bitcast[a, ptr[u16]], v + 1];
    };
}
export func peek[a: u32] return[u16] {
    @unsafe {
        expr x = volatile_load[bitcast[a, ptr[u16]]];
        expr y = volatile_load[bitcast[a, ptr[u16]]];
        return x + y;
    };
}
func main[] {
    poke[67108864, 3];
    peek[67108864];
}
