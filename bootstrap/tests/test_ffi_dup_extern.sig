// test_ffi_dup_extern.sig — two extern declarations of the same name are a
// duplicate-function error (C023), just like two real funcs.
// expect-error: 1 error[C023]

extern func[puts(s[ptr])] return[int];
extern func[puts(s[ptr])] return[int];

declare func[main()] return[int] {
    return 0;
}
