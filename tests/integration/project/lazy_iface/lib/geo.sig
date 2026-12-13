// many declarations; each importer names a few of them (book 18.12.6)
store point {
    x: i64;
    y: i64;
    op norm1[self: point] return[i64] { return abs1[self.x] + abs1[self.y]; }
}
private func abs1[v: i64] return[i64] { if[v < 0] { return 0 - v; }; return v; }
const SCALE: i64 = 3;
export func origin[] return[point] { return point[x=0, y=0]; }
export func at[x: i64, y: i64] return[point] { return point[x=x, y=y]; }
export func scaled[v: i64] return[i64] { return v * SCALE; }
// a generic body is in the interface: what it names loads with it
export func twice[T][v: T] return[T] { return pick[v] + pick[v]; }
func pick[T][v: T] return[T] { return v; }
export func unused_a[] return[i64] { return 1; }
export func unused_b[] return[point] { return origin[]; }
