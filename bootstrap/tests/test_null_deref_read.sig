// test_null_deref_read.sig — reads from a null pointer, should trigger runtime null check halt
// expect-halt

declare func[main()] return[void] {
    deref[0]
}
