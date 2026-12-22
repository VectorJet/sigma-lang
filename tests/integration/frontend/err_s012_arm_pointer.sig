// A pointer to an arm's local does not outlive it.
// expect-error: S012
effect e { op at[] return[ptr[i64]]; }
func main[] { handle { expr p = e.at[]; } with { e.at[] => { mut y: i64 = 3; resume addr[y]; }, }; }
