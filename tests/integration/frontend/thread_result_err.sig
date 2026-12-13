// thread::spawn_result (book 23.8): an Err that a thread entry returns
// is reported by std::zork (stderr) and the program exits with status 1.
// expect-out: worker
// expect-exit: 1
use[std::io];
use[std::thread];
errset JobError { Corrupt; Lost; }
func main[] return[i64] {
    expr t = thread::spawn_result[closure[][] return[i64!JobError] {
        io::print["worker\n"];
        return Err[JobError.Corrupt];
    }];
    thread::join[t];
    io::print["not reached\n"];
    return 0;
}
