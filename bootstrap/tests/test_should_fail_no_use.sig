// Should fail: using io namespace without use[std.io] declaration
// expect-error: 1 error[C017]

declare func[main] {
    op io.out[str]["hello\n"];
}
