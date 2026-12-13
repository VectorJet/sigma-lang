// An interface value has only its interface's ops (book 17.13): C018.
// expect-error: C018
interface sink {
    op put[self: sink, n: i64] return[i64];
}
store[sink] counter {
    seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return n;
    }
    op extra[self: counter] return[i64] {
        return 0;
    }
}
func get[s: noescape sink] return[i64] {
    return s.extra[];
}
func main[] {
}
