/*
 * gba/world — persistent RPG world state and a small stack-based inventory.
 *
 * This is intentionally a neutral data layer: story flags and script variables
 * are addressed by IDs chosen by the game, and item IDs belong to the game's
 * own item table. The record is versioned and stored through gba::save's
 * recoverable dual-slot record writer.
 *
 * Layout: 256 boolean flags, 16 u32 script variables, 16 inventory stacks,
 * current map ID, player tile-pixel position, and frame-count playtime. Items stack to 99.
 *
 * Select a save device first (save::use_sram / use_flash128 / use_eeprom8k):
 *
 *   world::init[];
 *   world::set_flag[world::FLAG_BRIDGE_OPEN, true];
 *   world::var_set[world::VAR_CHAPTER, 2];
 *   world::give_item[1, 1]; // item ID 1 from the game's own item table
 *   world::set_position[128, 96];
 *   world::save_game[];
 *
 * The 176-byte payload fits every supported device, including EEPROM512
 * (record_capacity is 232 bytes for the 512-byte EEPROM part).
 */

use[gba::save];

const FLAG_COUNT: u32   = 256;
const VAR_COUNT: u32    = 16;
const BAG_SLOTS: u32    = 16;
const STACK_MAX: u32    = 99;
const SAVE_VERSION: u32 = 2;
const SAVE_BYTES: u32   = 176;

// Namespaced examples only; games should define their own stable IDs.
const FLAG_BRIDGE_OPEN: u32    = 0;
const FLAG_WARDEN_MET: u32     = 1;
const FLAG_CHAPEL_LANTERN: u32 = 2;
const VAR_CHAPTER: u32         = 0;
const VAR_GOLD: u32            = 1;
const VAR_STEPS: u32           = 2;

store item_stack {
    mut id:       u16;
    mut quantity: u16;
}

mut g_flags: array[u32, 8];
mut g_vars: array[u32, 16];
mut g_bag: array[item_stack, 16];
mut g_player_x: u16 = 0;
mut g_player_y: u16 = 0;
mut g_map_id: u32   = 0;
mut g_playtime: u32 = 0;
mut g_payload: array[u8, 176];

func init[] {
    limit[i = 0][i < 8][i += 1] {
        set g_flags[i as u32] = 0;
    };
    limit[i = 0][i < VAR_COUNT as i64][i += 1] {
        set g_vars[i as u32] = 0;
    };
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        set g_bag[i as u32] = item_stack[id = 0, quantity = 0];
    };
    set g_player_x = 0;
    set g_player_y = 0;
    set g_map_id   = 0;
    set g_playtime = 0;
}

func flag_get[id: u32] return[bool] {
    if[id >= FLAG_COUNT] {
        return false;
    };
    expr mask: u32 = (1 as u32) << (id & 31);
    return (g_flags[id / 32] & mask) != 0;
}

func set_flag[id: u32, on: bool] {
    if[id < FLAG_COUNT] {
        expr flag_index: u32 = id / 32;
        expr mask: u32       = (1 as u32) << (id & 31);
        mut value: u32       = g_flags[flag_index] & (mask ^^ 4294967295);
        if[on] {
            set value = g_flags[flag_index] | mask;
        };
        set g_flags[flag_index] = value;
    };
}

func flag_clear[id: u32] {
    set_flag[id, false];
}

func var_get[id: u32] return[u32] {
    if[id >= VAR_COUNT] {
        return 0;
    };
    return g_vars[id];
}

func var_set[id: u32, value: u32] {
    if[id < VAR_COUNT] {
        set g_vars[id] = value;
    };
}

func var_add[id: u32, amount: u32] return[u32] {
    if[id >= VAR_COUNT] {
        return 0;
    };
    set g_vars[id] = g_vars[id] +% amount;
    return g_vars[id];
}

func set_position[x: u16, y: u16] {
    set g_player_x = x;
    set g_player_y = y;
}

func set_map[id: u32] { set g_map_id = id; }
func map_id[] return[u32] { return g_map_id; }

func position_x[] return[u16] { return g_player_x; }
func position_y[] return[u16] { return g_player_y; }
func playtime_frames[] return[u32] { return g_playtime; }

// Call once per game frame, not once per simulation tick.
func tick_playtime[] {
    if[g_playtime < 4294967295] {
        set g_playtime = g_playtime + 1;
    };
}

func item_count[id: u16] return[u32] {
    mut total: u32 = 0;
    if[id == 0] {
        return 0;
    };
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        if[g_bag[i as u32].id == id] {
            set total = total + g_bag[i as u32].quantity as u32;
        };
    };
    return total;
}

func bag_item[slot: u32] return[u16] {
    if[slot >= BAG_SLOTS] { return 0; };
    return g_bag[slot].id;
}

func bag_quantity[slot: u32] return[u16] {
    if[slot >= BAG_SLOTS] { return 0; };
    return g_bag[slot].quantity;
}

