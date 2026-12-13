/*
 * gba/save — cartridge save devices and a recoverable save record.
 *
 * The GBA save space is not one memory: SRAM is a plain 32 KiB byte array,
 * Flash is command-driven with 4 KiB sectors, and EEPROM is a bit-serial
 * device reached through DMA 3. A ROM also declares one device in its header,
 * so the emulator/cart picks the hardware before the program runs.
 *
 * The backends:
 *   SRAM        32 KiB at 0x0E000000, byte access (the default, and the tag
 *               runtime/gba/crt0.s emits unless the build names another)
 *   Flash 64K   0x0E000000, 16 x 4 KiB sectors, AMD command set
 *   Flash 128K  0x0E000000, two 64 KiB banks of 16 sectors, B0 bank select
 *   EEPROM      512 B or 8 KiB, 8-byte pages, DMA3 bit stream
 *
 * A game selects its device once at startup: use_sram, use_flash64,
 * use_flash128, use_eeprom512 or use_eeprom8k. The device is then hidden
 * behind read_bytes / write_bytes / erase_sector, and the byte helpers below.
 * All of this runs from IWRAM: Flash reads and SRAM share the cartridge bus
 * with ROM, so code executing from ROM cannot touch them.
 *
 * ---- records ----
 *
 * write_record / read_record keep two copies ("slots") of one caller-defined
 * payload, alternating slots and selecting the newest valid copy on load. Each
 * copy has a header (magic, format version, sequence, length, CRCs); a torn or
 * corrupted newest slot is ignored and the older one is recovered. Writing the
 * older slot keeps the newest intact if power fails during a save. Payloads up
 * to record_capacity[] bytes are accepted.
 *
 *   Flash 128K: 2 x 64 KiB slots       Flash 64K: 2 x 32 KiB slots
 *   SRAM:       2 x 16 KiB slots       EEPROM:   2 x capacity/2 slots
 *
 * A save write erases only the sectors the new copy touches. Checksums are
 * CRC-32 (IEEE). This is deliberately not an Emerald save parser: it is the
 * device layer and record format a game can build its own save contents on.
 */

use[gba::regs];

const SAVE_BASE: u32   = 234881024; // 0x0E000000, SRAM / Flash window
const EEPROM_BASE: u32 = 218103808; // 0x0D000000, EEPROM (DMA only)

const DEV_SRAM: u32      = 0;
const DEV_FLASH64: u32   = 1;
const DEV_FLASH128: u32  = 2;
const DEV_EEPROM512: u32 = 3;
const DEV_EEPROM8K: u32  = 4;

const SECTOR: u32     = 4096;
const FLASH_BANK: u32 = 65536;

// record header: +0 magic, +4 version (u16), +6 header length (u16),
// +8 sequence, +12 payload length, +16 payload CRC, +20 header CRC
const HDR: u32            = 24;
const RECORD_MAGIC: u32   = 1163280723; // 0x45564153: "SAVE" in little-endian
const RECORD_VERSION: u32 = 1;
const NO_SLOT: u32        = 4294967295;

const DMA3_SAD: u32 = 67109076; // 0x040000D4
const DMA3_DAD: u32 = 67109080; // 0x040000D8
const DMA3_CNT: u32 = 67109084; // 0x040000DC

mut g_device: u32 = DEV_SRAM;
mut g_bank: u32   = 0; // Flash 128K bank currently selected

// the two record headers, and what the last scan found
mut g_hdr0: array[u8, 24];
mut g_hdr1: array[u8, 24];
mut g_seq0: u32       = 0;
mut g_seq1: u32       = 0;
mut g_len0: u32       = 0;
mut g_len1: u32       = 0;
mut g_crc0: u32       = 0;
mut g_crc1: u32       = 0;
mut g_valid0: bool    = false;
mut g_valid1: bool    = false;
mut g_newest: u32     = NO_SLOT;
mut g_newest_seq: u32 = 0;

// ---- device selection ----------------------------------------------------

func use_sram[] {
    set g_device = DEV_SRAM;
    set g_bank   = 0;
}

