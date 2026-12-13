/*
 * compiler/cli/sigc.sig — the sigc executable: fe_main (cli/main) with the
 * segfault handler, the pending --fix edits and the held diagnostics around
 * it. Other programs that link the frontend (the nit runner, std/nit/driver.sig) have
 * roots of their own and call fe_main the same way.
 */

use[std::process::args];
use[fe_run from sigma::compiler::cli::main];

func main[] return[i64] {
    return fe_run[args::count[], args::argv_addr[]];
}
