// test_ffi_only_extern.sig — a program of ONLY extern declarations has
// nothing to run: extern funcs declare no body, so they must not satisfy
// the "at least one function" check (C022) or the main requirement (C021).
// expect-error: 1 error[C022]

extern func[puts(s[ptr])] return[int];
extern func[malloc(n[int])] return[ptr];
