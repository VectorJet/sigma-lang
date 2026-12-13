use[inner];
internal func helper[n: i64] return[i64] { return n * 10 + inner::deep[] - 5; }
func odd[n: i64] return[i64] { if[n == 0] { return 0; }; return even[n - 1]; }
private func local[] return[i64] { return 7; }
