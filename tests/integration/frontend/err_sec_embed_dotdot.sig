// @embedFile reads inside the project only: a '..' segment is S006
// (book 22.3; docs/security/AUDIT.md).
// expect-error: S006
const KEY: str = @embedFile["data/../../../../etc/hostname"];
func main[] {
}
