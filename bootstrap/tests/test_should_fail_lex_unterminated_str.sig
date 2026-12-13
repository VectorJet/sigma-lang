// Should fail: string literal has no closing quote → L002 (unterminated string)
// expect-error: 1 error[L002]

declare func[main()] {
    op io.out[str]["hello];
}
