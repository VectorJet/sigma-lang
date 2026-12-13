// .data is copied from ROM to IWRAM and .bss zeroed by crt0 before main.
const VRAM: u32 = 100663296;
mut init: u32 = 12345;
mut zero: u32 = 0;
mut table: array[u32, 4];

func main[] {
    set zero = zero + init + 1;
    set table[2] = zero;
    @unsafe {
        volatile_store[bitcast[VRAM, ptr[u32]], init];
        volatile_store[bitcast[VRAM + 4, ptr[u32]], zero];
        volatile_store[bitcast[VRAM + 8, ptr[u32]], table[0]];
        volatile_store[bitcast[VRAM + 12, ptr[u32]], table[2]];
    };
}
