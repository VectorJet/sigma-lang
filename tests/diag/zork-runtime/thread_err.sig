// An Err from a thread entry ends the program (book 23.8).
// expect-stderr: [Zork][Runtime] error: JobError.Corrupt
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
