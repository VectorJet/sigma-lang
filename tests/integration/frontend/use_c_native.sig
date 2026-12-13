// C a header defines (book 26.4.3): static inline functions and
// function-like macros are compiled by sigcc and called like Sigma
// functions, with no #[unsafe_ffi] and no foreign declarations.
// expect-out: 9 10.0 255 42 2.5 12
use[std::io];
use "data/cmacro.h";
func main[] {
    io::print[
        cmacro::MAXV[3, 9],
        " ",
        cmacro::SCALE[4],
        " ",
        cmacro::LOWBYTE[0x1ff],
        " ",
        cmacro::cmacro_twice[21],
        " ",
        cmacro::cmacro_half[5.0],
        " ",
    ];
    expr b = cmacro::cmacro_box[3, 4];
    io::print[cmacro::cmacro_area[b], "\n"];
}
