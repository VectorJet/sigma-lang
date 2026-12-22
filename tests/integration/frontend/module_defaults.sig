// Module defaults (book 18.11): under defaults[effects] undeclared
// functions are pure; effect[...] says what a function may do instead.
// expect-out: 9 2
use[std::io];
defaults[immutable, effects];
mut ticks: i64 = 0;
func sq[x: i64] return[i64] {
    return x * x;
}
effect[state] func tick[] {
    set ticks += 1;
}
effect[io] func show[x: i64, sep: str] {
    io::print[x, sep];
}
effect[io, state] func main[] {
    show[sq[3], " "];
    tick[];
    tick[];
    show[ticks, "\n"];
}
