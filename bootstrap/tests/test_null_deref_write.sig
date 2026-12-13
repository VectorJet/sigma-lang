// test_null_deref_write.sig — writes through a null pointer, should trigger runtime null check halt
// expect-halt

declare func[main()] return[void] {
    op set[deref[0]] = 42;  // Should trigger null pointer dereference check at runtime
}
