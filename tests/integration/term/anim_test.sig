// term::anim: easing, tweens, loops, alternate, calls, sync, once, looping timelines.
// flags: --test
// args: -q
use[term::anim];

func near[a: f64, b: f64] return[bool] {
    expr d = a - b;
    return d < 0.0001 && d > 0.0 - 0.0001;
}

func test_easing[] {
    test::check[near[anim::ease[anim::LINEAR, 0.25], 0.25], "linear"];
    test::check[near[anim::ease[anim::IN_QUAD, 0.5], 0.25], "in quad"];
    test::check[near[anim::ease[anim::OUT_QUAD, 0.5], 0.75], "out quad"];
    test::check[near[anim::ease[anim::OUT_BOUNCE, 1.0], 1.0], "bounce ends at 1"];
    test::check[near[anim::ease[anim::OUT_ELASTIC, 0.0], 0.0], "elastic starts at 0"];
    test::check[near[anim::ease[anim::IN_OUT_SINE, 0.5], 0.5], "sine midpoint"];
    test::check[near[anim::ease[anim::IN_EXPO, 0.0], 0.0], "expo 0"];
    test::check[anim::ease[anim::OUT_BACK, 0.8] > 1.0, "back overshoots"];
    test::eq[anim::cell_of[2.5], 3];
}

func test_tween_and_events[] {
    mut e = anim::engine_new[];
    expr en = addr[e];
    expr x  = en.channel[10.0];
    expr tl = en.timeline[1000.0, false];
    expr it = en.tween[tl, x, 20.0, 100.0, 200.0, anim::LINEAR];
    en.tag[it, 42];
    en.call[tl, 9, 250.0];
    en.play[tl];
    en.update[50.0];
    test::check[near[en.value[x], 10.0], "not started yet"];
    en.update[150.0];
    test::check[near[en.value[x], 15.0], "halfway"];
    test::check[en.poll[], "start event"];
    test::eq[en.event_kind[], anim::EV_START];
    test::eq[en.event_tag[], 42];
    en.update[75.0];
    test::check[en.poll[], "call event"];
    test::eq[en.event_kind[], anim::EV_CALL];
    test::eq[en.event_tag[], 9];
    en.update[25.0];
    test::check[near[en.value[x], 20.0], "end value"];
    test::check[en.poll[], "complete event"];
    test::eq[en.event_kind[], anim::EV_COMPLETE];
    en.update[700.0];
    test::check[en.complete[tl], "timeline complete"];
    test::check[!en.busy[], "nothing plays"];
    test::check[en.poll[], "done event"];
    test::eq[en.event_kind[], anim::EV_DONE];
    test::check[!en.poll[], "queue empty"];
}

func test_loops_alternate[] {
    mut e = anim::engine_new[];
    expr en = addr[e];
    expr x  = en.channel[0.0];
    expr tl = en.timeline[10000.0, false];
    expr it = en.tween[tl, x, 100.0, 0.0, 100.0, anim::LINEAR];
    en.loop[it, 3, 0.0];
    en.alternate[it];
    en.play[tl];
    en.update[50.0];
    test::check[near[en.value[x], 50.0], "first loop forward"];
    en.update[75.0];
    test::check[near[en.value[x], 75.0], "second loop backward"];
    en.update[100.0];
    test::check[near[en.value[x], 25.0], "third loop forward"];
    en.update[100.0];
    test::check[near[en.value[x], 100.0], "ends forward after 3 loops"];
    mut loops: i64 = 0;
    mut done: i64 = 0;
    limit[en.poll[]] {
        if[en.event_kind[] == anim::EV_LOOP] { set loops += 1; };
        if[en.event_kind[] == anim::EV_COMPLETE] { set done += 1; };
    };
    test::eq[loops, 2];
    test::eq[done, 1];
}

func test_chain_captures_start[] {
    mut e = anim::engine_new[];
    expr en = addr[e];
    expr x  = en.channel[0.0];
    expr tl = en.timeline[400.0, false];
    en.tween[tl, x, 10.0, 0.0, 100.0, anim::LINEAR];
    en.tween[tl, x, 30.0, 200.0, 100.0, anim::LINEAR];
    en.play[tl];
    en.update[250.0];
    test::check[near[en.value[x], 20.0], "second tween starts from the first one's end"];
}

func test_sync_and_once[] {
    mut e = anim::engine_new[];
    expr en    = addr[e];
    expr x     = en.channel[0.0];
    expr y     = en.channel[0.0];
    expr outer = en.timeline[1000.0, false];
    expr inner = en.timeline[200.0, false];
    en.tween[inner, y, 100.0, 0.0, 200.0, anim::LINEAR];
    test::check[en.sync[outer, inner, 300.0] >= 0, "synced"];
    test::check[en.sync[outer, inner, 0.0] < 0, "a timeline syncs once"];
    en.play[outer];
    en.update[350.0];
    test::check[near[en.value[y], 25.0], "child got the overshoot"];
    en.update[50.0];
    test::check[near[en.value[y], 50.0], "child follows the parent"];
    en.once[outer, x, 8.0, 100.0, anim::LINEAR];
    en.update[100.0];
    test::check[near[en.value[x], 8.0], "once tween ran"];
}

func test_looping_timeline[] {
    mut e = anim::engine_new[];
    expr en = addr[e];
    expr x  = en.channel[0.0];
    expr tl = en.timeline[100.0, true];
    en.call[tl, 1, 50.0];
    en.play[tl];
    en.update[260.0];
    test::check[en.busy[], "looping keeps playing"];
    test::check[near[en.time[tl], 60.0], "time wraps"];
    mut calls: i64 = 0;
    limit[en.poll[]] { if[en.event_kind[] == anim::EV_CALL] { set calls += 1; }; };
    test::eq[calls, 3];
    en.pause[tl];
    test::check[!en.playing[tl], "paused"];
}

func test_open_ended_timeline[] {
    mut e = anim::engine_new[];
    expr en = addr[e];
    expr x  = en.channel[30.0];
    expr tl = en.timeline[0.0, false];
    en.play[tl];
    en.update[1000.0];
    test::check[en.playing[tl], "an open-ended timeline keeps playing"];
    en.once[tl, x, 0.0, 100.0, anim::LINEAR];
    en.update[50.0];
    test::check[near[en.value[x], 15.0], "a one-off tween runs on it"];
}

func test_grows[] {
    mut e = anim::engine_new[];
    expr en = addr[e];
    expr tl = en.timeline[0.0, false];
    mut i: i64 = 0;
    limit[i < 3000][i += 1] {
        expr ch = en.channel[0.0];
        en.tween[tl, ch, 1.0, 0.0, 10.0, anim::LINEAR];
    };
    en.play[tl];
    en.update[5.0];
    test::check[near[en.value[2999], 0.5], "the last of many tweens runs"];
    test::eq[en.pending[], 3000];
    test::eq[en.events_dropped[], 0];
    en.update[10.0];
    test::eq[en.pending[], 6000];
    mut n: i64 = 0;
    limit[en.poll[]] { set n += 1; };
    test::eq[n, 6000];
}
