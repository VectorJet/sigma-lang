// A field default may call an imported function. Defaults are checked after
// signatures are resolved, so the call is made, not lowered as a 0 (an i64
// result) or as a mistyped struct (S071, a store result).
// expect-exit: 0
use[std::fs::path];
use[std::build::plan];

store Opts {
    depth: i64 = path::component_count["a/b/c"];
    names: plan::List = plan::list[];
    level: i64 = 1;
}

func main[] return[i64] {
    expr o = Opts[level = 2];
    expr p = Opts[names = plan::of[["x", "y"]]];
    mut bad: i64 = 0;
    if[o.depth != 3] { set bad += 1; };
    if[o.names.len[] != 0 || o.level != 2] { set bad += 2; };
    if[p.names.len[] != 2 || p.depth != 3 || p.level != 1] { set bad += 4; };
    return bad;
}
