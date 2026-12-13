// calls b without importing it: one package namespace
export func total[] return[i64] { return helper[3] + 1; }
func even[n: i64] return[i64] { if[n == 0] { return 1; }; return odd[n - 1]; }
private func local[] return[i64] { return 100; }
export func area[x: i64] return[i64] { return x * x + even[4] - 1 + local[] - 100; }
