// A checked u16 overflow on the console: the runtime paints the screen cyan
// (0x7FE0 in mode 3) and stops in __gba_hang.
func add[a: u16, b: u16] return[u16] {
    return a + b;
}

func main[] {
    expr big: u16 = 65535;
    add[big, 1];
}
