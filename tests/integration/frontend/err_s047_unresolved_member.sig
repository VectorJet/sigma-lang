// A module member read before its signature is resolved (here a store's
// array dimension, laid out before imported functions get their types)
// is reported, S047, instead of becoming a silent error type that could
// lower as a 0.
// expect-error: S047
// expect-diag: The type of 'component_count' is not known yet
use[std::fs::path];
store S {
    a: array[i64, path::component_count["a/b"]];
}
func main[] return[i64] {
    return 0;
}
