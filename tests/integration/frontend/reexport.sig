// Re-exports (book 20.5-20.6): a re-exported module and an alias of one
// are namespaces of the re-exporting module, re-exported items are its
// members, and a selective import takes them like its own declarations.
// A re-export of a re-export resolves straight to the declaration.
// expect-out: hi
// expect-out: 8 10 6 1
// expect-out: 3 4 0
// expect-exit: 3
use[std::io];
use[tests::integration::frontend::mods::facade];
use[tests::integration::frontend::mods::facade2];
use[clamp, double from tests::integration::frontend::mods::facade];
func main[] return[i64] {
    facade::console::print["hi\n"];
    io::print[
        facade::mathx::twice[4],
        " ",
        facade::clamp[99, 0, 10],
        " ",
        facade::double[3],
        " ",
        facade::local_one[],
        "\n",
        clamp[3, 0, 10],
        " ",
        double[2],
        " ",
        facade2::inner::clamp[0 - 5, 0, 10],
        "\n",
    ];
    return facade2::clamp[3, 0, 9];
}
