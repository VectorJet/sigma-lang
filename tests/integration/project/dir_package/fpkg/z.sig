mode[functional];

use[kinds];

store S {
    mut kind: kinds::Kind;
}

func make_s[] return[S] {
    return S[kind = kinds::Kind.B];
}

func weight[t: T] return[i64] {
    if[t.s.kind == kinds::Kind.B] {
        return t.n * 10;
    };
    return t.n;
}
