// The typed File handle: owned, closed by consuming it (book 5.10).
// expect-out: ok
use[std::io];
use[std::fs::file];
use[std::fs::dir];
use[std::fs::stat];
use[std::fs::error];
use[std::platform::linux::consts];

func body[] return[i64!error::IOError] {
    expr path = "file_handle_tmp.txt";
    expr f = file::open_file[path, consts::O_RDWR | consts::O_CREAT | consts::O_TRUNC]?;
    f.write_all["hello"]?;
    f.seek[0, 0]?;
    mut b: array[u8, 8];
    expr n = f.read[b[..]]?;
    f.close[];
    expr g = file::open_file[path, 0]?;
    expr text = g.read_all[]?;
    if[text != "hello" || f_len_ok[g] == false] {
        return Err[error::IOError.Other];
    };
    expr h = g.try_clone[]?;
    mut two: array[u8, 2];
    h.pread[two[..], 1]?;
    h.lock_exclusive[]?;
    h.unlock[]?;
    expr md = stat::file_metadata[h]?;
    if[two[0] != 101 || two[1] != 108] {
        return Err[error::IOError.Other];
    };
    h.close[];
    g.close[];
    dir::remove[path]?;
    return Ok[n];
}

func f_len_ok[g: file::File] return[bool] {
    match g.len[] {
        Ok[n] => { return n == 5; },
        Err[e] => { return false; },
    };
}

func main[] {
    match body[] {
        Ok[v] => { io::print["ok\n"]; },
        Err[e] => { io::print["failed\n"]; },
    };
}
