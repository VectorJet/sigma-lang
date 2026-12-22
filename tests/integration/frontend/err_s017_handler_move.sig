// The body moved the value an arm uses.
// expect-error: S017
effect e { op a[] return[i64]; }
@unsafe func eat[p: own ptr[i64]] {}
@unsafe func f[p: own ptr[i64]] { handle { eat[p]; expr v = e.a[]; } with { e.a[] => { resume deref[p]; }, }; }
func main[] {}
