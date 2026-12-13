// thread_state.sig as a static PIE without the C library (--pie --no-libc):
// _start runs __sigma_tls_init, which finds the load bias through PT_PHDR,
// applies the RELATIVE relocations and maps the biased TLS template; std threads are raw clones with their own TLS.
// flags: --pie --no-libc
// expect-stderr: [Zork][Runtime] error: JobError.Corrupt
// expect-stderr:    = note: main's row
// expect-stderr:    = trace: tests/diag/zork-runtime/thread_state_pie_nolibc.sig:22:27
// expect-stderr:             tests/diag/zork-runtime/thread_state_pie_nolibc.sig:34:15
// expect-no-stderr: worker's row
// expect-no-stderr: thread_state_pie_nolibc.sig:17:
// expect-exit: 1
use[std::zork];
use[std::thread];
errset JobError { Corrupt; Lost; }
isolated func worker_part[n: i64] return[i64!JobError] {
    onerror[e] { zork::note["worker's row"]; };
    if[n > 0] { return Err[JobError.Lost]; };
    return Ok[n];
}
func main_part[n: i64] return[i64!JobError] {
    onerror[e] { zork::note["main's row"]; };
    if[n > 0] { return Err[JobError.Corrupt]; };
    return Ok[n];
}
func main[] return[i64!JobError] {
    expr r = main_part[1];
    expr t = thread::spawn[closure[][] {
        mut i: i64 = 0;
        limit[i < 50][i +%= 1] {
            expr v = worker_part[i + 1] catch[0];
        };
    }];
    thread::join[t];
    expr v = r?;
    return Ok[v];
}
