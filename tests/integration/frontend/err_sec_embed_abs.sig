// @embedFile reads inside the project only: an absolute path is S006
// (book 22.3; docs/security/AUDIT.md).
// expect-error: S006
const KEY: str = @embedFile["/etc/hostname"];
func main[] {
}