/*
 * Select and identify a 64 KiB flash chip. False when the ID is not a chip
 * this driver can program byte-wise (Atmel's 128-byte sectors are not). The
 * unlock sequence is the first access to the save region, which is how the
 * hardware (and an emulator) is told a flash chip, not SRAM, is present.
 */
func use_flash64[] return[bool] {
    set g_device = DEV_FLASH64;
    set g_bank   = 0;
    expr id      = flash_id[];
    return id == 54463 || id == 7362 || id == 6962; // D4BF, 1CC2, 1B32
}

// Select and identify a 128 KiB flash chip (Sanyo or Macronix). Bank 1 must be
// selected once: that is what makes the upper 64 KiB addressable, and what an
// emulator uses to tell a 128 KiB part from a 64 KiB one.
func use_flash128[] return[bool] {
    set g_device = DEV_FLASH128;
    set g_bank   = 0;
    select_bank[1];
    select_bank[0];
    expr id = flash_id[];
    return id == 4962 || id == 2498; // 1362, 09C2
}

func use_eeprom512[] {
    set g_device = DEV_EEPROM512;
    set g_bank   = 0;
}

func use_eeprom8k[] {
    set g_device = DEV_EEPROM8K;
    set g_bank   = 0;
}

// select by DEV_*; EEPROM cannot be told apart, so it is not probed here
func select[kind: u32] return[bool] {
    if[kind == DEV_SRAM] {
        use_sram[];
        return true;
    };
    if[kind == DEV_FLASH64] {
        return use_flash64[];
    };
    if[kind == DEV_FLASH128] {
        return use_flash128[];
    };
    if[kind == DEV_EEPROM512] {
        use_eeprom512[];
        return true;
    };
    if[kind == DEV_EEPROM8K] {
        use_eeprom8k[];
        return true;
    };
    return false;
}

func device[] return[u32] {
    return g_device;
}

func capacity[] return[u32] {
    if[g_device == DEV_FLASH64] {
        return 65536;
    };
    if[g_device == DEV_FLASH128] {
        return 131072;
    };
    if[g_device == DEV_EEPROM512] {
        return 512;
    };
    if[g_device == DEV_EEPROM8K] {
        return 8192;
    };
    return 32768; // SRAM
}

// 0 for devices without erase (SRAM, EEPROM)
func sector_size[] return[u32] {
    if[g_device == DEV_FLASH64 || g_device == DEV_FLASH128] {
        return SECTOR;
    };
    return 0;
}

// the chip ID last read for Flash, or 0
func device_id[] return[u32] {
    if[g_device == DEV_FLASH64 || g_device == DEV_FLASH128] {
        return flash_id[];
    };
    return 0;
}

// ---- RAM access (the save code itself must run from IWRAM) ---------------

private @unsafe func ram_load[at: u32] return[u8] {
    return deref[bitcast[at, ptr[u8]]];
}

private @unsafe func ram_store[at: u32, v: u8] {
    set deref[bitcast[at, ptr[u8]]] = v;
}

private @unsafe func buf_u16[at: u32] return[u32] {
    return (ram_load[at] as u32) | ((ram_load[at + 1] as u32) << 8);
}

private @unsafe func buf_u32[at: u32] return[u32] {
    return (ram_load[at] as u32) |
        ((ram_load[at + 1] as u32) << 8) |
        ((ram_load[at + 2] as u32) << 16) |
        ((ram_load[at + 3] as u32) << 24);
}

private @unsafe func buf_put_u16[at: u32, v: u32] {
    ram_store[at, (v & 255) as u8];
    ram_store[at + 1, ((v >> 8) & 255) as u8];
}

private @unsafe func buf_put_u32[at: u32, v: u32] {
    ram_store[at, (v & 255) as u8];
    ram_store[at + 1, ((v >> 8) & 255) as u8];
    ram_store[at + 2, ((v >> 16) & 255) as u8];
    ram_store[at + 3, ((v >> 24) & 255) as u8];
}

