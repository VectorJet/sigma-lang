// Should fail: \xG1 is not a valid hex escape → L006 (malformed \xNN)
// expect-error: 1 error[L006]

declare func[main()] {
    op io.out[str]["a\xG1b"];
}
