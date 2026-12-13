// Private declarations left out of pm's interface (book 18.12.6):
// unused_helper is only named there; twice stays, since the public generic
// apply's body, which the interface keeps, calls it.
private func twice[x: i64] return[i64] {
    return x * 2;
}

private func unused_helper[x: i64] return[i64] {
    return x + 1;
}

export func apply[T][x: T] return[T] {
    return twice[x as i64] as T;
}

export func value[] return[i64] {
    return unused_helper[19];
}
