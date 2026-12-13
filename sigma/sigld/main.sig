/*
 * sigma/sigld/main.sig — the sigld executable; the linker is link.sig.
 */

use[sigld_main from link];

func main[] return[i64] {
    return sigld_main[];
}
