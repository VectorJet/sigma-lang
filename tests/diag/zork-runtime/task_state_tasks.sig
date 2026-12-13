// As task_state.sig, on io::tasks (one thread): the trace and rows are per task:
// a task raises an error with a row of its own, then yields many times
// before it propagates it; other tasks raise and handle errors meanwhile
// (on the pool they also run on the same workers). The task's report, made
// at its entry (an error boundary), shows only its own row and sites.
// expect-stderr: [Zork][Runtime] error: JobError.Corrupt
// expect-stderr:    = note: the reporter's row
// expect-stderr:    = trace: tests/diag/zork-runtime/task_state_tasks.sig:23:27
// expect-no-stderr: a noisy row
// expect-no-stderr: task_state_tasks.sig:17:
// expect-exit: 1
use[std::io];
use[std::io::boundary];
errset JobError { Corrupt; Lost; }
isolated func noisy_part[n: i64] return[i64!JobError] {
    onerror[e] { zork::note["a noisy row"]; };
    if[n > 0] { return Err[JobError.Lost]; };
    return Ok[n];
}
use[std::zork];
isolated func reporter_part[n: i64] return[i64!JobError] {
    onerror[e] { zork::note["the reporter's row"]; };
    if[n > 0] { return Err[JobError.Corrupt]; };
    return Ok[n];
}
isolated func reporter[h: io::handle] return[i64!JobError] {
    expr r = reporter_part[1];
    over[i = 0 until 40] { h.runtime[].yield_now[]; };
    expr v = r?;
    return Ok[v];
}
isolated func noisy_outer[n: i64] return[i64!JobError] {
    onerror[e] { zork::note["a noisy row"]; };
    expr v = noisy_part[n]?;
    return Ok[v];
}
isolated func noisy[h: io::handle] return[i64] {
    over[i = 0 until 40] {
        expr v = noisy_outer[i as i64 + 1] catch[0];
        h.runtime[].yield_now[];
    };
    return 0;
}
func main[] {
    mut p = io::tasks_new[];
    expr rt: io::runtime = addr[p];
    expr h = io::handle_of[rt];
    expr a = io::async[i64][rt, closure[value[h]][] return[i64] { return noisy[h]; }];
    expr b = boundary::async_result[JobError][rt, closure[value[h]][] return[i64!JobError] { return reporter[h]; }];
    expr c = io::async[i64][rt, closure[value[h]][] return[i64] { return noisy[h]; }];
    io::await[i64][rt, a];
    io::await[i64][rt, c];
    io::await[i64][rt, b];
}
