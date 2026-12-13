// rcyc_a.sig — half of a re-export cycle (rcyc_a <-> rcyc_b). Resolution
// finds members before descending (own decls first, then the target's own
// decls), and the depth cap in reexport_search bounds any cycle.
public use[rcyc_b];

const[int][A] = 1;
