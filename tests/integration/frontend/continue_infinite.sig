// A continue does not let an infinite loop fall through.
// expect-out: still here
use[std::io];

func endless[] return[i64] {
    limit {
        continue;
    };
}

func main[] {
    io::out["still here\n"];
}