// CRC-32 (IEEE), byte at a time: small enough to run from IWRAM and fast
// enough for a save payload
private @unsafe func crc32[at: u32, len: u32] return[u32] {
    mut crc: u32 = 4294967295;
    mut i: u32   = 0;
    limit[i < len][i += 1] {
        set crc    = crc ^^ (ram_load[at + i] as u32);
        mut k: u32 = 0;
        limit[k < 8][k += 1] {
            if[(crc & 1) != 0] {
                set crc = (crc >> 1) ^^ 3988292384;
            } else {
                set crc = crc >> 1;
            };
        };
    };
    return crc ^^ 4294967295;
}

// ---- SRAM ----------------------------------------------------------------

private func sram_read_byte[offset: u32] return[u8] {
    return regs::read8[SAVE_BASE + offset];
}

private func sram_write_byte[offset: u32, v: u8] {
    regs::write8[SAVE_BASE + offset, v];
}

// ---- Flash (64K and 128K) ------------------------------------------------

private func flash_unlock[] {
    regs::write8[SAVE_BASE + 21845, 170]; // AA at 0x5555
    regs::write8[SAVE_BASE + 10922, 85];  // 55 at 0x2AAA
}

private func flash_command[cmd: u8] {
    regs::write8[SAVE_BASE + 21845, cmd]; // command at 0x5555
}

private func select_bank[bank: u32] {
    if[g_device != DEV_FLASH128 || g_bank == bank] {
        return;
    };
    flash_unlock[];
    flash_command[176]; // B0: bank select
    regs::write8[SAVE_BASE, bank as u8];
    set g_bank = bank;
}

private func flash_read_byte[offset: u32] return[u8] {
    select_bank[offset >> 16];
    return regs::read8[SAVE_BASE + (offset & 65535)];
}

// poll the programmed byte until data# polling says it is done
private func flash_wait_byte[at: u32, want: u8] return[bool] {
    mut tries: u32 = 0;
    limit[tries < 400000 && regs::read8[at] != want][tries += 1] {};
    return regs::read8[at] == want;
}

private func flash_program_byte[offset: u32, v: u8] return[bool] {
    select_bank[offset >> 16];
    expr at = SAVE_BASE + (offset & 65535);
    flash_unlock[];
    flash_command[160]; // A0: program
    regs::write8[at, v];
    if[flash_wait_byte[at, v]] {
        return true;
    };
    // end a stuck write on Macronix parts; harmless on the others
    regs::write8[SAVE_BASE + 21845, 240]; // F0
    return false;
}

private func flash_erase_sector[offset: u32] return[bool] {
    select_bank[offset >> 16];
    expr at = SAVE_BASE + (offset & 65535);
    flash_unlock[];
    flash_command[128];   // 80: erase
    flash_unlock[];
    regs::write8[at, 48]; // 30: erase this 4K sector
    mut tries: u32 = 0;
    limit[tries < 8000000 && regs::read8[at] != 255][tries += 1] {};
    if[regs::read8[at] == 255] {
        return true;
    };
    regs::write8[SAVE_BASE + 21845, 240]; // F0
    return false;
}

// manufacturer in the low byte, device in the high byte (GBATEK ID order)
private func flash_id[] return[u32] {
    flash_unlock[];
    flash_command[144]; // 90: ID mode
    expr man = regs::read8[SAVE_BASE] as u32;
    expr dev = regs::read8[SAVE_BASE + 1] as u32;
    flash_unlock[];
    flash_command[240]; // F0: leave ID mode
    return (dev << 8) | man;
}

// ---- EEPROM --------------------------------------------------------------

private func eeprom_bits[] return[u32] {
    if[g_device == DEV_EEPROM8K] {
        return 14;
    };
    return 6;
}

private func eeprom_send[src: u32, bits: u32] {
    mut ctl: u32 = 2147483648; // enable, 16-bit units
    regs::write32[DMA3_SAD, src];
    regs::write32[DMA3_DAD, EEPROM_BASE];
    regs::write32[DMA3_CNT, ctl | bits];
}

private func eeprom_receive[dst: u32, bits: u32] {
    mut ctl: u32 = 2164260864; // enable | source fixed
    regs::write32[DMA3_SAD, EEPROM_BASE];
    regs::write32[DMA3_DAD, dst];
    regs::write32[DMA3_CNT, ctl | bits];
}

