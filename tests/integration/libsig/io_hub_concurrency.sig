// std::io re-exports the concurrency runtime: io::async / io::await on both runtimes
// expect-out: 163 103
use[std::io];

func work[rt: noescape io::runtime, k: i64] return[i64] {
    expr a = io::async[i64][rt, closure[value[k]][] return[i64] { return k * 2; }];
    expr b = io::async[i64][rt, closure[value[k]][] return[i64] { return k + 100; }];
    return io::await[i64][rt, a] + io::await[i64][rt, b];
}

func main[] {
    mut th = io::threaded_new[];
    mut tk = io::tasks_new[];
    io::print[work[addr[th], 21], " ", work[addr[tk], 1], "\n"];
}
