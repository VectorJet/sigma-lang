/*
 * std/platform/ffi/c_abi — calling C through function pointers (book 25.5.11).
 *
 * dlopen / dlsym come from the C library (book 26.8), so a program that
 * uses them links libc. The call_c ops marshal a slice[any] (book 5.3):
 * integers, bools, chars and pointers travel in the integer argument
 * registers, f64 in the floating-point ones; the callee is called through
 * one signature of six integer and eight f64 parameters, which reaches any
 * C function with at most six integer-class and eight double arguments on
 * every target (the two register files are independent). An argument of
 * another type (f32, aggregates) stops the program (R012). A str passes
 * its data pointer.
 */

// declarations only: every module mode may import it (book 18.2.3)
mode[functional];

use[std::platform::ffi::libdl];

const RTLD_NOW: i32 = 2;

// the type ids an any carries, taken from values of each type
store ids {
    i64_id:    i64;
    i32_id:    i64;
    i16_id:    i64;
    i8_id:     i64;
    u64_id:    i64;
    u32_id:    i64;
    u16_id:    i64;
    u8_id:     i64;
    bool_id:   i64;
    char_id:   i64;
    f64_id:    i64;
    rawptr_id: i64;
    cstr_id:   i64;
    str_id:    i64;
}

private @unsafe func id_of[v: noescape any] return[i64] {
    return deref[bitcast[addr[v] as rawptr, ptr[i64]]];
}

// unsafe: raw pointer in the signature: the compiler cannot establish its provenance or bounds
internal @unsafe func value_at[v: noescape any] return[rawptr] {
    return deref[bitcast[bitcast[addr[v] as rawptr, i64] + 8, rawptr], rawptr];
}

private @unsafe func known_ids[] return[ids] {
    expr a: i64    = 0;
    expr b: i32    = 0;
    expr c: i16    = 0;
    expr d: i8     = 0;
    expr e: u64    = 0;
    expr f: u32    = 0;
    expr g: u16    = 0;
    expr h: u8     = 0;
    expr k: bool   = false;
    expr l: char   = 'a';
    expr m: f64    = 0.0;
    expr n: rawptr = bitcast[0, rawptr];
    expr o: cstr   = "";
    expr q: str    = "";
    return ids[
        i64_id = id_of[a],
        i32_id = id_of[b],
        i16_id = id_of[c],
        i8_id = id_of[d],
        u64_id = id_of[e],
        u32_id = id_of[f],
        u16_id = id_of[g],
        u8_id = id_of[h],
        bool_id = id_of[k],
        char_id = id_of[l],
        f64_id = id_of[m],
        rawptr_id = id_of[n],
        cstr_id = id_of[o],
        str_id = id_of[q],
    ];
}

// the registers of one call
store regs {
    mut i0: i64;
    mut i1: i64;
    mut i2: i64;
    mut i3: i64;
    mut i4: i64;
    mut i5: i64;
    mut ni: i64;
    mut f0: f64;
    mut f1: f64;
    mut f2: f64;
    mut f3: f64;
    mut f4: f64;
    mut f5: f64;
    mut f6: f64;
    mut f7: f64;
    mut nf: i64;
}

func put_int[r: inout ptr[regs], v: i64] {
    expr k = r.ni;
    if[k >= 6] {
        panic["c_abi: more than six integer arguments"];
    };
    if[k == 0] { set r.i0 = v; };
    if[k == 1] { set r.i1 = v; };
    if[k == 2] { set r.i2 = v; };
    if[k == 3] { set r.i3 = v; };
    if[k == 4] { set r.i4 = v; };
    if[k == 5] { set r.i5 = v; };
    set r.ni = k + 1;
}

