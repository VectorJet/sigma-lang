// term::program: model/update/view flow and explicit commands.
// flags: --test
// args: -q
use[term::program];
use[term::screen];

store State { mut count: i64; }

func init_state[ctx: i64] return[program::Command] {
    return program::none_command[];
}

func update_state[ctx: i64, msg: program::Message] return[program::Command] {
    @unsafe {
        expr s = bitcast[ctx, ptr[State]];
        if[msg.kind == program::MSG_KEY || msg.kind == program::MSG_TICK] { set s.count += msg.a; };
    };
    return program::none_command[];
}

func draw_state[ctx: i64, dst_addr: i64] {
    @unsafe {
        expr dst = bitcast[dst_addr, ptr[screen::buffer]];
        dst.draw_text[0, 0, "model", screen::default_fg[], screen::TRANSPARENT, 0];
    };
}

func make_program[state: noescape ptr[State], cap: i64] return[program::Program] {
    @unsafe {
        return program::new[bitcast[state, i64], init_state, update_state, draw_state, cap];
    };
}

func test_model_update_and_view[] {
    mut state = State[count = 0];
    mut p = make_program[addr[state], 4];
    expr pp = addr[p];
    test::check[!pp.start[].enabled, "empty init command"];
    test::check[pp.send[program::key[3, 0]], "enqueue key message"];
    test::eq[pp.pending[], 1];
    expr cmd = pp.step[];
    test::check[!cmd.enabled, "update produced no effect"];
    test::eq[state.count, 3];
    test::eq[pp.update_count[], 1];
    mut b = screen::buffer_new[8, 1];
    pp.draw[addr[b]];
    test::eq[b.cell_char[0, 0], 109];
    pp.deinit[];
}

func test_bounded_message_queue[] {
    mut state = State[count = 0];
    mut p = make_program[addr[state], 1];
    expr pp = addr[p];
    test::check[pp.send[program::key[1, 0]], "first message queued"];
    test::check[!pp.send[program::key[2, 0]], "full queue rejects overflow"];
    pp.deinit[];
}


func emit_tick[ctx: i64] return[program::Message] {
    return program::tick[ctx];
}

func test_command_effect_round_trip[] {
    mut state = State[count = 0];
    mut p = make_program[addr[state], 2];
    expr pp = addr[p];
    expr cmd = program::command[7, emit_tick];
    test::check[pp.dispatch[cmd], "effect result sent into message queue"];
    test::eq[pp.pending[], 1];
    expr next = pp.step[];
    test::check[!next.enabled, "message update returned no further effect"];
    test::eq[state.count, 7];
    pp.deinit[];
}
