// cyc_a.sig — half of a compile-time import cycle (cyc_a <-> cyc_b).
// The splicer's dedup-on-namespace registry is what breaks the cycle: cyc_a
// is recorded before its own nested scan, so when cyc_b's scan re-imports
// cyc_a the dedup check skips it instead of recursing forever.
use[cyc_b];

const[int][A] = 1;
