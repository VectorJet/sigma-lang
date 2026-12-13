// exp_lib.sig — re-exporting (flattening) module: `export use[exp_leaf]`
// makes exp_leaf's PUBLIC members reachable under exp_lib's namespace
// (exp_lib.double, exp_lib.H) in addition to exp_lib's own members
// (exp_lib.B, exp_lib.triple). `export` is the first-class spelling of
// `public use` — the flattening keyword.
export use[exp_leaf];

export const[int][B] = 5;

export declare func[triple(x)] return[int] {
    return x * 3;
}
