// Globals: static storage, mutable globals, logical operators (ch. 18, 6.x).
// expect-out: 3
// expect-out: yes
// expect-exit: 6
use[std::io];
mut counter: i64 = 0;
expr limit_v: i64 = 3;
func bump[] {
    set counter += 1;
}
func main[] return[i64] {
    limit[i = 0][i < limit_v][i += 1] {
        bump[];
    };
    io::print[counter, "\n"];
    if[counter == 3 && 1 < 2 < 3] {
        io::out["yes\n"];
    };
    return counter + limit_v;
}