// 2 command bits + address (MSB first) + trailing 0
private @unsafe func eeprom_request[block: u32, read: bool] {
    mut pkt: array[u16, 24];
    expr n     = eeprom_bits[];
    set pkt[0] = 1;
    set pkt[1] = read as u16;
    mut k: u32 = 2;
    mut b: u32 = n;
    limit[b > 0][b -= 1] {
        set pkt[k] = ((block >> (b - 1)) & 1) as u16;
        set k += 1;
    };
    set pkt[k] = 0;
    set k += 1;
    eeprom_send[bitcast[addr[pkt[0]], u32], k];
}

private @unsafe func eeprom_read_block[block: u32, dst: u32] return[bool] {
    eeprom_request[block, true];
    mut in: array[u16, 68];
    eeprom_receive[bitcast[addr[in[0]], u32], 68];
    mut j: u32 = 0;
    limit[j < 8][j += 1] {
        mut bval: u32 = 0;
        mut i: u32    = 0;
        limit[i < 8][i += 1] {
            set bval = (bval << 1) | ((in[4 + j * 8 + i] as u32) & 1);
        };
        ram_store[dst + j, bval as u8];
    };
    return true;
}

private @unsafe func eeprom_write_block[block: u32, src: u32] return[bool] {
    mut pkt: array[u16, 96];
    expr n     = eeprom_bits[];
    set pkt[0] = 1;
    set pkt[1] = 0; // write command
    mut k: u32 = 2;
    mut b: u32 = n;
    limit[b > 0][b -= 1] {
        set pkt[k] = ((block >> (b - 1)) & 1) as u16;
        set k += 1;
    };
    mut j: u32 = 0;
    limit[j < 8][j += 1] {
        expr bval  = ram_load[src + j];
        mut i: u32 = 0;
        limit[i < 8][i += 1] {
            set pkt[k] = ((bval >> (7 - i)) & 1) as u16;
            set k += 1;
        };
    };
    set pkt[k] = 0; // trailing 0
    set k += 1;
    eeprom_send[bitcast[addr[pkt[0]], u32], k];
    // the chip erases and programs the page; poll its ready bit
    mut tries: u32 = 0;
    limit[tries < 4000000 && (regs::read16[EEPROM_BASE] & 1) == 0][tries += 1] {};
    return (regs::read16[EEPROM_BASE] & 1) != 0;
}

private @unsafe func eeprom_read_range[offset: u32, dst: u32, len: u32] return[bool] {
    mut at   = offset;
    mut d    = dst;
    mut left = len;
    limit[left > 0] {
        expr block = at / 8;
        expr off   = at & 7;
        if[off == 0 && left >= 8] {
            if[!eeprom_read_block[block, d]] {
                return false;
            };
            set at += 8;
            set d += 8;
            set left -= 8;
        } else {
            mut tmp: array[u8, 8];
            if[!eeprom_read_block[block, bitcast[addr[tmp[0]], u32]]] {
                return false;
            };
            mut n = 8 - off;
            if[n > left] {
                set n = left;
            };
            mut i: u32 = 0;
            limit[i < n][i += 1] {
                ram_store[d + i, tmp[off + i]];
            };
            set at += n;
            set d += n;
            set left -= n;
        };
    };
    return true;
}

private @unsafe func eeprom_write_range[offset: u32, src: u32, len: u32] return[bool] {
    mut at   = offset;
    mut s    = src;
    mut left = len;
    limit[left > 0] {
        expr block = at / 8;
        expr off   = at & 7;
        if[off == 0 && left >= 8] {
            if[!eeprom_write_block[block, s]] {
                return false;
            };
            set at += 8;
            set s += 8;
            set left -= 8;
        } else {
            mut tmp: array[u8, 8];
            if[!eeprom_read_block[block, bitcast[addr[tmp[0]], u32]]] {
                return false;
            };
            mut n = 8 - off;
            if[n > left] {
                set n = left;
            };
            mut i: u32 = 0;
            limit[i < n][i += 1] {
                set tmp[off + i] = ram_load[s + i];
            };
            if[!eeprom_write_block[block, bitcast[addr[tmp[0]], u32]]] {
                return false;
            };
            set at += n;
            set s += n;
            set left -= n;
        };
    };
    return true;
}

