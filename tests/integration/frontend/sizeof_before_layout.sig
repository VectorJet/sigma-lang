// sizeof of a store or enum declared further down is its real size in an
// array dimension, written there or through a constant (book 2.2.5.4).
// expect-out: 16 32 24 16 16 16
use[std::io];
const N: i64 = sizeof[Pair] as i64;
store Bytes {
    mut direct: array[u8, sizeof[Pair] as i64];
    mut twice: array[u8, N * 2];
    mut nested: array[u8, sizeof[Outer] as i64];
    mut tagged: array[u8, sizeof[Shape] as i64];
}
store Outer {
    p: Pair;
    c: u8;
}
store Pair {
    a: i64;
    b: i64;
}
store[enum] Shape {
    Circle[i64];
    Empty;
}
func main[] {
    mut b: Bytes;
    io::print[b.direct.len, " ", b.twice.len, " ", b.nested.len, " ", b.tagged.len, " ", sizeof[Pair], " ", sizeof[Shape], "\n"];
}
