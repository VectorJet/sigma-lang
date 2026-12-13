// rcyc_b.sig — the other half of the rcyc_a <-> rcyc_b re-export cycle.
// rcyc_a.B resolves through rcyc_a -> rcyc_b without infinite recursion.
public use[rcyc_a];

const[int][B] = 2;
