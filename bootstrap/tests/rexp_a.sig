// rexp_a.sig — a leaf module whose PUBLIC members get re-exported by
// rexp_b.sig (`public use[rexp_a]`). The private const Z must NOT be
// re-exported — it is invisible outside this module.
const[int][H] = 21;

declare func[double(x)] return[int] {
    return x * 2;
}

private const[int][Z] = 7;
