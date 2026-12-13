// A library module for the module tests (book ch. 18).
use[tests::integration::frontend::mods::util];
const SCALE: i64 = 10;
mut calls: i64 = 0;
func twice[x: i64] return[i64] {
    set calls += 1;
    return x * 2;
}
func scaled[x: i64] return[i64] {
    return util::clamp[x * SCALE, 0, 100];
}
private func secret[] return[i64] {
    return 7;
}
