// test_should_fail_module_missing.sig — importing a missing module is a
// genuine compile error: the splicer reports error[E039] and lists every
// search path it tried (<importer_dir><path>.sig, <path>.sig, std/<path>.sig).
// tests/leaf.sig imports tests/ghost.sig, which does not exist. The only
// case that still degrades to a forward declaration is a same-file store
// shadow (use[X] + store[X] in one file) — see
// test_should_pass_module_forward_decl.sig.
// expect-error: 1 error[D039]: Module not found: ghost

use[std.io];
use[leaf];

declare func[main] {
    expr[v] = leaf.ghost_val;
    eval io.out[int][v];
}
