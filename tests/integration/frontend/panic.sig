// panic[msg] renders through the Zork runtime renderer and exits R012.
// expect-exit: 12
func main[] {
    panic["config directory missing"];
}
