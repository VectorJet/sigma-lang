// Checked integer + on a vector traps R010 when any one lane overflows,
// as the element-by-element form does (book 6.3, 29.15).
// expect-exit: 10
use[std::io];
func main[] {
    expr a: array[i32, 4] = [1, 2, 2147483647, 4];
    expr b: array[i32, 4] = [1, 1, 1, 1];
    expr v = (a as vector[i32, 4]) + (b as vector[i32, 4]);
    io::print[v[0], "NOT REACHED\n"];
}
