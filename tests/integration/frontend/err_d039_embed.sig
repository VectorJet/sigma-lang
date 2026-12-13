// @embedFile of a missing file is D039 (book 22.3).
// expect-error: D039
const DATA: str = @embedFile["data/no_such_file.txt"];
func main[] {
}
