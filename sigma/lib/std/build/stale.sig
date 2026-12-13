/*
 * std/build/stale — is an output older than its inputs? (libsig build),
 * after nob.h's nob_needs_rebuild / nob_needs_rebuild1.
 *
 *   if[stale::needs_rebuild["build/main", srcs]?] { ... compile ... };
 *
 * An output that does not exist needs a rebuild; an input that does not
 * exist is an error (NotFound), so a typo in a source list is not a silent
 * "up to date". Times are compared to the nanosecond.
 */

mode[functional];

use[std::fs::error];
use[std::fs::stat];

// the modification time of path in nanoseconds since the epoch
func mtime_ns[path: str] return[i64!error::IOError] {
    expr m = stat::metadata[path]?;
    return Ok[m.modified_secs * 1000000000 + m.modified_nanos];
}

// true when out is missing or any input is newer than it
func needs_rebuild[out: str, inputs: noescape slice[str]] return[bool!error::IOError] {
    mut out_t: i64 = 0;
    match mtime_ns[out] {
        Ok[t] => { set out_t = t; },
        Err[e] => {
            match e {
                NotFound => { return Ok[true]; },
                _ => { return Err[e]; },
            };
        },
    };
    mut stale: bool = false;
    over[i = 0 until inputs.len] {
        expr t = mtime_ns[inputs[i]]?;
        if[t > out_t] {
            set stale = true;
        };
    };
    return Ok[stale];
}

// needs_rebuild for one input
func needs_rebuild1[out: str, input: str] return[bool!error::IOError] {
    expr one: array[str, 1] = [input];
    return needs_rebuild[out, one];
}
