// half of a cycle with od.sig
use[od];
export func is_even[n: i64] return[i64] { if[n == 0] { return 1; }; return od::is_odd[n - 1]; }
