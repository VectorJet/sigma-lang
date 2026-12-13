// RPG world-state integration: flags, variables, an atomic stack inventory,
// player position/playtime and save-record round-trip through SRAM.
use[gba::regs];
use[gba::save];
use[gba::world];

const RES: u32 = 33554432;

func result[i: u32, value: u32] {
    regs::write32[RES + i * 4, value];
}

func main[] {
    save::use_sram[];
    world::init[];
    world::set_flag[42, true];
    world::set_flag[300, true]; // out-of-range flag is ignored
    world::var_set[3, 123456];
    world::var_add[3, 50];
    world::set_position[224, 128];
    world::set_map[42];
    limit[i = 0][i < 123][i += 1] {
        world::tick_playtime[];
    };

    result[0, world::give_item[7, 250] as u32];
    result[1, world::give_item[8, 1288] as u32]; // capacity is 13 * 99 = 1287
    result[2, world::item_count[7]];
    result[3, world::take_item[7, 150] as u32];
    result[4, world::item_count[7]];
    result[5, world::take_item[7, 101] as u32]; // insufficient: no mutation
    result[6, world::item_count[7]];
    result[7, world::bag_free_slots[]];
    result[8, world::bag_item[1] as u32];
    result[9, world::bag_quantity[1] as u32];
    result[10, world::flag_get[42] as u32];
    result[11, world::flag_get[300] as u32];
    result[12, world::var_get[3]];
    result[13, world::position_x[] as u32];
    result[14, world::position_y[] as u32];
    result[15, world::playtime_frames[]];
    result[16, world::save_game[] as u32];

    world::init[];
    result[17, world::flag_get[42] as u32];
    result[18, world::item_count[7]];
    result[19, world::playtime_frames[]];
    result[20, world::load_game[] as u32];
    result[21, world::flag_get[42] as u32];
    result[22, world::flag_get[300] as u32];
    result[23, world::var_get[3]];
    result[24, world::item_count[7]];
    result[25, world::bag_free_slots[]];
    result[26, world::bag_item[1] as u32];
    result[27, world::bag_quantity[1] as u32];
    result[28, world::position_x[] as u32];
    result[29, world::position_y[] as u32];
    result[30, world::playtime_frames[]];
    result[31, world::map_id[]];
}
