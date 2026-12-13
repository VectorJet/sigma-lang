// gba::save on a 128 KiB flash cart (build with GBA_SAVE=flash128):
// device selection and identification, the byte interface, and the dual-slot
// record store — write, read back, alternate slots, reject an out-of-range
// request, and recover the older copy after the newest is erased and its
// header overwritten with junk. Results land at EWRAM slot_base for run_check.
use[gba];
use[gba::save];

const RESULTS: u32 = 33554432;    // EWRAM slot_base

// unsafe: payload arrays are passed to the device layer by integer address
func main[] {
    @unsafe {
    // the ROM header says FLASH1M_V103: the 128 KiB chip must be found
    gba::write32[RESULTS + 0, save::select[save::DEV_FLASH128] as u32];
    gba::write32[RESULTS + 4, save::device[]];
    gba::write32[RESULTS + 8, save::capacity[]];
    gba::write32[RESULTS + 12, save::sector_size[]];

    // a 64-byte pattern payload
    mut a: array[u8, 64];
    mut i: u32 = 0;
    limit[i < 64][i += 1] {
        set a[i] = ((i * 7 + 3) % 251) as u8;
    };
    expr ap = bitcast[addr[a[0]], u32];

    // first save: slot 0, sequence 1
    gba::write32[RESULTS + 16, save::write_record[ap, 64] as u32];
    gba::write32[RESULTS + 20, save::record_valid[] as u32];
    mut out: array[u8, 64];
    set i = 0;
    limit[i < 64][i += 1] {
        set out[i] = 255;
    };
    expr n = save::read_record[bitcast[addr[out[0]], u32], 64];
    gba::write32[RESULTS + 24, n as u32];
    gba::write32[RESULTS + 28, same[bitcast[addr[out[0]], u32], ap, 64] as u32];
    gba::write32[RESULTS + 32, save::record_slot[]];

    // second save: the other slot, sequence 2
    set i = 0;
    limit[i < 64][i += 1] {
        set a[i] = ((i * 3 + 1) % 251) as u8;
    };
    gba::write32[RESULTS + 36, save::write_record[ap, 64] as u32];
    gba::write32[RESULTS + 40, save::record_slot[]];
    set i = 0;
    limit[i < 64][i += 1] {
        set out[i] = 0;
    };
    expr n2 = save::read_record[bitcast[addr[out[0]], u32], 64];
    gba::write32[RESULTS + 44, same[bitcast[addr[out[0]], u32], ap, 64] as u32];

    // the byte interface refuses a range that leaves the device
    expr bad = save::read_bytes[save::capacity[], ap, 4];
    gba::write32[RESULTS + 48, bad as u32];
    expr edge = save::read_bytes[save::capacity[] - 4, ap, 4];
    gba::write32[RESULTS + 52, edge as u32];

    // recovery: erase the newest slot and put a junk header in its place;
    // the older copy must still load with its own payload
    expr newest = save::record_slot[];
    expr slot_size: u32 = save::capacity[] / 2;
    expr slot_base: u32 = newest * slot_size;
    expr erased = save::erase_sector[slot_base];
    mut junk: array[u8, 24];
    set i = 0;
    limit[i < 24][i += 1] {
        set junk[i] = ((i * 11 + 5) % 251) as u8;
    };
    expr junked = save::write_bytes[slot_base, bitcast[addr[junk[0]], u32], 24];
    gba::write32[RESULTS + 56, (erased && junked) as u32];
    gba::write32[RESULTS + 60, save::record_valid[] as u32];
    gba::write32[RESULTS + 64, save::record_slot[]];
    set i = 0;
    limit[i < 64][i += 1] {
        set out[i] = 0;
    };
    expr n3 = save::read_record[bitcast[addr[out[0]], u32], 64];
    gba::write32[RESULTS + 68, n3 as u32];
    // the recovered copy is the first payload
    mut expect: array[u8, 64];
    set i = 0;
    limit[i < 64][i += 1] {
        set expect[i] = ((i * 7 + 3) % 251) as u8;
    };
    gba::write32[RESULTS + 72, same[bitcast[addr[out[0]], u32], bitcast[addr[expect[0]], u32], 64] as u32];

    // a payload larger than a slot is refused
    expr too_big = save::write_record[ap, save::record_capacity[] + 1];
    gba::write32[RESULTS + 76, (!too_big) as u32];
    gba::write32[RESULTS + 80, save::record_capacity[]];

    // the selection survives a re-probe: the chip still answers with its ID
    gba::write32[RESULTS + 84, save::select[save::DEV_FLASH128] as u32];
    gba::write32[RESULTS + 88, (save::device_id[] != 0) as u32];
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