// ---- the device-independent byte interface -------------------------------

func read_bytes[offset: u32, dst: u32, len: u32] return[bool] {
    @unsafe {
        if[offset > capacity[] || len > capacity[] - offset] {
            return false;
        };
        if[g_device == DEV_EEPROM512 || g_device == DEV_EEPROM8K] {
            return eeprom_read_range[offset, dst, len];
        };
        if[g_device == DEV_FLASH64 || g_device == DEV_FLASH128] {
            mut i: u32 = 0;
            limit[i < len][i += 1] {
                ram_store[dst + i, flash_read_byte[offset + i]];
            };
            return true;
        };
        mut i: u32 = 0;
        limit[i < len][i += 1] {
            ram_store[dst + i, sram_read_byte[offset + i]];
        };
        return true;
    };
}

// Flash bytes must be in an erased sector; EEPROM pages are erase-and-write
func write_bytes[offset: u32, src: u32, len: u32] return[bool] {
    @unsafe {
        if[offset > capacity[] || len > capacity[] - offset] {
            return false;
        };
        if[g_device == DEV_EEPROM512 || g_device == DEV_EEPROM8K] {
            return eeprom_write_range[offset, src, len];
        };
        if[g_device == DEV_FLASH64 || g_device == DEV_FLASH128] {
            mut i: u32 = 0;
            limit[i < len][i += 1] {
                if[!flash_program_byte[offset + i, ram_load[src + i]]] {
                    return false;
                };
            };
            return true;
        };
        mut i: u32 = 0;
        limit[i < len][i += 1] {
            sram_write_byte[offset + i, ram_load[src + i]];
        };
        return true;
    };
}

func erase_sector[offset: u32] return[bool] {
    if[sector_size[] == 0] {
        return true; // SRAM and EEPROM need no erase
    };
    if[offset > capacity[] || SECTOR > capacity[] - offset] {
        return false;
    };
    return flash_erase_sector[offset / SECTOR * SECTOR];
}

func save_u8[offset: u32, v: u8] {
    @unsafe {
        mut tmp: array[u8, 1];
        set tmp[0] = v;
        write_bytes[offset, bitcast[addr[tmp[0]], u32], 1];
    };
}

func load_u8[offset: u32] return[u8] {
    @unsafe {
        mut tmp: array[u8, 1];
        read_bytes[offset, bitcast[addr[tmp[0]], u32], 1];
        return tmp[0];
    };
}

// a little-endian 32-bit value at a byte offset
func save_u32[offset: u32, v: u32] {
    @unsafe {
        mut tmp: array[u8, 4];
        buf_put_u32[bitcast[addr[tmp[0]], u32], v];
        write_bytes[offset, bitcast[addr[tmp[0]], u32], 4];
    };
}

func load_u32[offset: u32] return[u32] {
    @unsafe {
        mut tmp: array[u8, 4];
        read_bytes[offset, bitcast[addr[tmp[0]], u32], 4];
        return buf_u32[bitcast[addr[tmp[0]], u32]];
    };
}

// ---- the recoverable record store ----------------------------------------

private func slot_size[] return[u32] {
    return capacity[] / 2;
}

func record_capacity[] return[u32] {
    return slot_size[] - HDR;
}

private func header_ok[hdr: u32] return[bool] {
    @unsafe {
        if[buf_u32[hdr] != RECORD_MAGIC] {
            return false;
        };
        if[buf_u16[hdr + 4] != RECORD_VERSION || buf_u16[hdr + 6] != HDR] {
            return false;
        };
        if[buf_u32[hdr + 12] > record_capacity[]] {
            return false;
        };
        return crc32[hdr, 20] == buf_u32[hdr + 20];
    };
}

