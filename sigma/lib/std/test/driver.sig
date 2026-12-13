/*
 * std/test/driver.sig — the program `sigc test` runs when the project has no
 * tests.sig or test.sig of its own (docs/internals/tooling-out-of-compiler.md,
 * T1). It is a std::test::harness program: it runs the [suite.NAME] tables of
 * TESTS.toml beside the working directory, one case each.
 *
 * The policies of a repository's own fixtures live in its harness programs
 * (tests/harness in the Sigma tree), not here; a project without a test
 * program still gets its TESTS.toml suites.
 */

use[std::test::harness];

func main[] return[i64] {
    harness::begin[];
    harness::suites[];
    return harness::finish[];
}
