// Threads (book 5.13, 25.5.8): thread::spawn runs an isolated closure with
// sendable captures on a new thread; join waits for it. Mutexes and
// condition variables are std/sync/mutex.
// expect-out: worker one
// expect-out: worker 42
// expect-out: joined 2
use[std::io];
use[std::thread];
use[std::sync::mutex];
func main[] {
    expr start: i64 = 40;
    expr t1 = thread::spawn[closure[][] {
        io::print["worker one\n"];
    }];
    thread::join[t1];
    expr t2 = thread::spawn[closure[value[start]][] {
        io::print["worker ", start + 2, "\n"];
    }];
    thread::join[t2];
    mut m = mutex::mutex_new[];
    expr mp = addr[m];
    @unsafe {
        mp.lock[];
        mp.unlock[];
    };
    io::print["joined 2\n"];
}
