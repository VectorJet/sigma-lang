// A hook around main makes the entry a wrapper that calls the user's main;
// the wrapper records argc / argv and passes them on.
// args: x y
// expect-out: before 3
// expect-out: main 3 x y
// expect-out: after
use[std::io];
use[std::process::args];
func announce[] -> before[main] {
    io::print["before ", args::count[], "\n"];
}
func bye[] -> after[main] {
    io::print["after\n"];
}
@unsafe func main[argc: i64, argv: rawptr[cstr]] return[i64] {
    io::print["main ", argc, " ", args::get[1], " ", args::get[2], "\n"];
    return 0;
}
