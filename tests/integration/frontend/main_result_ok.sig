// main returning T!E (book 23.8): an Ok value is the exit status.
// expect-out: ran
// expect-exit: 5
use[std::io];
use[std::core::errors];
func main[] return[i64!errors::CoreError] {
    io::println[["ran"]];
    return Ok[5];
}
