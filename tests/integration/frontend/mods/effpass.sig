// Passes tick on without importing the module that declares it.
use[ticks, safe_port from tests::integration::frontend::mods::effkit];
export func mid[k: i64] return[i64] { return ticks[] + ticks[] * k + safe_port[9]; }
