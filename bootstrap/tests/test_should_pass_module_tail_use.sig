// test_should_pass_module_tail_use.sig — importing a module whose entire
// body is a nested use[...] clause (see tests/sub/tail.sig). This locks the
// restore-marker tail behavior: tail's marker must switch back correctly
// even though tail contributes zero tokens after its nested import, and the
// sibling use[sub.helper] in this file must still bind helper in main scope
// (the splice is deduped — helper was already spliced by tail — but the use
// node must still register the name).
//
//   main ──use[sub.tail]──> tests/sub/tail.sig
//                              └──use[helper]──> tests/sub/helper.sig
//   main ──use[sub.helper]──> deduped splice, name still bound
//
// Expected output:
//   12
// expect-out-raw: 12\n

use[std.io];
use[sub.tail];
use[sub.helper];

declare func[main] {
    expr[r] = helper.double[6];
    eval io.out[int][r];
    eval io.out[str]["\n"];
}
