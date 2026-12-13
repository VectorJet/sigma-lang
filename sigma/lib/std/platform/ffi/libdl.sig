// std/platform/ffi/libdl — the C library's dynamic loader, for c_abi (book 26.8).
// Kept in its own module so that c_abi's dlopen and dlsym wrappers can
// keep the C names.

mode[functional];

foreign "C" {
    func dlopen[path: noescape cstr, flags: i32] return[rawptr];
    func dlsym[handle: rawptr, name: noescape cstr] return[rawptr];
}
