/*
 * std/fmt/driver.sig — the program `sigc fmt` runs when the project has no
 * fmt.sig of its own (docs/internals/tooling-out-of-compiler.md, F1). It links
 * nothing but std: the layout itself is the compiler's `sigc --fmt`, one
 * process per file (std::fmt::source has the arguments and the walk).
 *
 * A project's fmt.sig does the same by calling source::run[] with the defaults
 * it wants:
 *
 *   use[std::fmt::source];
 *   func main[] return[i64] { return source::run[["--check", "src"]]; }
 */

use[std::fmt::source];

func main[] return[i64] {
    return source::run_args[];
}
