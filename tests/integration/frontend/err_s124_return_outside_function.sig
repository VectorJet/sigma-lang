// A S124 diagnostic: return in a module-level initializer, where no function
// encloses it (book 10.4). It must report, not crash the compiler.
// expect-error: S124
expr picked = match 1 {
    0 => 0,
    _ => return 1,
};
