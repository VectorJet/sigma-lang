// Handlers across modules: mid passes an effect on that its own module never
// imports.
// expect-out: 41 88 2
use[std::io];
use[config, tick, port from tests::integration::frontend::mods::effkit];
use[mid from tests::integration::frontend::mods::effpass];
func main[] {
    mut calls: i64 = 0;
    handle {
        expr v = mid[2];
        expr w = handle { port[8] + 1 } with {
            config.get[k] => { resume k; }, config.name[] => { resume "x"; }, config.missing[k] => { k * 11 },
        };
        io::print[v, " ", w, " ", calls, "\n"];
    } with { tick.at[n] => { set calls += n; resume calls * 10; }, };
}
