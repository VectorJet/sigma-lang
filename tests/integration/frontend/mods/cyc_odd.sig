// The other half of the cycle in import_cycle.sig: the one that initializes.
use[tests::integration::frontend::mods::cyc_even];
export const STEP: i64 = 1;
mut calls: i64 = cyc_even::is_even[0];
export func is_odd[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    return cyc_even::is_even[n - 1];
}
