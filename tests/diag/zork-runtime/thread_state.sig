// The return trace and onerror rows are per thread (book 23.5.1, 23.7.3):
// main's Err starts its trace and adds a row, a worker thread then raises
// and handles errors of its own, and main's report still shows only main's.
// expect-stderr: [Zork][Runtime] error: JobError.Corrupt
// expect-stderr:    = note: main's row
// expect-stderr:    = trace: tests/diag/zork-runtime/thread_state.sig:21:27
// expect-stderr:             tests/diag/zork-runtime/thread_state.sig:33:15
// expect-no-stderr: worker's row
// expect-no-stderr: thread_state.sig:16:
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
