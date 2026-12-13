// A S124 diagnostic: a fragment's top-level `return` runs as module-level
// code, where no function encloses it (book 10.4). It must report, not be
// silently dropped.
// expect-error: S124
// flags: -S --fragment
return;
