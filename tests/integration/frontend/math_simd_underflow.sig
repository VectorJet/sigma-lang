// Checked unsigned - on a vector traps R010 when a lane would go negative.
// expect-exit: 10
use[std::io];
func main[] {
    expr a: array[u16, 8] = [9, 9, 9, 9, 9, 9, 9, 1];
    expr b: array[u16, 8] = [1, 1, 1, 1, 1, 1, 1, 2];
    expr v = (a as vector[u16, 8]) - (b as vector[u16, 8]);
    io::print[v[0], "NOT REACHED\n"];
}
