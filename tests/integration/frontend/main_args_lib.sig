// std/process/args and env: the arguments are recorded by main's prologue, so
// code that was not handed argc / argv can still read them. main here takes no
// parameters at all.
// args: -v two words
// expect-out: 4 args, program true
// expect-out: [1] -v [2] two [3] words
// expect-out: has -v true, has -q false, find -v 1, find words 3, beyond ''
// expect-out: PATH set true, SIGMA_NO_SUCH_VAR set false ''
use[std::io];
use[std::process::args];
use[std::process::env];
@unsafe func main[] {
    io::print[
        args::count[],
        " args, program ",
        args::program[].len > 0,
        "\n",
        "[1] ",
        args::get[1],
        " [2] ",
        args::get[2],
        " [3] ",
        args::get[3],
        "\n",
        "has -v ",
        args::has["-v"],
        ", has -q ",
        args::has["-q"],
        ", find -v ",
        args::find["-v", 0],
        ", find words ",
        args::find["words", 0],
        ", beyond '",
        args::get[9],
        "'\n",
        "PATH set ",
        env::has["PATH"],
        ", SIGMA_NO_SUCH_VAR set ",
        env::has["SIGMA_NO_SUCH_VAR"],
        " '",
        env::get["SIGMA_NO_SUCH_VAR"],
        "'\n",
    ];
}
