// Effects used across modules: a marker, one with an abort op, one without.
use[std::io];
export effect audit = [io];
export effect config { op get[k: i64] return[i64]; op name[] return[str]; abort op missing[k: i64] return[i64]; }
export effect tick { op at[n: i64] return[i64]; }
mut hits: i64 = 0;
func deep[x: i64] { io::print[x, "\n"]; }
export func show[x: i64] { deep[x]; }
export func add[a: i64, b: i64] return[i64] { return a + b; }
export func bump[] return[i64] { set hits += 1; return hits; }
export effect[audit] func note[x: i64] { deep[x]; }
export func each[T: type][x: T, f: noescape func[T] return[void]] { f[x]; }
export store printer { v: i64; op go[p: printer] { deep[p.v]; } }
export func ticks[] return[i64] { return tick.at[1]; }
export effect[config, tick] func port[k: i64] return[i64] {
    if[k > 5] { return config.missing[k]; };
    return config.get[k] + ticks[];
}
export func safe_port[k: i64] return[i64] {
    return handle { port[k] } with {
        config.get[x] => { resume x; },
        config.name[] => { resume "in"; },
        config.missing[x] => { 0 - x },
    };
}
