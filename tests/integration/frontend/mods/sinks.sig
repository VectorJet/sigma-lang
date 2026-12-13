// An interface and a function over it, for iface_values_modules.sig.
interface sink {
    pre[n >= 0]
    op put[self: sink, n: i64] return[i64];
}

func twice[s: noescape sink, n: i64] return[i64] {
    return s.put[n] + s.put[n];
}