// read and validate both headers, choose the newest valid copy
private func scan[] {
    @unsafe {
        set g_valid0 = read_bytes[0, bitcast[addr[g_hdr0[0]], u32], HDR];
        if[g_valid0] {
            set g_valid0 = header_ok[bitcast[addr[g_hdr0[0]], u32]];
        };
        set g_valid1 = read_bytes[slot_size[], bitcast[addr[g_hdr1[0]], u32], HDR];
        if[g_valid1] {
            set g_valid1 = header_ok[bitcast[addr[g_hdr1[0]], u32]];
        };
        if[g_valid0] {
            expr h     = bitcast[addr[g_hdr0[0]], u32];
            set g_seq0 = buf_u32[h + 8];
            set g_len0 = buf_u32[h + 12];
            set g_crc0 = buf_u32[h + 16];
        };
        if[g_valid1] {
            expr h     = bitcast[addr[g_hdr1[0]], u32];
            set g_seq1 = buf_u32[h + 8];
            set g_len1 = buf_u32[h + 12];
            set g_crc1 = buf_u32[h + 16];
        };
        set g_newest     = NO_SLOT;
        set g_newest_seq = 0;
        if[g_valid0] {
            set g_newest     = 0;
            set g_newest_seq = g_seq0;
        };
        if[g_valid1 && (!g_valid0 || g_seq1 > g_seq0)] {
            set g_newest     = 1;
            set g_newest_seq = g_seq1;
        };
    };
}

func record_valid[] return[bool] {
    scan[];
    return g_newest != NO_SLOT;
}

// 0 or 1, or NO_SLOT when both copies are absent or invalid
func record_slot[] return[u32] {
    scan[];
    return g_newest;
}

func record_sequence[] return[u32] {
    scan[];
    return g_newest_seq;
}

func record_length[] return[u32] {
    scan[];
    if[g_newest == NO_SLOT] {
        return 0;
    };
    if[g_newest == 0] {
        return g_len0;
    };
    return g_len1;
}

// copy the newest valid payload into data; its length, or -1
func read_record[data: u32, max: u32] return[i64] {
    @unsafe {
        scan[];
        if[g_newest == NO_SLOT] {
            return 0 - 1;
        };
        mut len  = g_len0;
        mut want = g_crc0;
        if[g_newest == 1] {
            set len  = g_len1;
            set want = g_crc1;
        };
        if[len > max] {
            return 0 - 1;
        };
        if[!read_bytes[g_newest * slot_size[] + HDR, data, len]] {
            return 0 - 1;
        };
        if[crc32[data, len] != want] {
            return 0 - 1;
        };
        return len as i64;
    };
}

// Save data, alternating slots. The older copy is overwritten, so a failure
// leaves the newest prior copy intact.
func write_record[data: u32, len: u32] return[bool] {
    @unsafe {
        if[len > record_capacity[]] {
            return false;
        };
        scan[];
        mut target: u32 = 0;
        mut seq: u32    = 1;
        if[g_newest != NO_SLOT] {
            set seq = g_newest_seq + 1;
            if[g_newest == 0] {
                set target = 1;
            };
        };
        mut hdr: array[u8, 24];
        expr h           = bitcast[addr[hdr[0]], u32];
        expr payload_crc = crc32[data, len];
        buf_put_u32[h, RECORD_MAGIC];
        buf_put_u16[h + 4, RECORD_VERSION];
        buf_put_u16[h + 6, HDR];
        buf_put_u32[h + 8, seq];
        buf_put_u32[h + 12, len];
        buf_put_u32[h + 16, payload_crc];
        buf_put_u32[h + 20, crc32[h, 20]];

        expr slot_at = target * slot_size[];
        if[sector_size[] != 0] {
            expr used    = HDR + len;
            expr sectors = (used + SECTOR - 1) / SECTOR;
            mut s: u32   = 0;
            limit[s < sectors][s += 1] {
                if[!erase_sector[slot_at + s * SECTOR]] {
                    return false;
                };
            };
        };
        if[!write_bytes[slot_at, h, HDR]] {
            return false;
        };
        if[len > 0 && !write_bytes[slot_at + HDR, data, len]] {
            return false;
        };
        // read the header back; the payload was verified byte-wise by the backends
        mut check: array[u8, 24];
        expr c = bitcast[addr[check[0]], u32];
        if[!read_bytes[slot_at, c, HDR] || !header_ok[c]] {
            return false;
        };
        if[buf_u32[c + 8] != seq || buf_u32[c + 12] != len || buf_u32[c + 16] != payload_crc] {
            return false;
        };
        scan[];
        return g_newest == target && g_newest_seq == seq;
    };
}
