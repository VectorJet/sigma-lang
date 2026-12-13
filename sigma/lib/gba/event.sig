/*
 * gba/event — bounded, data-driven story/event bytecode runner.
 *
 * Each instruction occupies four u32 words: [opcode, a, b, c]. The runner
 * executes at most one instruction per game frame, so loops remain frame
 * bounded. SAY yields a text ID to the game and pauses until resume[] is called;
 * the game resolves that ID to its own string and uses gba::dialogue.
 *
 * Opcodes:
 *   END
 *   WAIT      a = frames
 *   SET_FLAG  a = flag ID, b = 0/1
 *   SET_VAR   a = variable ID, b = value
 *   ADD_VAR   a = variable ID, b = amount (wrapping u32)
 *   GIVE_ITEM a = item ID, b = quantity (failure stops the script)
 *   TAKE_ITEM a = item ID, b = quantity (failure stops the script)
 *   SAY       a = game-owned text ID (yields)
 *   SET_POS   a = player X, b = player Y
 *   JUMP      a = instruction index
 *   IF_FLAG   a = flag ID, b = expected 0/1, c = instruction index
 *   IF_VAR    a = variable ID, b = expected value, c = instruction index
 *   SET_MAP   a = game-owned map ID
 *
 * Code lives in ROM (or another stable read-only region). start receives its
 * byte address and instruction count; it never copies or allocates the script.
 */

use[gba::regs];
use[gba::world];

const END: u32       = 0;
const WAIT: u32      = 1;
const SET_FLAG: u32  = 2;
const SET_VAR: u32   = 3;
const ADD_VAR: u32   = 4;
const GIVE_ITEM: u32 = 5;
const TAKE_ITEM: u32 = 6;
const SAY: u32       = 7;
const SET_POS: u32   = 8;
const JUMP: u32      = 9;
const IF_FLAG: u32   = 10;
const IF_VAR: u32    = 11;
const SET_MAP: u32   = 12;

store runner {
    code:         u32;
    count:        u32;
    pc:           u32;
    wait:         u32;
    pending_text: u32;
    active:       bool;
    waiting:      bool;
    failed:       bool;
}

func start[code: u32, instruction_count: u32] return[runner] {
    return runner[
        code = code,
        count = instruction_count,
        pc = 0,
        wait = 0,
        pending_text = 0,
        active = (code != 0 && instruction_count != 0),
        waiting = false,
        failed = (code == 0 && instruction_count != 0),
    ];
}

func is_running[r: runner] return[bool] { return r.active; }
func is_waiting[r: runner] return[bool] { return r.waiting; }
func failed[r: runner] return[bool] { return r.failed; }
func text_id[r: runner] return[u32] { return r.pending_text; }
func instruction[r: runner] return[u32] { return r.pc; }

func word_at[r: runner, field: u32] return[u32] {
    return regs::read32[r.code + r.pc * 16 + field * 4];
}

func stopped[r: runner, did_fail: bool] return[runner] {
    return runner[
        code = r.code,
        count = r.count,
        pc = r.pc,
        wait = 0,
        pending_text = 0,
        active = false,
        waiting = false,
        failed = did_fail,
    ];
}

// Execute at most one instruction. WAIT consumes one frame per tick after its
// instruction; SAY consumes as many frames as the game needs to display it.
func tick[r: runner] return[runner] {
    if[!r.active || r.waiting] {
        return r;
    };
    if[r.wait > 0] {
        return runner[
            code = r.code,
            count = r.count,
            pc = r.pc,
            wait = r.wait - 1,
            pending_text = 0,
            active = true,
            waiting = false,
            failed = r.failed,
        ];
    };
    if[r.pc >= r.count] {
        return stopped[r, false];
    };

    expr opcode: u32 = word_at[r, 0];
    expr a: u32      = word_at[r, 1];
    expr b: u32      = word_at[r, 2];
    expr c: u32      = word_at[r, 3];
    mut next: u32    = r.pc + 1;
    mut delay: u32   = 0;
    mut pending: u32 = 0;
    mut pause: bool  = false;

    if[opcode == END] {
        return stopped[r, false];
    } elif[opcode == WAIT] {
        set delay = a;
    } elif[opcode == SET_FLAG] {
        if[a >= world::FLAG_COUNT] { return stopped[r, true]; };
        world::set_flag[a, b != 0];
    } elif[opcode == SET_VAR] {
        if[a >= world::VAR_COUNT] { return stopped[r, true]; };
        world::var_set[a, b];
    } elif[opcode == ADD_VAR] {
        if[a >= world::VAR_COUNT] { return stopped[r, true]; };
        world::var_add[a, b];
    } elif[opcode == GIVE_ITEM] {
        if[a > 65535 || b > 65535] { return stopped[r, true]; };
        if[!world::give_item[a as u16, b as u16]] {
            return stopped[r, true];
        };
    } elif[opcode == TAKE_ITEM] {
        if[a > 65535 || b > 65535] { return stopped[r, true]; };
        if[!world::take_item[a as u16, b as u16]] {
            return stopped[r, true];
        };
    } elif[opcode == SAY] {
        set pending = a;
        set pause   = true;
    } elif[opcode == SET_POS] {
        if[a > 65535 || b > 65535] { return stopped[r, true]; };
        world::set_position[a as u16, b as u16];
    } elif[opcode == SET_MAP] {
        world::set_map[a];
    } elif[opcode == JUMP] {
        set next = a;
    } elif[opcode == IF_FLAG] {
        if[a >= world::FLAG_COUNT] { return stopped[r, true]; };
        if[world::flag_get[a] == (b != 0)] {
            set next = c;
        };
    } elif[opcode == IF_VAR] {
        if[a >= world::VAR_COUNT] { return stopped[r, true]; };
        if[world::var_get[a] == b] {
            set next = c;
        };
    } else {
        return stopped[r, true];
    };

    if[next > r.count] {
        return stopped[r, true];
    };
    return runner[
        code = r.code,
        count = r.count,
        pc = next,
        wait = delay,
        pending_text = pending,
        active = true,
        waiting = pause,
        failed = r.failed,
    ];
}

// The game calls resume after the requested text/choice interaction completes.
func resume[r: runner] return[runner] {
    if[!r.active || !r.waiting] {
        return r;
    };
    return runner[
        code = r.code,
        count = r.count,
        pc = r.pc,
        wait = 0,
        pending_text = 0,
        active = true,
        waiting = false,
        failed = r.failed,
    ];
}
