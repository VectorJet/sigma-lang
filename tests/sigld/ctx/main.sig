// @ctx[].link_image_bytes: what sigld says about the previous link of this
// output (0 before the first link); tests/harness/sigld.sig links it twice
use[std::io];

func main[] return[i64] {
    expr bytes = @ctx[].link_image_bytes;
    if[bytes == 0] {
        io::print["first link\n"];
    } else {
        io::print["relinked\n"];
    };
    return 0;
}
