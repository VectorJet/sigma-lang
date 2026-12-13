// A hook may run around any timeline entry, not only main (book 18.3).
// expect-out: [load] main [done]
use[std::io];
func open_log[] -> before[load] {
    io::print["["];
}
func close_log[] -> after[load] {
    io::print["] "];
}
func load[] {
    io::print["load"];
}
func done[] {
    io::print["[done]\n"];
}
func main[] {
    io::print["main "];
}
timeline {
    load[];
    main[];
    done[];
}
