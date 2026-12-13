// Test: the same module imported under TWO different aliases — both aliases
// coexist and resolve to the same real store, and the real name keeps
// working too. E024 only rejects a duplicate when at least one import is
// NOT aliased; two aliased imports register distinct alias names (the shared
// real name is registered once and found by either alias).
// expect-out-raw: iop io2 io\n

use[std.io as iop];
use[std.io as io2];

declare func[main()] return[void] {
    op iop.out[str]["iop "];
    op io2.out[str]["io2 "];
    op io.out[str]["io\n"];
}
