// test_null_deref_vec_read.sig — reads through a null pointer stored in a vec element
// expect-halt

declare func[main()] return[void] {
    vec[int][p] size[1];
    op set[p[0]] = 0;
    deref[p[0]]
}
