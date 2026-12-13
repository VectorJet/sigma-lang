// use header on the C library's own headers (book 26.4.3), read through
// sigcc's declaration dump: stdio, stdlib, string, time, errno and math
// import without errors, constants, functions and C-layout structs work.
// expect-out: 5 8192 5 2.0 56 0 1
use[std::io];
use header "stdio.h" as c { BUFSIZ, EOF };
use header "stdlib.h" as l { abs };
use header "string.h" as s { strlen, strcmp };
use header "time.h" as t { tm };
use header "errno.h" as e;
use header "math.h" as m { floor };
#[unsafe_ffi]
func main[] {
    expr msg: cstr = "hello";
    io::print[
        s::strlen[msg],
        " ",
        c::BUFSIZ,
        " ",
        l::abs[0 - 5],
        " ",
        m::floor[2.7],
        " ",
        sizeof(t::tm),
        " ",
        s::strcmp[msg, "hello"],
        " ",
        0 - c::EOF,
        "\n",
    ];
}
