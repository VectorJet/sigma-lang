// a Sigma shared library: exported functions a C program calls
export func twice[x: i64] return[i64] {
    return x * 2;
}
export func tri[n: i64] return[i64] {
    mut s: i64 = 0;
    mut i: i64 = 1;
    limit[i <= n][i += 1] {
        set s += i;
    };
    return s;
}
