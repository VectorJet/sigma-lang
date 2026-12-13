// store[mod::Iface] with an interface of another module must provide its
// ops (book 17.13): S050.
// expect-error: S050
use[tests::integration::frontend::mods::sinks];
store[sinks::sink] broken {
    seen: i64;
}
func main[] {
}
