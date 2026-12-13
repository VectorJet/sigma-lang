// two modules of a cycle both initialize at run time: D049
use[ic::b];
export func fa[] return[i64] { return 1; }
mut A: i64 = b::fb[];