func put_f64[r: inout ptr[regs], v: f64] {
    expr k = r.nf;
    if[k >= 8] {
        panic["c_abi: more than eight floating-point arguments"];
    };
    if[k == 0] { set r.f0 = v; };
    if[k == 1] { set r.f1 = v; };
    if[k == 2] { set r.f2 = v; };
    if[k == 3] { set r.f3 = v; };
    if[k == 4] { set r.f4 = v; };
    if[k == 5] { set r.f5 = v; };
    if[k == 6] { set r.f6 = v; };
    if[k == 7] { set r.f7 = v; };
    set r.nf = k + 1;
}

// the arguments sorted into registers
private @unsafe func marshal[args: noescape slice[any]] return[regs] {
    expr t = known_ids[];
    mut r  = regs[ni = 0, nf = 0];
    over[i = 0 until args.len] {
        expr v  = args[i];
        expr id = id_of[v];
        expr p  = value_at[v];
        if[id == t.i64_id || id == t.u64_id || id == t.rawptr_id || id == t.cstr_id] {
            put_int[addr[r], deref[p, i64]];
        } elif[id == t.i32_id] {
            put_int[addr[r], deref[p, i32] as i64];
        } elif[id == t.u32_id || id == t.char_id] {
            put_int[addr[r], deref[p, u32] as i64];
        } elif[id == t.i16_id] {
            put_int[addr[r], deref[p, i16] as i64];
        } elif[id == t.u16_id] {
            put_int[addr[r], deref[p, u16] as i64];
        } elif[id == t.i8_id] {
            put_int[addr[r], deref[p, i8] as i64];
        } elif[id == t.u8_id || id == t.bool_id] {
            put_int[addr[r], deref[p, u8] as i64];
        } elif[id == t.str_id] {
            put_int[addr[r], deref[p, i64]];
        } elif[id == t.f64_id] {
            put_f64[addr[r], deref[p, f64]];
        } else {
            panic["c_abi: an argument of a type C calls do not take here"];
        };
    };
    return r;
}

// load a C library (RTLD_NOW); null when it cannot be loaded. The name is
// copied into a NUL-terminated buffer whose writes are bounds-checked.
#[unsafe_ffi]
// unsafe: raw pointer in the signature: the compiler cannot establish its provenance or bounds
internal @unsafe func dlopen[path: str] return[voidptr] {
    mut buf: array[u8, 4096];
    over[i = 0 until path.len] {
        set buf[i] = path[i];
    };
    set buf[path.len] = 0;
    return libdl::dlopen[addr[buf[0]] as cstr, RTLD_NOW];
}

// a symbol of a loaded library (the name is copied as in dlopen)
#[unsafe_ffi]
// unsafe: raw pointer in the signature: the compiler cannot establish its provenance or bounds
internal @unsafe func dlsym[handle: voidptr, name: str] return[voidptr] {
    mut buf: array[u8, 1024];
    over[i = 0 until name.len] {
        set buf[i] = name[i];
    };
    set buf[name.len] = 0;
    return libdl::dlsym[handle, addr[buf[0]] as cstr];
}

// unsafe: raw pointer in the signature: the compiler cannot establish its provenance or bounds
internal @unsafe func call_c_i64[fp: voidptr, args: noescape slice[any]] return[i64] {
    expr r = marshal[args];
    expr f = bitcast[fp, func[i64, i64, i64, i64, i64, i64, f64, f64, f64, f64, f64, f64, f64, f64] return[i64]];
    return f[r.i0, r.i1, r.i2, r.i3, r.i4, r.i5, r.f0, r.f1, r.f2, r.f3, r.f4, r.f5, r.f6, r.f7];
}

// unsafe: raw pointer in the signature: the compiler cannot establish its provenance or bounds
internal @unsafe func call_c_f64[fp: voidptr, args: noescape slice[any]] return[f64] {
    expr r = marshal[args];
    expr f = bitcast[fp, func[i64, i64, i64, i64, i64, i64, f64, f64, f64, f64, f64, f64, f64, f64] return[f64]];
    return f[r.i0, r.i1, r.i2, r.i3, r.i4, r.i5, r.f0, r.f1, r.f2, r.f3, r.f4, r.f5, r.f6, r.f7];
}
