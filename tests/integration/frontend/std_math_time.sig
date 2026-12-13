// std/math (book 25.5.6) and std/time (25.5.5): the elementary functions
// against known values (within 1e-12), and the clocks.
// expect-out-raw: sqrt ok exp ok log ok sin ok cos ok pow ok floor ok \nslept ok\n
use[std::io];
use[std::core::math];
use[std::core::order];
use[std::time];
func near[a: f64, b: f64] return[bool] {
    expr d = math::fabs[a - b];
    return d <= 0.000000000001 * order::max[1.0, math::fabs[b]];
}
func check[name: str, ok: bool] {
    io::print[name];
    if[ok] {
        io::print[" ok "];
    } else {
        io::print[" BAD "];
    };
}
func main[] {
    check["sqrt", near[math::sqrt[2.0], 1.4142135623730951] && near[math::sqrt[1e10], 100000.0]];
    check["exp", near[math::exp[1.0], math::E] && near[math::exp[0.0 - 3.5], 0.0301973834223185]];
    check["log", near[math::log[math::E], 1.0] && near[math::log[1000.0], 6.907755278982137]];
    check["sin", near[math::sin[math::PI / 6.0], 0.5] && near[math::sin[100.0], 0.0 - 0.5063656411097588]];
    check["cos", near[math::cos[math::PI / 3.0], 0.5] && near[math::cos[0.0 - 2.0], 0.0 - 0.4161468365471424]];
    check["pow", near[math::pow[2.0, 10.0], 1024.0] && near[math::pow[9.0, 0.5], 3.0] && near[math::pow[2.0, 0.0 - 2.0], 0.25]];
    check["floor", math::floor[0.0 - 2.5] == 0.0 - 3.0 && math::ceil[2.1] == 3.0];
    io::print["\n"];
    time::timer_start[];
    expr t0 = time::clock[];
    time::sleep[30];
    expr waited = time::timer_elapsed[];
    if[waited >= 25 && time::clock[] >= t0 && time::now[] > 1600000000] {
        io::print["slept ok\n"];
    } else {
        io::print["slept BAD\n"];
    };
}
