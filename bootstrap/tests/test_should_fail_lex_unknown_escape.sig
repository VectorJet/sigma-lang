// Should fail: \q is not a valid escape sequence → L005 (unknown escape)
// expect-error: 1 error[L005]

declare func[main()] {
    op io.out[str]["a\qb"];
}
