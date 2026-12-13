// A request larger than u32 must be rejected before the i64 size is narrowed
// to u32. Truncating 0x1_0000_0004 would make it look like a 4-byte request
// (and the old allocator would then zero the full i64 size). The allocator
// must instead panic without touching either the runtime or asset region.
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
        expr q = __sigma_alloc[4294967300];       // 0x1_0000_0004
        gba::write32[ASSETS + 4, 1];
    };
}
