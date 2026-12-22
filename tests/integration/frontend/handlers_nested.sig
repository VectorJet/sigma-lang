// Handlers: recursion, an inner handler that uses the outer one, a closure
// passed to a noescape parameter, an abort out of a loop, store results.
// expect-out: 10
// expect-out: 42
// expect-out: 21
// expect-out: at 0
// expect-out: at 1
// expect-out: stopped: found
// expect-out: -1 bad
// expect-out: 2 ok
use[std::io];
effect state { op get[] return[i64]; op put[v: i64]; }
effect stop { abort op now[why: str]; }
store pair { a: i64; b: str; }
effect mk { op pair_of[x: i64] return[pair]; abort op bad[] return[pair]; }
func bump[n: i64] {
    if[n == 0] { return; };
    state.put[state.get[] + n];
    bump[n - 1];
}
func apply[f: noescape closure[i64] return[i64]] return[i64] { return f[1] + f[2]; }
effect[stop, io] func search[a: slice[i64], want: i64] {
    over[i = 0 until a.len] {
        io::print["at ", i, "\n"];
        if[a[i] == want] { stop.now["found"]; };
    };
}
effect[mk] func build[x: i64] return[pair] {
    if[x < 0] { return mk.bad[]; };
    return mk.pair_of[x];
}
func main[] {
    mut s: i64 = 0;
    handle { bump[4]; } with { state.get[] => { resume s; }, state.put[v] => { set s = v; resume; }, };
    io::print[s, "\n"];
    // nested: inner shadows, the arm runs outside its handler
    handle {
        handle { io::print[state.get[], "\n"]; } with {
            state.get[] => { resume state.get[] + 1; },
            state.put[v] => { resume; },
        };
    } with { state.get[] => { resume 41; }, state.put[v] => { resume; }, };
    // a closure to a noescape parameter
    expr t = handle { apply[closure[][x: i64] return[i64] { return x * state.get[]; }] } with {
        state.get[] => { resume 7; }, state.put[v] => { resume; },
    };
    io::print[t, "\n"];
    mut xs: array[i64, 4] = [5, 6, 7, 8];
    handle { search[xs[0 until 4], 6]; io::print["not here\n"]; } with {
        stop.now[why] => { io::print["stopped: ", why, "\n"]; },
    };
    over[i = 0 to 1] {
        expr p: pair = handle { build[i * 3 - 1] } with {
            mk.pair_of[x] => { resume pair[a = x, b = "ok"]; },
            mk.bad[] => { pair[a = 0 - 1, b = "bad"] },
        };
        io::print[p.a, " ", p.b, "\n"];
    };
}
