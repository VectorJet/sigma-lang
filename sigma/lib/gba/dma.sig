// gba/dma — DMA channel 3 (GBATEK "GBA DMA Transfers"). The CPU is halted
// while a transfer runs, so these return when the data has moved.

use[gba::regs];

const DMA3_SAD: u32 = 67109076; // 0x040000D4 source address
const DMA3_DAD: u32 = 67109080; // 0x040000D8 destination address
const DMA3_CNT: u32 = 67109084; // 0x040000DC count (low half), control (high half)

mut fill_word: u32 = 0;

// control word = (0x8500 << 16) | count: enable, 32-bit units, source fixed
// fill `words` 32-bit words at dst (4-aligned) with `value`
func fill32[dst: u32, value: u32, words: u32] {
    set fill_word = value;
    @unsafe {
        regs::write32[DMA3_SAD, bitcast[addr[fill_word], u32]];
    };
    regs::write32[DMA3_DAD, dst];
    // count in the low half, control (enable | 32-bit | fixed source) in the high
    regs::write32[DMA3_CNT, words | 2231369728];
}

// copy `words` 32-bit words from src to dst (both 4-aligned)
func copy32[dst: u32, src: u32, words: u32] {
    regs::write32[DMA3_SAD, src];
    regs::write32[DMA3_DAD, dst];
    // enable | 32-bit units, incrementing both addresses
    regs::write32[DMA3_CNT, words | 2214592512];
}
