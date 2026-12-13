// A functional root starts at its timeline (book 18.2.3); it has no main.
// expect-out: step 1
// expect-out: step 2
mode[functional];
use[std::io];
func stage[n: i64] {
    io::print["step ", n, "\n"];
}
timeline {
    stage[1];
    stage[2];
}
