// A store of another module implementing tests::integration::frontend::mods::sinks::sink.
use[tests::integration::frontend::mods::sinks];

store[sinks::sink] counter {
    public mut seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return self.seen + n;
    }
}
