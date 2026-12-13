use[std::io];

use header "math.h" as m { sqrt };

#[unsafe_ffi]
func main[] {
    io::print[m::sqrt[2.25], "\n"];
}
