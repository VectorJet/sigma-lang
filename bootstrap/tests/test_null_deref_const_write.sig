// test_null_deref_const_write.sig — writes through a null pointer stored in a const variable
// expect-halt

const[int][zero] = 0;

declare func[main()] return[void] {
    op set[deref[zero]] = 42;
}
