// The runtime closure allocator uses the `runtime` region of the shared EWRAM
// ownership map (runtime/gba/ewram.json): it fills its own 64 KiB, never the
// adjacent `assets` region (one block of the region less its 4-byte header
// fits exactly), and a request past the window is a clean
// out-of-memory panic (the null-dereference colour, then __gba_hang).
use[gba];

foreign "C" {
    func __sigma_alloc[n: i64] return[voidptr];
}

const RUNTIME: u32 = 33554432;    // 0x02000000, the map's runtime region
const ASSETS: u32 = 33619968;     // 0x02010000, the map's assets region

#[unsafe_ffi]
func main[] {
    // sentinels in the next region, which this allocator must never touch
    gba::write32[ASSETS, 2863311530];          // 0xAAAAAAAA
    gba::write32[ASSETS + 4, 2863311530];
    @unsafe {
        expr p = __sigma_alloc[65532];            // the runtime region less its 4-byte block header
        gba::write32[ASSETS + 8, bitcast[p, u32]];
    };
    // the successful allocation starts past the header at the region base and is zeroed
    gba::write32[ASSETS + 12, gba::read32[RUNTIME + 4]];
    gba::write32[ASSETS + 16, gba::read32[RUNTIME + 65532]];
    // four more bytes do not fit: fail before writing anything else
    @unsafe {
        expr q = __sigma_alloc[4];
        gba::write32[ASSETS + 20, bitcast[q, u32]];
    };
}
