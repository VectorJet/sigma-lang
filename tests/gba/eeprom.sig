// gba::save on a 512-byte EEPROM cart (build with GBA_SAVE=eeprom):
// the bit-serial DMA3 interface behind read_bytes/write_bytes, unaligned
// ranges that need read-modify-write pages, and the record store in its two
// 256-byte slots. Results land at EWRAM base for run_check.
use[gba];
use[gba::save];

const RESULTS: u32 = 33554432;    // EWRAM base

func main[] {
    // unsafe: payload arrays are passed to the device layer by integer address
    @unsafe {
        save::use_eeprom512[];
        gba::write32[RESULTS + 0, save::device[]];
        gba::write32[RESULTS + 4, save::capacity[]];
        gba::write32[RESULTS + 8, save::sector_size[]];

        // an unaligned 16-byte range inside one page
        mut a: array[u8, 16];
        mut i: u32 = 0;
        limit[i < 16][i += 1] {
            set a[i] = ((i * 5 + 1) % 251) as u8;
        };
        expr ap = bitcast[addr[a[0]], u32];
        gba::write32[RESULTS + 12, save::write_bytes[4, ap, 16] as u32];
        mut b: array[u8, 16];
        set i = 0;
        limit[i < 16][i += 1] {
            set b[i] = 0;
        };
        expr bp = bitcast[addr[b[0]], u32];
        gba::write32[RESULTS + 16, save::read_bytes[4, bp, 16] as u32];
        gba::write32[RESULTS + 20, same[ap, bp, 16] as u32];
        gba::write32[RESULTS + 24, b[0] as u32];
        gba::write32[RESULTS + 28, b[15] as u32];

        // the record store: two slots of 256 bytes, 232 usable payload bytes
        gba::write32[RESULTS + 32, save::write_record[ap, 16] as u32];
        gba::write32[RESULTS + 36, save::record_valid[] as u32];
        expr n = save::read_record[bp, 16];
        gba::write32[RESULTS + 40, n as u32];
        gba::write32[RESULTS + 44, same[ap, bp, 16] as u32];
        gba::write32[RESULTS + 48, save::record_slot[]];
        gba::write32[RESULTS + 52, save::record_capacity[]];

        // a second save goes to the other slot and is the one read back
        set i = 0;
        limit[i < 16][i += 1] {
            set a[i] = ((i * 4 + 2) % 251) as u8;
        };
        gba::write32[RESULTS + 56, save::write_record[ap, 16] as u32];
        gba::write32[RESULTS + 60, save::record_slot[]];
        set i = 0;
        limit[i < 16][i += 1] {
            set b[i] = 0;
        };
        expr n2 = save::read_record[bp, 16];
        gba::write32[RESULTS + 64, (n2 == 16) as u32];
        gba::write32[RESULTS + 68, same[ap, bp, 16] as u32];
    };
}

// do the n bytes at a and b agree?
private @unsafe func same[a: u32, b: u32, n: u32] return[bool] {
    mut i: u32 = 0;
    limit[i < n][i += 1] {
        if[deref[bitcast[a + i, ptr[u8]]] != deref[bitcast[b + i, ptr[u8]]]] {
            return false;
        };
    };
    return true;
}
