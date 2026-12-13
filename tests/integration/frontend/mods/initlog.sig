// A mixed module with initialization code (book 18.2.2).
mode[mixed];
use[std::io];
mut booted: i64 = 0;
io::out["initlog: init\n"];
set booted = 7;
