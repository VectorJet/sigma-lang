// Stores: fields, defaults, instances, ops mutating self (ch. 14, 15).
// expect-out: 3 4
// expect-out: 8 7
// expect-out: 5
// expect-exit: 15
use[std::io];
store point {
    mut x: i64;
    mut y: i64 = 4;
    op move[self: point, dx: i64, dy: i64] {
        set self.x += dx;
        set self.y += dy;
    }
    op sum[self: point] return[i64] {
        return self.x + self.y;
    }
}
store line {
    a: point;
    mut len: i64;
}
func main[] return[i64] {
    mut p = point[x = 3];
    io::print[p.x, " ", p.y, "\n"];
    p.move[5, 3];
    io::print[p.x, " ", p.y, "\n"];
    expr q = p;
    p.move[1, 1];
    mut l = line[a = point[x = 2, y = 3], len = 0];
    set l.len = l.a.x + l.a.y;
    io::print[l.len, "\n"];
    return q.sum[];
}
