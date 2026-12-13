// One half of an import cycle with tests/integration/frontend/import_cycle.sig.
use[tests::integration::frontend::mods::cyc_odd];
export func is_even[n: i64] return[i64] {
    if[n == 0] {
        return 1;
    };
    return cyc_odd::is_odd[n - 1];
}
// a constant from the other half of the cycle
export const START: i64 = cyc_odd::STEP + 2;
