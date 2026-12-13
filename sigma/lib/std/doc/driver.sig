/*
 * std/doc/driver.sig — the program `sig doc` runs when the project has no
 * doc.sig of its own: std::doc with the arguments as given.
 *
 * A project's doc.sig can call doc::run_args[] after setting up what it
 * wants, or write its own pages from `sig explain --facts`.
 */

use[std::doc];

func main[] return[i64] {
    return doc::run_args[];
}
