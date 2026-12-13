// test_warn_halt_deprecated.sig
// Verifies that the old op halt[...] syntax emits W002 warning
// expect-halt

declare func[main]() {
    op halt["This old syntax is deprecated"];
}
