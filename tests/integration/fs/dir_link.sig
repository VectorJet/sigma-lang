// fs/dir and fs/link: create_dir_all, directory streams (opendir / readdir /
// rewinddir), walk (nftw), remove_dir_all, getcwd / chdir, symlinks, hard links,
// read_link, canonicalize (realpath), rename and its flags, mkfifo / mknod,
// mkstemp / mkdtemp / tmpfile.
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::alloc::heap];
use[std::core::strings];
use[std::core::bytes];
use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::fs::error];
use[std::fs::file];
use[std::fs::stat];
use[std::fs::dir];
use[std::fs::link];

mut g_seen: i64 = 0;
mut g_dirs: i64 = 0;
mut g_links: i64 = 0;
mut g_maxdepth: i64 = 0;
mut g_deep_path_len: i64 = 0;

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func v[r: i64!error::IOError] return[i64] {
    match r {
        Ok[n] => { return n; },
        Err[e] => { io::print["io error: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return 0 - 1;
}

@unsafe func vs[r: own str!error::IOError] return[str] {
    match r {
        Ok[s] => { return s; },
        Err[e] => { io::print["io error: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return "";
}

// 0 if the call succeeded, else a code for the error kind
@unsafe func kind_of[r: i64!error::IOError] return[i64] {
    match r {
        Ok[n] => { return 0; },
        Err[e] => {
            return match e {
                NotFound => 1,
                AlreadyExists => 2,
                InvalidInput => 3,
                NotADirectory => 6,
                DirectoryNotEmpty => 7,
                _ => 99,
            };
        },
    };
    return 0 - 1;
}

// the walk visitor: counts entries, directories and symlinks, tracks depth, stops at "stopme"
@unsafe func visit[impl: i64, path_at: i64, path_len: i64, kind: i64, depth: i64] return[i64] {
    set g_seen += 1;
    if[kind == consts::DT_DIR] { set g_dirs += 1; };
    if[kind == consts::DT_LNK] { set g_links += 1; };
    if[depth > g_maxdepth] {
        set g_maxdepth = depth;
        set g_deep_path_len = path_len;
    };
    if[path_len >= 6 && bytes::equal[path_at + path_len - 6, bitcast["stopme".data, i64], 6]] {
        return 77;
    };
    return 0;
}

@unsafe func touch_file[path: str] {
    expr fd = v[file::create[path]];
    calls::sys_close[fd];
}

@unsafe func main[] {
    expr root = "/tmp/sigma_fs_dir_link";
    dir::remove_dir_all[root];

    // ---- create_dir_all ----
    check[v[dir::create_dir_all["/tmp/sigma_fs_dir_link/a/b/c"]] == 0, "create_dir_all makes every level"];
    check[v[dir::create_dir_all["/tmp/sigma_fs_dir_link/a/b/c"]] == 0, "and is happy when it all exists"];
    check[v[dir::create_dir_all["/tmp/sigma_fs_dir_link/a/b/c/"]] == 0, "a trailing slash is fine"];
    touch_file["/tmp/sigma_fs_dir_link/a/file"];
    check[kind_of[dir::create_dir_all["/tmp/sigma_fs_dir_link/a/file"]] == 2, "a file in the way is AlreadyExists"];
    check[kind_of[dir::create_dir_all["/tmp/sigma_fs_dir_link/a/file/x"]] == 6, "below a file is NotADirectory"];
    check[kind_of[dir::mkdir["/tmp/sigma_fs_dir_link/a"]] == 2, "mkdir of an existing directory"];
    check[kind_of[dir::mkdir["/tmp/sigma_fs_dir_link/q/r"]] == 1, "mkdir with a missing parent"];

    // ---- a directory stream ----
    touch_file["/tmp/sigma_fs_dir_link/a/b/one"];
    touch_file["/tmp/sigma_fs_dir_link/a/b/two"];
    mut ds = unwrap_stream[dir::open_stream["/tmp/sigma_fs_dir_link/a/b"]];
    mut entries: i64 = 0;
    mut dots: i64 = 0;
    mut regs: i64 = 0;
    mut dirs: i64 = 0;
    mut saw_one = false;
    limit[ds.next[]] {
        set entries += 1;
        if[ds.is_dot[]] { set dots += 1; };
        if[ds.kind[] == consts::DT_REG || ds.kind[] == consts::DT_UNKNOWN] { set regs += 1; };
        if[ds.kind[] == consts::DT_DIR && !ds.is_dot[]] { set dirs += 1; };
        if[ds.name_eq["one"]] { set saw_one = true; check[ds.name_len[] == 3 && ds.ino[] > 0, "entry details"]; };
    };
    check[entries == 5 && dots == 2 && regs >= 2 && dirs == 1 && saw_one && ds.failed == 0, "entries of a directory: . .. one two c"];
    check[!ds.next[], "stays at the end"];
    ds.rewind[];
    mut again: i64 = 0;
    limit[ds.next[]] { set again += 1; };
    check[again == 5, "rewind starts over"];
    ds.close[];
    check[unwrap_bool[dir::is_empty["/tmp/sigma_fs_dir_link/a/b/c"]] && !unwrap_bool[dir::is_empty["/tmp/sigma_fs_dir_link/a/b"]], "is_empty tells them apart"];
    expr names = vs[dir::list["/tmp/sigma_fs_dir_link/a/b"]];
    check[strings::count_byte[names, 10] == 3 && strings::contains[names, "one\n"] && strings::contains[names, "c\n"], "list: one name per line"];
    check[kind_of[dir::remove_dir["/tmp/sigma_fs_dir_link/a/b"]] == 7, "rmdir of a non-empty directory"];

    // ---- walk ----
    check[v[link::symlink["/tmp", "/tmp/sigma_fs_dir_link/a/b/c/uplink"]] == 0, "a symlink to /tmp inside the tree"];
    set g_seen = 0; set g_dirs = 0; set g_links = 0; set g_maxdepth = 0;
    check[v[dir::walk[root, visit, 0]] == 0, "walk completes"];
    check[g_seen == 7 && g_dirs == 3 && g_links == 1 && g_maxdepth == 4, "walk saw a, a/file, a/b, a/b/one, a/b/two, a/b/c, uplink; did not follow the symlink"];
    check[g_deep_path_len == strings::len["/tmp/sigma_fs_dir_link/a/b/c/uplink"], "and gave full paths"];
    touch_file["/tmp/sigma_fs_dir_link/a/b/stopme"];
    set g_seen = 0;
    check[v[dir::walk[root, visit, 0]] == 77 && g_seen > 0, "a non-zero visitor result stops the walk and is returned"];
    check[kind_of[dir::walk["/tmp/sigma_fs_dir_link/nothing", visit, 0]] == 1, "walk of a missing root"];

    // ---- remove_dir_all does not follow symlinks out of the tree ----
    check[v[dir::create_dir_all["/tmp/sigma_fs_dir_link_outside"]] == 0, "an outside directory"];
    touch_file["/tmp/sigma_fs_dir_link_outside/keep"];
    check[v[link::symlink["/tmp/sigma_fs_dir_link_outside", "/tmp/sigma_fs_dir_link/a/out"]] == 0, "symlink to it"];
    check[v[dir::remove_dir_all["/tmp/sigma_fs_dir_link/a"]] == 0 && !stat::exists["/tmp/sigma_fs_dir_link/a"], "remove_dir_all removes the tree"];
    check[stat::exists["/tmp/sigma_fs_dir_link_outside/keep"], "and left what the symlink pointed at"];
    check[kind_of[dir::remove_dir_all["/tmp/sigma_fs_dir_link/a"]] == 1, "removing it again is NotFound"];
    check[v[dir::remove_dir_all["/tmp/sigma_fs_dir_link_outside"]] == 0, "cleanup outside"];

    // ---- links ----
    touch_file["/tmp/sigma_fs_dir_link/f1"];
    check[v[file::save["/tmp/sigma_fs_dir_link/f1", "payload"]] == 7, "write f1"];
    check[v[link::symlink["f1", "/tmp/sigma_fs_dir_link/sym"]] == 0, "symlink (relative target)"];
    check[strings::equal[vs[link::read_link["/tmp/sigma_fs_dir_link/sym"]], "f1"], "read_link gives the target text"];
    check[kind_of_s[link::read_link["/tmp/sigma_fs_dir_link/f1"]] == 3, "read_link of a regular file is InvalidInput"];
    check[strings::equal[vs[file::load["/tmp/sigma_fs_dir_link/sym"]], "payload"], "reading through the symlink"];
    expr canon = vs[link::canonicalize["/tmp/sigma_fs_dir_link/sym"]];
    check[strings::equal[canon, "/tmp/sigma_fs_dir_link/f1"], "canonicalize resolves the symlink"];
    check[strings::equal[vs[link::canonicalize["/tmp/sigma_fs_dir_link/./../sigma_fs_dir_link/f1"]], "/tmp/sigma_fs_dir_link/f1"], "and folds . and .."];
    check[kind_of_s[link::canonicalize["/tmp/sigma_fs_dir_link/nothing"]] == 1, "canonicalize of nothing"];
    check[v[link::hard_link["/tmp/sigma_fs_dir_link/f1", "/tmp/sigma_fs_dir_link/f2"]] == 0 && meta_nlink[stat::symlink_metadata["/tmp/sigma_fs_dir_link/f1"]] == 2, "hard_link"];
    check[kind_of[link::hard_link["/tmp/sigma_fs_dir_link/f1", "/tmp/sigma_fs_dir_link/f2"]] == 2, "hard_link onto an existing name"];

    // ---- rename and its flags ----
    check[v[link::rename["/tmp/sigma_fs_dir_link/f2", "/tmp/sigma_fs_dir_link/f3"]] == 0 && !stat::exists["/tmp/sigma_fs_dir_link/f2"] && stat::exists["/tmp/sigma_fs_dir_link/f3"], "rename"];
    check[kind_of[link::rename_noreplace["/tmp/sigma_fs_dir_link/f3", "/tmp/sigma_fs_dir_link/f1"]] == 2, "rename_noreplace refuses to replace"];
    check[v[link::rename["/tmp/sigma_fs_dir_link/f3", "/tmp/sigma_fs_dir_link/f1"]] == 0, "rename replaces"];
    check[v[file::save["/tmp/sigma_fs_dir_link/x1", "first"]] == 5 && v[file::save["/tmp/sigma_fs_dir_link/x2", "second!"]] == 7, "two files"];
    check[v[link::exchange["/tmp/sigma_fs_dir_link/x1", "/tmp/sigma_fs_dir_link/x2"]] == 0, "exchange"];
    check[strings::equal[vs[file::load["/tmp/sigma_fs_dir_link/x1"]], "second!"] && strings::equal[vs[file::load["/tmp/sigma_fs_dir_link/x2"]], "first"], "swapped atomically"];
    check[kind_of[link::rename["/tmp/sigma_fs_dir_link/none", "/tmp/sigma_fs_dir_link/other"]] == 1, "rename of nothing"];

    // ---- special files ----
    check[v[link::mkfifo["/tmp/sigma_fs_dir_link/fifo", 420]] == 0, "mkfifo"];
    check[strings::equal[stat::file_type_name[stat::file_type_of[meta_type["/tmp/sigma_fs_dir_link/fifo"]]], "fifo"], "it is a fifo"];
    check[v[link::mknod["/tmp/sigma_fs_dir_link/node", consts::S_IFREG | 420, 0]] == 0 && stat::is_file["/tmp/sigma_fs_dir_link/node"], "mknod of a regular file"];

    // ---- temporary names ----
    expr t_name = "/tmp/sigma_fs_dir_link/t-XXXXXX";
    mut tmpl: array[u8, 64];
    bytes::copy[bitcast[addr[tmpl[0]], i64], bitcast[t_name.data, i64], t_name.len as i64 + 1];
    expr tfd = v[link::mkstemp[bitcast[addr[tmpl[0]], i64], t_name.len as i64]];
    check[tfd >= 0 && !bytes::equal[bitcast[addr[tmpl[0]], i64] + t_name.len as i64 - 6, bitcast["XXXXXX".data, i64], 6] && tmpl[t_name.len - 8] == 116, "mkstemp replaced the X's"];
    check[v[file::write_all[tfd, "tmp"]] == 3, "and the file is open read/write"];
    calls::sys_close[tfd];
    expr d_name = "/tmp/sigma_fs_dir_link/d-XXXXXX";
    mut tmpl2: array[u8, 64];
    bytes::copy[bitcast[addr[tmpl2[0]], i64], bitcast[d_name.data, i64], d_name.len as i64 + 1];
    check[v[link::mkdtemp[bitcast[addr[tmpl2[0]], i64], d_name.len as i64]] == 0 && stat::is_dir[view[bitcast[addr[tmpl2[0]], ptr[u8]], d_name.len as i64] as str], "mkdtemp made a directory"];
    mut bad: array[u8, 16];
    bytes::copy[bitcast[addr[bad[0]], i64], bitcast["/tmp/nope\0".data, i64], 10];
    check[kind_of[link::mkdtemp[bitcast[addr[bad[0]], i64], 9]] == 3, "a template without XXXXXX is InvalidInput"];
    match link::tmpfile_in[root] {
        Ok[tf] => {
            check[v[file::write_all[tf, "anon"]] == 4 && v[file::lseek[tf, 0, 0]] == 0, "an unnamed temporary file"];
            calls::sys_close[tf];
        },
        Err[e] => { check[true, "O_TMPFILE is not supported here"]; },
    };

    // ---- the current directory ----
    expr start = vs[dir::current_dir[]];
    check[start.len > 0 && start[0] == 47, "current_dir is absolute"];
    check[v[dir::set_current_dir[root]] == 0, "chdir"];
    check[strings::equal[vs[dir::current_dir[]], "/tmp/sigma_fs_dir_link"], "current_dir after chdir"];
    check[stat::exists["f1"] && !stat::exists["/f1"], "relative paths now start there"];
    check[v[dir::set_current_dir[start]] == 0, "chdir back"];
    check[kind_of[dir::set_current_dir["/tmp/sigma_fs_dir_link/nothing"]] == 1, "chdir to nothing"];

    check[v[dir::remove_dir_all[root]] == 0 && !stat::exists[root], "cleanup"];
    io::print["ok\n"];
}

@unsafe func unwrap_stream[r: dir::dir_stream!error::IOError] return[dir::dir_stream] {
    match r {
        Ok[d] => { return d; },
        Err[e] => { io::print["open_stream failed: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return dir::stream_of_fd[0 - 1];
}

@unsafe func unwrap_bool[r: bool!error::IOError] return[bool] {
    match r {
        Ok[b] => { return b; },
        Err[e] => { io::print["io error: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return false;
}

@unsafe func meta_nlink[r: stat::Metadata!error::IOError] return[i64] {
    match r {
        Ok[m] => { return m.nlink; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

@unsafe func meta_type[path: str] return[i64] {
    match stat::symlink_metadata[path] {
        Ok[m] => { return m.type_bits; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

@unsafe func kind_of_s[r: own str!error::IOError] return[i64] {
    match r {
        Ok[x] => { return 0; },
        Err[e] => {
            return match e {
                NotFound => 1,
                InvalidInput => 3,
                _ => 99,
            };
        },
    };
    return 0 - 1;
}
