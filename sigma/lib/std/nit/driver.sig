/*
 * std/nit/driver.sig — the nit runner's program (std/nit/runner): what
 * `sigc nit` builds when the project has no nit.sig of its own.
 */

use[std::nit::runner];

func main[] return[i64] {
    return runner::run[];
}
