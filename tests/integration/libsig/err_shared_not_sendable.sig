// A shared cell or channel holds only sendable values: a str holds an
// address, so it cannot cross threads (S021).
// expect-error: S021
use[shared_new from std::sync::shared];
func main[] {
    expr c = shared_new[str]["x"];
}
