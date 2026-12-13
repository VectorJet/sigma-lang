// term::ui::app integration: attach a program, route messages and paint its view.
// flags: --test
// args: -q
use[term::ui];
use[term::program];
use[term::screen];

store State { mut value: i64; mut views: i64; mut quits: i64; }

func init_effect[ctx: i64] return[program::Message] {
    return program::tick[5];
}

func init_model[ctx: i64] return[program::Command] {
    return program::command[0, init_effect];
}

func update_model[ctx: i64, msg: program::Message] return[program::Command] {
    @unsafe {
        expr s = bitcast[ctx, ptr[State]];
        if[msg.kind == program::MSG_TICK || msg.kind == program::MSG_KEY] {
            set s.value += msg.a;
        };
        if[msg.kind == program::MSG_QUIT] { set s.quits += 1; };
    };
    return program::none_command[];
}

func view_model[ctx: i64, dst_addr: i64] {
    @unsafe {
        expr s = bitcast[ctx, ptr[State]];
        set s.views += 1;
        expr dst = bitcast[dst_addr, ptr[screen::buffer]];
        dst.draw_text[0, 0, "attached model", screen::default_fg[], screen::TRANSPARENT, 0];
    };
}

func make_program[s: noescape ptr[State]] return[program::Program] {
    @unsafe {
        return program::new[bitcast[s, i64], init_model, update_model, view_model, 16];
    };
}

func test_attached_program_lifecycle[] {
    mut state = State[value = 0, views = 0, quits = 0];
    mut p = make_program[addr[state]];
    mut a = ui::app_new[0];
    expr ap = addr[a];
    test::check[ap.attach_program[addr[p]], "program attached"];
    test::eq[state.value, 5]; // init command fed its message through update
    test::check[ap.send_program[program::key[3, 0]], "key message queued"];
    test::eq[ap.update_program[], 1];
    test::eq[state.value, 8];
    ap.draw_program[];
    test::eq[state.views, 1];
    ap.quit[];
    test::eq[state.quits, 1];
    ap.detach_program[];
    test::check[!ap.send_program[program::key[1, 0]], "detached program rejects sends"];
    expr pp = addr[p];
    pp.deinit[];
}
