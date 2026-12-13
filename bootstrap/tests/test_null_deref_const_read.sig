// test_null_deref_const_read.sig — reads through a null pointer stored in a const variable
// expect-halt

const[int][zero] = 0;

declare func[main()] return[void] {
    deref[zero]
}
