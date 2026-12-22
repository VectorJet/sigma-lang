// Effect handlers on the console (book 17.9.5): evidence in 32-bit pointers,
// 64-bit and store results through resume, an abort through two frames that
// runs their defers. No heap. EWRAM: 42 when every value is right, else the
// number of the first that is wrong; then the defers' log.
use[gba];

store pair {
    public mut a: i64;
    public mut b: i64;
}

effect cfg {
    op get[k: i64, d: i32] return[i64];
    op both[k: i64] return[pair];
    abort op missing[k: i64] return[void];
}

mut log: i64 = 0;

effect[cfg, state] func port[k: i64] return[i64] {
    defer {
        set log = log * 10 + 1;
    };
    if[k > 9] {
        cfg.missing[k];
    };
    expr p = cfg.both[k];
    return cfg.get[k, 7 as i32] + p.a + p.b * 2;
}

effect[cfg, state] func deep[k: i64] return[i64] {
    defer {
        set log = log * 10 + 2;
    };
    return port[k] + port[k + 5];
}

func answer[] return[i64] {
    mut hits: i64 = 0;
    expr one      = handle { deep[1] } with {
        cfg.get[k, d] => {
            set hits += 1;
            resume k * 100 + (d as i64);
        },
        cfg.both[k] => { resume pair[a = k, b = 5000000000]; },
        cfg.missing[k] => { 0 - k },
    };
    expr two = handle { deep[6] } with {
        cfg.get[k, d] => {
            set hits += 1;
            resume k * 100 + (d as i64);
        },
        cfg.both[k] => { resume pair[a = k, b = 2]; },
        cfg.missing[k] => { 0 - k },
    };
    if[one != 20000000721] {
        return 1;
    };
    if[two != 0 - 11] {
        return 2;
    };
    if[hits != 3] {
        return 3;
    };
    return 42;
}

func main[] {
    gba::write32[gba::EWRAM, answer[] as u32];
    gba::write32[gba::EWRAM + 4, log as u32];
}
