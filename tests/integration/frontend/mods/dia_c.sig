// The shared import of a diamond: initializes before both importers.
mode[mixed];
use[std::io];
mut cval: i64 = 0;
io::out["c\n"];
set cval = 5;
