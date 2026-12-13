// rc <-> the directory package rp, whose member re-exports rc_val back into
// the cycle: the package's aggregate interface names a declaration of the
// module that imports it.
use[rp];

export func rc_val[n: i64] return[i64] {
    return n * 2;
}

export func rc_down[n: i64] return[i64] {
    return rp::rp_down[n];
}
