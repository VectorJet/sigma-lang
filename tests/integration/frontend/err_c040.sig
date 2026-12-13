// A private member of another module is C040.
// expect-error: C040
use[tests::integration::frontend::mods::mathx];
func main[] {
    expr s = mathx::secret[];
}
