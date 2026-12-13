// Contextual words (book Appendix B): to, step, reverse, from, mode, take,
// swap, wrt, base, derive, timeline, pred, predicate, constraint,
// interface and defaults keep their meaning inside their construct and are
// ordinary names everywhere else. of, size and range are not reserved.
// expect-exit: 0
use[equal from std::core::strings];

store Step {
    mode: i64;
    from: i64;
    to: i64;
}

func size[of: i64] return[i64] {
    return of * 2;
}

func reverse[range: i64] return[i64] {
    return 0 - range;
}

func main[] return[i64] {
    expr mode = 3;
    expr to = 4;
    expr step = 2;
    mut total: i64 = 0;
    over[i = 0 to to step step] {
        set total += i;          // 0 2 4
    };
    over[i = 2 to 0 reverse] {
        set total += i;          // 2 1 0
    };
    expr s = Step[mode = mode, from = 1, to = to];
    expr take = s.mode + s.from + s.to;   // 8
    expr base = size[take] + reverse[1];  // 15
    expr interface = equal["a", "a"];
    mut bad: i64 = 0;
    if[total != 9] { set bad += 1; };
    if[base != 15] { set bad += 2; };
    if[!interface] { set bad += 4; };
    return bad;
}
