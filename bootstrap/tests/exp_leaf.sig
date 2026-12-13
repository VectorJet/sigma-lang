// exp_leaf.sig — a leaf module whose PUBLIC members get re-exported by
// exp_lib.sig (`export use[exp_leaf]`). The private const Z must NOT be
// re-exported — it is invisible outside this module.
export const[int][H] = 21;

export declare func[double(x)] return[int] {
    return x * 2;
}

private const[int][Z] = 7;
