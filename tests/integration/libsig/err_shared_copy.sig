// A handle cannot be copied into a spawned closure: threads get their own
// reference by move[...] after clone[] (S020).
// expect-error: S020
use[std::thread];
use[counter_new from std::sync::shared];
func main[] {
    match counter_new[0] {
        Ok[c] => {
            expr t = thread::spawn[closure[value[c]][] { c.add[1]; }];
            thread::join[t];
            c.drop[];
        },
        Err[e] => {},
    };
}
