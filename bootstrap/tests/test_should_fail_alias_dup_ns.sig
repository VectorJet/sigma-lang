// Should fail: aliasing does not bypass the duplicate-import check.
// Importing std.io twice — the first time aliased as iop — must still
// raise E024, because the use-scan registers the real name alongside the
// alias and E024 compares use-declaration paths, not the alias.
// expect-error: 1 error[D024]

use[std.io as iop];
use[std.io];  // duplicate import of std.io, even though the first is aliased

declare func[main] {
    op iop.out[str]["unreachable\n"];
}
