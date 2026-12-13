// rexp_b.sig — re-exporting module: `public use[rexp_a]` makes rexp_a's
// PUBLIC members reachable under rexp_b's namespace (rexp_b.double,
// rexp_b.H) in addition to rexp_b's own members (rexp_b.B, rexp_b.triple).
public use[rexp_a];

const[int][B] = 5;

declare func[triple(x)] return[int] {
    return x * 3;
}
