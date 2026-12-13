// Test: the same alias name bound to TWO DIFFERENT stores must be rejected
// (E024 duplicate namespace). `use[std.io as X]` + `use[std.fs as X]` would
// otherwise make every `X.op` call ambiguous — resolve_ns_alias would
// silently resolve to whichever hash-table entry the probe finds first
// (source order, not first-import-wins by design). The compiler pins down
// the semantics by rejecting the duplicate alias outright.
// expect-error: 1 error[D024]

use[std.io as X];
use[std.fs as X];

declare func[main()] return[void] {
    op X.out[str]["unreachable\n"];
}
