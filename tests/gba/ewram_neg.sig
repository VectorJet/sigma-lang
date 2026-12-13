// A negative i64 request must be rejected before any narrowing or zeroing.
// The old code truncated -1 to 0xFFFFFFFF, wrapped the alignment add, and
// returned the heap base as if a zero-byte allocation had succeeded.
use[gba];

foreign "C" {
    func __sigma_alloc[n: i64] return[voidptr];
}

const RUNTIME: u32 = 33554432;    // 0x02000000
const ASSETS: u32 = 33619968;     // 0x02010000

#[unsafe_ffi]
func main[] {
    gba::write32[RUNTIME, 2863311530];         // 0xAAAAAAAA
    gba::write32[ASSETS, 2863311530];
    @unsafe {
        expr q = __sigma_alloc[0 - 1];
        gba::write32[ASSETS + 4, 1];
    };
}
