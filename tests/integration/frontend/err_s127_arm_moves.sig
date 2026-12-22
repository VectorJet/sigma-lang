// An arm runs once for every operation, so it cannot move a captured value.
// expect-error: S127
effect e { op a[] return[i64]; }
@unsafe func eat[p: own ptr[i64]] {}
@unsafe func f[p: own ptr[i64]] { handle { expr v = e.a[]; } with { e.a[] => { eat[p]; resume 1; }, }; }
func main[] {}
