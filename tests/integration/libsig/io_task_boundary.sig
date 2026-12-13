// A task entry is an error boundary (book 23.8): io::boundary::async_result
// passes an Ok through the future; an Err is reported by Zork and the
// program exits with status 1, on the task runtime and on the pool.
// expect-out: ok 41
// expect-exit: 1
use[std::io];
use[std::io::boundary];

errset Bad {
    Corrupt,
}

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr good = boundary::async_result[Bad][rt, closure[][] return[i64!Bad] { return Ok[41]; }];
    io::print["ok ", io::await[i64][rt, good], "\n"];
    mut p = io::pool_new[2];
    expr pr: io::runtime = addr[p];
    expr bad = boundary::async_result[Bad][pr, closure[][] return[i64!Bad] { return Err[Bad.Corrupt]; }];
    io::await[i64][pr, bad];
    io::print["not reached\n"];
}
