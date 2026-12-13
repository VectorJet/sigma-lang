export func spin[n: i64] return[i64] {
    mut s: i64 = 0;
    mut i: i64 = 0;
    limit[i < n][i += 1] { set s += i; };
    return s;
}
