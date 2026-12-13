// cyc_b.sig — the other half of the cyc_a <-> cyc_b import cycle. Its own
// nested scan finds use[cyc_a], which the dedup registry already contains
// (cyc_a is mid-splice), so the re-import is skipped and the cycle ends.
use[cyc_a];

const[int][B] = 2;
