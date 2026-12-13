// test_ffi_missing_func.sig — `extern` must introduce a `func` declaration;
// anything else is a syntax error (P001).
// expect-error: 1 error[P001]

extern puts[s[ptr]] return[int];

declare func[main()] return[int] {
    return 0;
}
