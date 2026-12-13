// -g: a function's DWARF end label must not collide with a function named
// <name>_end (std::core::strings has trim and trim_end).
// flags: -g
// expect-exit: 7
func f[] return[i64] { return 3; }
func f_end[] return[i64] { return 4; }
func main[] return[i64] { return f[] + f_end[]; }
