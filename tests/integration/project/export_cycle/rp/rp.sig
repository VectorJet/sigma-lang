// one member of the package rp, in a cycle with rc.sig
use[rc];

export use[rc_val from rc];

export func rp_down[n: i64] return[i64] {
    if[n <= 0] { return rc::rc_val[3]; };
    return rp_down[n - 1];
}
