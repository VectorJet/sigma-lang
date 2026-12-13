// Packed integer storage (book 2.2.5.5, decision #4): int[N] takes
// ceil(N/8) bytes, so array[i24, 4] is 12 bytes, a store of
// { u8, i24, u8 } is 5, and neighbouring elements keep their values.
// expect-out: 3 12 5 6
// expect-out: -1 1193046 -8388608 255
use[std::io];
store rec {
    a: u8;
    b: i24;
    c: u8;
}
func main[] {
    io::print[sizeof(i24), " ", sizeof(array[i24, 4]), " ", sizeof(rec), " ", sizeof(u48), "\n"];
    mut xs: array[i24, 3];
    set xs[0] = 0 - 1;
    set xs[1] = 1193046;
    set xs[2] = 0 - 8388608;
    expr r = rec[a = 1, b = 0 - 5, c = 255];
    io::print[xs[0], " ", xs[1], " ", xs[2], " ", r.c, "\n"];
}