// Give items atomically: if all remaining quantity cannot fit, no stack is
// changed. Existing stacks are filled first, then empty slots (max 99 each).
func give_item[id: u16, quantity: u16] return[bool] {
    if[id == 0 || quantity == 0] {
        return false;
    };
    mut space: u32 = 0;
    mut empty: u32 = 0;
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        if[g_bag[i as u32].id == id] {
            if[g_bag[i as u32].quantity < STACK_MAX as u16] {
                set space = space + (STACK_MAX as u32 - g_bag[i as u32].quantity as u32);
            };
        } elif[g_bag[i as u32].id == 0] {
            set empty = empty + 1;
        };
    };
    if[(quantity as u32) > space + empty * STACK_MAX] {
        return false;
    };

    mut remaining: u32 = quantity as u32;
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        if[remaining > 0 && g_bag[i as u32].id == id] {
            expr current: u32 = g_bag[i as u32].quantity as u32;
            expr room: u32    = STACK_MAX - current;
            mut add: u32      = room;
            if[remaining < room] { set add = remaining; };
            set g_bag[i as u32].quantity = (current + add) as u16;
            set remaining                = remaining - add;
        };
    };
    limit[i = 0][i < BAG_SLOTS as i64 && remaining > 0][i += 1] {
        if[g_bag[i as u32].id == 0] {
            mut add: u32 = STACK_MAX;
            if[remaining < STACK_MAX] { set add = remaining; };
            set g_bag[i as u32] = item_stack[id = id, quantity = add as u16];
            set remaining       = remaining - add;
        };
    };
    return remaining == 0;
}

// Remove quantity atomically; stacks are compacted only by clearing exhausted
// slots, not by moving later items, so slot IDs remain stable for UI cursors.
func take_item[id: u16, quantity: u16] return[bool] {
    if[id == 0 || quantity == 0 || item_count[id] < quantity as u32] {
        return false;
    };
    mut remaining: u32 = quantity as u32;
    limit[i = 0][i < BAG_SLOTS as i64 && remaining > 0][i += 1] {
        if[g_bag[i as u32].id == id] {
            expr current: u32 = g_bag[i as u32].quantity as u32;
            if[current <= remaining] {
                set remaining       = remaining - current;
                set g_bag[i as u32] = item_stack[id = 0, quantity = 0];
            } else {
                set g_bag[i as u32].quantity = (current - remaining) as u16;
                set remaining                = 0;
            };
        };
    };
    return remaining == 0;
}

func bag_free_slots[] return[u32] {
    mut free: u32 = 0;
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        if[g_bag[i as u32].id == 0] {
            set free = free + 1;
        };
    };
    return free;
}

func put16[at: u32, value: u16] {
    set g_payload[at]     = value as u8;
    set g_payload[at + 1] = ((value >> 8) & 255) as u8;
}

func put32[at: u32, value: u32] {
    set g_payload[at]     = (value & 255) as u8;
    set g_payload[at + 1] = ((value >> 8) & 255) as u8;
    set g_payload[at + 2] = ((value >> 16) & 255) as u8;
    set g_payload[at + 3] = ((value >> 24) & 255) as u8;
}

func get16[at: u32] return[u16] {
    return (g_payload[at] as u16) | ((g_payload[at + 1] as u16) << 8);
}

func get32[at: u32] return[u32] {
    return (g_payload[at] as u32) |
        ((g_payload[at + 1] as u32) << 8) |
        ((g_payload[at + 2] as u32) << 16) |
        ((g_payload[at + 3] as u32) << 24);
}

func encode[] {
    put32[0, SAVE_VERSION];
    limit[i = 0][i < 8][i += 1] {
        put32[4 + (i as u32) * 4, g_flags[i as u32]];
    };
    limit[i = 0][i < VAR_COUNT as i64][i += 1] {
        put32[36 + (i as u32) * 4, g_vars[i as u32]];
    };
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        expr at: u32 = 100 + (i as u32) * 4;
        put16[at, g_bag[i as u32].id];
        put16[at + 2, g_bag[i as u32].quantity];
    };
    put16[164, g_player_x];
    put16[166, g_player_y];
    put32[168, g_playtime];
    put32[172, g_map_id];
}

// Validate the inventory section before mutating live state. The CRC protects
// against accidental byte damage; this check also rejects a structurally valid
// but nonsensical bag payload (empty ID with quantity, zero/oversized stacks).
func inventory_valid[] return[bool] {
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        expr at: u32       = 100 + (i as u32) * 4;
        expr id: u16       = get16[at];
        expr quantity: u16 = get16[at + 2];
        if[id == 0 && quantity != 0] {
            return false;
        };
        if[id != 0 && (quantity == 0 || quantity > STACK_MAX as u16)] {
            return false;
        };
    };
    return true;
}

func decode[] {
    limit[i = 0][i < 8][i += 1] {
        set g_flags[i as u32] = get32[4 + (i as u32) * 4];
    };
    limit[i = 0][i < VAR_COUNT as i64][i += 1] {
        set g_vars[i as u32] = get32[36 + (i as u32) * 4];
    };
    limit[i = 0][i < BAG_SLOTS as i64][i += 1] {
        expr at: u32        = 100 + (i as u32) * 4;
        set g_bag[i as u32] = item_stack[id = get16[at], quantity = get16[at + 2]];
    };
    set g_player_x = get16[164];
    set g_player_y = get16[166];
    set g_playtime = get32[168];
    set g_map_id   = get32[172];
}

func save_game[] return[bool] {
    if[save::record_capacity[] < SAVE_BYTES] {
        return false;
    };
    encode[];
    mut ok: bool = false;
    @unsafe {
        set ok = save::write_record[bitcast[addr[g_payload[0]], u32], SAVE_BYTES];
    };
    return ok;
}

// A bad length or unknown version leaves the current live game state untouched.
func load_game[] return[bool] {
    mut n: i64 = 0;
    @unsafe {
        set n = save::read_record[bitcast[addr[g_payload[0]], u32], SAVE_BYTES];
    };
    if[n != SAVE_BYTES as i64 || get32[0] != SAVE_VERSION || !inventory_valid[]] {
        return false;
    };
    decode[];
    return true;
}
