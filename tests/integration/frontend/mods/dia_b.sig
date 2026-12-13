// The second side of a diamond: imported after dia_a, but still after dia_c.
mode[mixed];
use[std::io];
use[tests::integration::frontend::mods::dia_c];
io::print["b sees ", dia_c::cval, "\n"];
