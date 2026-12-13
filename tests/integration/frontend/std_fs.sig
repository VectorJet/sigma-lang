// std/fs (book 25.5.4): create, write, stat, load, directories, remove,
// and an errno becoming IOError.NotFound.
// expect-out: wrote 12 size 12 dir true
// expect-out: hello, file
// expect-out: entries 2 notfound
use[std::io];
use[std::fs];
func count_lines[s: str] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until s.len] {
        if[s[i] == 10] {
            set n += 1;
        };
    };
    return n;
}
func run[] return[i64!fs::IOError] {
    expr dir = "/tmp/sigma-std-fs-test";
    fs::mkdir[dir] catch[e] { 0 };
    expr path = "/tmp/sigma-std-fs-test/a.txt";
    expr fd = fs::create[path]?;
    expr w = fs::write_all[fd, "hello, file\n"]?;
    fs::close[fd];
    io::print["wrote ", w];
    expr info = fs::stat[path]?;
    io::print[" size ", info.file_size];
    expr dinfo = fs::stat[dir]?;
    io::print[" dir ", dinfo.is_dir, "\n"];
    expr text = fs::load[path]?;
    io::print[text];
    expr fd2 = fs::create["/tmp/sigma-std-fs-test/b.txt"]?;
    fs::close[fd2];
    expr dfd = fs::open_dir[dir]?;
    expr names = fs::read_dir[dfd]?;
    fs::close[dfd];
    io::print["entries ", count_lines[names]];
    fs::remove[path]?;
    fs::remove["/tmp/sigma-std-fs-test/b.txt"]?;
    fs::rmdir[dir]?;
    match fs::open["/tmp/sigma-no-such-file", fs::O_RDONLY] {
        Ok[f] => io::print[" opened?"],
        Err[e] => match e {
            NotFound => io::print[" notfound"],
            _ => io::print[" other"],
        },
    };
    io::print["\n"];
    return Ok[0];
}
func main[] return[i64] {
    match run[] {
        Ok[v] => return 0,
        Err[e] => return 1,
    };
}
