// Should fail: block comment has no closing */ → L003 (unterminated comment)
// expect-error: 1 error[L003]

declare func[main()] {
    /* never closed
    op io.out[str]["hi"];
}
