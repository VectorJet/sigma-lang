// sorts before z.sig and reaches its store first: S's field types must
// still resolve with z.sig's imports, not this file's
mode[functional];

store T {
    mut s: S;
    mut n: i64;
}

func make_t[] return[T] {
    return T[s = make_s[], n = 4];
}
