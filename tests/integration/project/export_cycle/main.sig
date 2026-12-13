// names reached through a re-export that points back into an import cycle:
// ra::rb_val and rb::ra_val (cycle ra <-> rb), rp::rc_val (package rp <-> rc)
use[ra];
use[rb];
use[rc];
use[rp];

func main[] return[i64] {
    // 13 + 10 + 1 + 10 + 6
    return ra::ra_val[3] + ra::rb_val[0] + rb::ra_val[0]
    + rp::rc_val[5] + rc::rc_down[2];
}
