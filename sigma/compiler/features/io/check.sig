// features/io/check — the io builtins (`io.out`, `io.in`): which types print and scan.

use[
    AK_IN,
    AK_OUT,
    AK_PRINT,
    AK_SCAN,
    TN_U8,
    TY_BOOL,
    TY_CHAR,
    TY_CSTR,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_INT,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STR,
    from defs
];
use[range_is from rt];
use[as_ty from records];
use[ty_named, ty_void from sigma::compiler::infrastructure::types::database];
use[ty_is_complex from sigma::compiler::meta::types::num::family];
use[msg_types, sem_actual, sem_err from sigma::compiler::infrastructure::sema::report];
use[io_library_hint from sigma::compiler::features::io::library];
use[is_place from sigma::compiler::features::bindings::check];

// the application kind of an io.* name the compiler lowers itself, or 0
export func io_builtin[name: i64, nlen: i64] return[i64] {
    if[range_is[name, nlen, "out"] == 1] {
        return AK_OUT;
    };
    if[range_is[name, nlen, "print"] == 1] {
        return AK_PRINT;
    };
    if[range_is[name, nlen, "in"] == 1] {
        return AK_IN;
    };
    if[range_is[name, nlen, "scan"] == 1] {
        return AK_SCAN;
    };
    return 0;
}

// io.in / io.scan read into a place of a scalar type: ints, floats, bool, char
export func check_scannable[n: i64, t: i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_ERROR] {
            return;
        };
        if[k == TY_SLICE && as_ty[t].a == ty_named[TN_U8]] {
            // name[..]: the reader wanted a line of text
            io_library_hint["scan-into-slice", n];
            sem_err["S006", n, "io::scan cannot read text into a slice"];
            return;
        };
        if[is_place[n] == 0 && (k == TY_STR || k == TY_CSTR || k == TY_SLICE)] {
            io_library_hint["scan-text-value", n];
            sem_err["S006", n, "io::scan cannot read text"];
            return;
        };
        if[is_place[n] == 0] {
            io_library_hint["scan-non-place", n];
            sem_err["S006", n, "io::scan needs a variable to read into"];
            return;
        };
        if[k == TY_STR || k == TY_CSTR] {
            io_library_hint["scan-into-string", n];
            sem_err["S007", n, "io::scan cannot read a str"];
            return;
        };
        if[(k == TY_INT && as_ty[t].a <= 64) || k == TY_BOOL || k == TY_CHAR || k == TY_F32 || k == TY_F64] {
            return;
        };
        sem_actual[t];
        sem_err[
            "S007",
            n,
            msg_types["io.in cannot read a value of type ", t, "", ty_void[], ""],
        ];
    };
}

export func check_printable[n: i64, t: i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_INT || k == TY_BOOL || k == TY_CHAR || k == TY_STR || k == TY_CSTR || k == TY_F32 || k == TY_F64 || k == TY_ERROR || k == TY_PTR || k == TY_RAWPTR] {
            return;
        };
        if[ty_is_complex[t] == 1] {
            // a+bi (book 1.4)
            return;
        };
        if[k == TY_SLICE && as_ty[t].a == ty_named[TN_U8]] {
            // bytes print as text
            return;
        };
        sem_actual[t];
        sem_err[
            "S007",
            n,
            msg_types["io.out cannot print a value of type ", t, "", ty_void[], ""],
        ];
    };
}
