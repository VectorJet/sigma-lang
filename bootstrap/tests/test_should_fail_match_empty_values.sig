// test_should_fail_match_empty_values.sig
// A match arm value list with an empty slot `[,,]` used to store a NULL
// value expression, which later crashed semantic analysis. Must now be a
// clean E001 syntax error.
// expect-error: 1 error[P001]

declare func[main()] {
    match[1] {
        [,,] {
        }
    };
}
