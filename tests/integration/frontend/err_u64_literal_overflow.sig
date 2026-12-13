// A decimal literal one above UINT64_MAX cannot be stored in u64.
// expect-error: S005
const INVALID_U64: u64 = 18446744073709551616;
func main[] {}
