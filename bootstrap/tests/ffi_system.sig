// test_ffi_system.sig — process execution via extern system(). This is the
// FFI the Sigma frontend driver needs to invoke build/sigil / gcc / ld.
extern func[system(cmd[ptr])] return[int];
extern func[fflush(stream[ptr])] return[int];

declare func[main()] return[int] {
    expr[r] = system["echo hello-from-system"] ;
    eval fflush[0];
    return 42;
}
