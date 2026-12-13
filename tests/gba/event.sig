// Story bytecode runner: frame waits, yielded text, branch, item grant and
// a failed atomic removal. The script is a fixed-width table in ROM/EWRAM.
use[gba::regs];
use[gba::world];
use[gba::event];

const RES: u32 = 33554432;

mut code: array[u32, 44];
mut fail_code: array[u32, 8];
mut script: event::runner;
mut failing: event::runner;

func put_result[i: u32, value: u32] {
    regs::write32[RES + i * 4, value];
}

func ins[at: u32, opcode: u32, a: u32, b: u32, c: u32] {
    set code[at * 4] = opcode;
    set code[at * 4 + 1] = a;
    set code[at * 4 + 2] = b;
    set code[at * 4 + 3] = c;
}

func main[] {
    world::init[];
    ins[0, event::SET_FLAG, 10, 1, 0];
    ins[1, event::SET_VAR, 3, 40, 0];
    ins[2, event::ADD_VAR, 3, 2, 0];
    ins[3, event::WAIT, 2, 0, 0];
    ins[4, event::SAY, 77, 0, 0];
    ins[5, event::GIVE_ITEM, 7, 3, 0];
    ins[6, event::IF_FLAG, 10, 1, 8];
    ins[7, event::SET_VAR, 3, 999, 0]; // skipped by the branch
    ins[8, event::SET_POS, 128, 96, 0];
    ins[9, event::SET_MAP, 17, 0, 0];
    ins[10, event::END, 0, 0, 0];

    @unsafe {
        set script = event::start[bitcast[addr[code[0]], u32], 11];
    };
    set script = event::tick[script];
    set script = event::tick[script];
    set script = event::tick[script];
    set script = event::tick[script]; // WAIT 2
    put_result[0, event::instruction[script]];
    set script = event::tick[script]; // wait frame 1
    set script = event::tick[script]; // wait frame 2
    set script = event::tick[script]; // SAY yields here
    put_result[1, event::is_waiting[script] as u32];
    put_result[2, event::text_id[script]];
    put_result[3, event::instruction[script]];
    set script = event::resume[script];
    set script = event::tick[script]; // GIVE_ITEM
    set script = event::tick[script]; // IF_FLAG -> instruction 8
    put_result[4, event::instruction[script]];
    set script = event::tick[script]; // SET_POS
    set script = event::tick[script]; // SET_MAP
    set script = event::tick[script]; // END
    put_result[5, event::is_running[script] as u32];
    put_result[6, event::failed[script] as u32];
    put_result[7, world::flag_get[10] as u32];
    put_result[8, world::var_get[3]];
    put_result[9, world::item_count[7]];
    put_result[10, world::position_x[] as u32];
    put_result[11, world::position_y[] as u32];

    // Failed TAKE_ITEM must stop with an error and leave the bag unchanged.
    set fail_code[0] = event::TAKE_ITEM;
    set fail_code[1] = 7;
    set fail_code[2] = 4;
    set fail_code[4] = event::END;
    @unsafe {
        set failing = event::start[bitcast[addr[fail_code[0]], u32], 2];
    };
    set failing = event::tick[failing];
    put_result[12, event::is_running[failing] as u32];
    put_result[13, event::failed[failing] as u32];
    put_result[14, world::item_count[7]];
    put_result[15, world::map_id[]];
}
