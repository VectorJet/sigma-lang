/*
 * ra <-> rb: a re-export points back into the import cycle both ways.
 * ra re-exports rb's rb_val, and rb re-exports ra's ra_val (book 18.6,
 * 18.12.7): pass 2 of each module's compile resolves a name that the other
 * module of the same unit re-exports.
 */
use[rb];

export use[rb_val from rb];

export func ra_val[n: i64] return[i64] {
    if[n <= 0] { return 1; };
    return rb::rb_val[n - 1] + 1;
}
