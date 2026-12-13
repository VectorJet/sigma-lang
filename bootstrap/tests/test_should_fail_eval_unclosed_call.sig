// test_should_fail_eval_unclosed_call.sig
// An incomplete call `io.out[int][3;` (missing ']') used to spin the
// second-bracket arg loop forever, storing NULL past the args array into
// .bss and segfaulting. Must now be a clean E001 syntax error.
// No imports needed — the crash reproduces with bare `io.out[int][3;`.
// expect-error: 1 error[P001]

declare func[main()] {
    eval io.out[int][3;
}
