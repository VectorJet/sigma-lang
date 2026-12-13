// in a cycle with the package pk, which imports it back
use[pk];
mut G: i64 = 0;
export func depth[] return[i64] { return pk::down[3]; }
export func up[n: i64] return[i64] { return n; }
