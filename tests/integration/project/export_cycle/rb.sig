// half of the cycle with ra.sig; its `export use` names ra's own function
use[ra];

export use[ra_val from ra];

export func rb_val[n: i64] return[i64] {
    if[n <= 0] { return 10; };
    return ra::ra_val[n - 1] + 1;
}
