// Build-only regression fixture for runtime/gba/gba.ld.
//
// The i64 division and remainder make sigil emit calls to libgcc's __divdi3
// (_divdi3.o), which carries an EHABI .ARM.exidx section. The linker script
// must collect .ARM.exidx/.ARM.extab into the ROM .text output section; left
// orphaned, GNU ld places .ARM.exidx at __data_lma and the link fails with
// "section .ARM.exidx LMA ... overlaps section .data LMA ...".
//
// Built by tests/harness/gba.sig (tools/tasks/gba-build.sigs); not run in mGBA.
const EWRAM: u32 = 33554432;

func main[] {
    expr a: i64 = 1234567890123;
    expr b: i64 = 7;
    expr q = a / b;
    expr r = a % b;
    @unsafe {
        volatile_store[bitcast[EWRAM, ptr[i32]], q as i32];
        volatile_store[bitcast[EWRAM + 4, ptr[i32]], r as i32];
    };
}
