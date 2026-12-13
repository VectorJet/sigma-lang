// drop consumes the handle: dropping it twice is a use after move (S017).
// expect-error: S017
use[counter_new from std::sync::shared];
func main[] {
    match counter_new[0] {
        Ok[c] => {
            c.drop[];
            c.drop[];
        },
        Err[e] => {},
    };
}
