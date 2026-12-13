// half of a cycle with ev.sig
use[ev];
export func is_odd[n: i64] return[i64] { if[n == 0] { return 0; }; return ev::is_even[n - 1]; }
