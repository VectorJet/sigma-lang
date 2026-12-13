// a constant that depends on itself through a cycle: S047
use[kc::b];
export const A: i64 = b::B + 1;
