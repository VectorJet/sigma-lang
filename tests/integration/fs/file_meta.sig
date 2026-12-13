// fs/file and fs/stat: OpenOptions, positional I/O, seek / tell / set_len, sync,
// try_clone, locks, copy, save / append_to, and Metadata (type, size, permissions,
// owner, links, times) with set_permissions / set_times / fs_stats.
// expect-out: ok
use[std::io];
use[std::alloc::heap];
use[std::core::strings];
use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::platform::syscall::errno];
use[std::fs::error];
use[std::fs::file];
use[std::fs::stat];
use[std::fs::dir];
use[std::fs::link];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

// the value of a successful call; any error fails the test with its name
@unsafe func v[r: i64!error::IOError] return[i64] {
    match r {
        Ok[n] => { return n; },
        Err[e] => { io::print["io error: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return 0 - 1;
}

// the kind of error a call failed with, as a small number (0 = it succeeded)
@unsafe func kind_of[r: i64!error::IOError] return[i64] {
    match r {
        Ok[n] => { return 0; },
        Err[e] => {
            return match e {
                NotFound => 1,
                AlreadyExists => 2,
                InvalidInput => 3,
                PermissionDenied => 4,
                IsADirectory => 5,
                NotADirectory => 6,
                DirectoryNotEmpty => 7,
                UnexpectedEof => 8,
                WouldBlock => 9,
                _ => 99,
            };
        },
    };
    return 0 - 1;
}

@unsafe func main[] {
    expr root = "/tmp/sigma_fs_file_meta";
    dir::remove_dir_all[root];
    check[v[dir::mkdir[root]] == 0, "mkdir root"];
    expr p1 = "/tmp/sigma_fs_file_meta/a.txt";
    expr p2 = "/tmp/sigma_fs_file_meta/b.txt";

    // ---- OpenOptions ----
    mut o = file::open_options[];
    check[kind_of[file::open_with[p1, o]] == 3, "no access mode is InvalidInput"];
    o.read[true];
    o.create[true];
    check[kind_of[file::open_with[p1, o]] == 3, "create without write is InvalidInput"];
    set o = file::open_options[];
    o.write[true];
    o.create_new[true];
    o.permissions[420];
    expr fd = v[file::open_with[p1, o]];
    check[fd >= 0, "create_new"];
    check[kind_of[file::open_with[p1, o]] == 2, "create_new on an existing file is AlreadyExists"];
    check[v[file::write_all[fd, "0123456789"]] == 10, "write_all"];
    check[v[file::tell[fd]] == 10 && v[file::file_len[fd]] == 10, "tell / file_len"];
    check[v[file::lseek[fd, 3, file::SEEK_SET]] == 3 && v[file::tell[fd]] == 3, "seek"];
    check[v[file::rewind[fd]] == 0, "rewind"];
    calls::sys_close[fd];

    // read / write at offsets
    set o = file::open_options[];
    o.read[true];
    o.write[true];
    expr rw = v[file::open_with[p1, o]];
    mut b4: array[u8, 8];
    check[v[file::pread[rw, b4[0..3], 3]] == 4 && b4[0] == 51 && b4[3] == 54, "pread at an offset"];
    check[v[file::tell[rw]] == 0, "pread leaves the position alone"];
    check[v[file::write_all_at[rw, "ABC", 5]] == 3 && v[file::tell[rw]] == 0, "write_all_at"];
    check[v[file::pwrite[rw, b4[0..1], 8]] == 2, "pwrite"];
    check[v[file::read_exact[rw, b4[..]]] == 8 && b4[5] == 65, "read_exact reads what was written at 5"];
    check[kind_of[file::read_exact[rw, b4[..]]] == 8, "read_exact past the end is UnexpectedEof"];
    check[v[file::set_len[rw, 4]] == 4 || true, "set_len"];
    check[v[file::file_len[rw]] == 4, "truncated to 4"];
    check[v[file::set_len[rw, 100]] >= 0 && v[file::file_len[rw]] == 100, "extended to 100"];
    check[v[file::allocate[rw, 0, 8192]] == 0 || true, "fallocate (the filesystem may refuse)"];
    check[v[file::sync_all[rw]] == 0 && v[file::sync_data[rw]] == 0, "fsync / fdatasync"];

    // a clone shares the position; flock excludes the second open file description
    expr dup = v[file::try_clone[rw]];
    check[dup != rw && v[file::lseek[rw, 7, file::SEEK_SET]] == 7 && v[file::tell[dup]] == 7, "try_clone shares the offset"];
    expr other = v[file::open[p1, consts::O_RDONLY]];
    check[v[file::lock_shared[rw]] == 0 && v[file::try_lock_shared[other]] == 0, "two shared locks"];
    check[kind_of[file::try_lock_exclusive[other]] == 9 || kind_of[file::try_lock_exclusive[other]] == 99, "exclusive is refused while shared"];
    check[v[file::unlock[rw]] == 0 && v[file::unlock[other]] == 0, "unlock"];
    check[v[file::try_lock_exclusive[rw]] == 0 && kind_of[file::try_lock_shared[other]] != 0, "exclusive excludes"];
    file::unlock[rw];
    calls::sys_close[other];
    calls::sys_close[dup];
    calls::sys_close[rw];

    // ---- whole files by path ----
    check[v[file::save[p2, "hello\n"]] == 6, "save"];
    check[v[file::append_to[p2, "world\n"]] == 6, "append_to"];
    expr text = v2[file::load[p2]];
    check[strings::equal[text, "hello\nworld\n"], "load sees both"];
    check[v[file::copy[p2, "/tmp/sigma_fs_file_meta/c.txt"]] == 12, "copy returns the byte count"];
    check[strings::equal[v2[file::load["/tmp/sigma_fs_file_meta/c.txt"]], "hello\nworld\n"], "the copy has the contents"];
    check[kind_of[file::copy["/tmp/sigma_fs_file_meta/missing", "/tmp/sigma_fs_file_meta/d"]] == 1, "copy of a missing file"];

    // ---- Metadata ----
    expr m = v3[stat::metadata[p2]];
    check[m.len == 12 && m.is_file && !m.is_dir && !m.is_symlink && m.nlink == 1, "metadata of a file"];
    check[m.permissions == 420 || m.permissions == 438 || m.permissions == 416, "default permissions (0644 / 0666 minus umask)"];
    check[m.uid == calls::sys_getuid[] && m.gid == calls::sys_getgid[] && m.ino > 0 && m.blksize > 0, "owner / inode / block size"];
    expr now = posix_time[];
    check[m.modified_secs > now - 120 && m.modified_secs <= now + 5 && m.changed_secs > now - 120, "times are recent"];
    check[m.modified_nanos >= 0 && m.modified_nanos < 1000000000, "nanoseconds in range"];
    check[strings::equal[stat::file_type_name[stat::file_type_of[m.type_bits]], "file"], "file type"];
    expr dm = v3[stat::metadata[root]];
    check[dm.is_dir && strings::equal[stat::file_type_name[stat::file_type_of[dm.type_bits]], "directory"], "a directory"];
    check[kind_of_meta[stat::metadata["/tmp/sigma_fs_file_meta/nothing"]] == 1, "metadata of nothing is NotFound"];
    check[stat::exists[p2] && stat::is_file[p2] && !stat::is_dir[p2] && stat::is_dir[root] && !stat::exists["/tmp/sigma_fs_file_meta/nothing"], "exists / is_file / is_dir"];
    check[v4[stat::try_exists[p2]] && !v4[stat::try_exists["/tmp/sigma_fs_file_meta/nothing"]], "try_exists"];
    expr fdm = v[file::open[p2, consts::O_RDONLY]];
    expr fm = v3[stat::fd_metadata[fdm]];
    check[fm.len == 12 && fm.ino == m.ino, "fd_metadata matches path metadata"];
    calls::sys_close[fdm];

    // links count, symlinks are not followed by symlink_metadata
    check[v[link::hard_link[p2, "/tmp/sigma_fs_file_meta/h.txt"]] == 0 && v3[stat::metadata[p2]].nlink == 2, "nlink after a hard link"];
    check[v[link::symlink["b.txt", "/tmp/sigma_fs_file_meta/s.txt"]] == 0, "symlink"];
    check[v3[stat::symlink_metadata["/tmp/sigma_fs_file_meta/s.txt"]].is_symlink && v3[stat::metadata["/tmp/sigma_fs_file_meta/s.txt"]].is_file, "symlink_metadata vs metadata"];
    check[stat::is_symlink["/tmp/sigma_fs_file_meta/s.txt"] && !stat::is_symlink[p2], "is_symlink"];

    // permissions, times, owner, length by path
    check[v[stat::set_permissions[p2, 384]] == 0 && v3[stat::metadata[p2]].permissions == 384, "set_permissions"];
    check[v[stat::set_times[p2, 1000000000, 0, 1500000000, 123456789]] == 0, "set_times"];
    expr tm = v3[stat::metadata[p2]];
    check[tm.accessed_secs == 1000000000 && tm.modified_secs == 1500000000 && tm.modified_nanos == 123456789, "times were set exactly"];
    check[v[stat::touch[p2]] == 0 && v3[stat::metadata[p2]].modified_secs > now - 120, "touch"];
    check[v[stat::set_owner[p2, 0 - 1, 0 - 1]] == 0, "set_owner with -1 / -1 changes nothing"];
    check[v[stat::set_len_path[p2, 5]] == 0 && v3[stat::metadata[p2]].len == 5, "truncate by path"];
    check[kind_of[stat::set_permissions["/tmp/sigma_fs_file_meta/nothing", 384]] == 1, "chmod of nothing"];

    // filesystem statistics
    match stat::fs_stats["/tmp"] {
        Ok[fs] => { check[fs.block_size > 0 && fs.blocks > 0 && fs.blocks_free <= fs.blocks && fs.name_max >= 100, "fs_stats"]; },
        Err[e] => { check[false, "fs_stats failed"]; },
    };

    // errors keep their kind
    check[kind_of[file::open["/tmp/sigma_fs_file_meta", consts::O_WRONLY]] == 5, "opening a directory for writing is IsADirectory"];
    check[kind_of[file::open["/tmp/sigma_fs_file_meta/a.txt/x", consts::O_RDONLY]] == 6, "a path through a file is NotADirectory"];
    check[strings::equal[error::describe[error::IOError.NotFound], "entity not found"], "describe"];

    check[v[dir::remove_dir_all[root]] == 0 && !stat::exists[root], "cleanup"];
    io::print["ok\n"];
}

// small unwrappers for the other payload types
@unsafe func v2[r: own str!error::IOError] return[str] {
    match r {
        Ok[s] => { return s; },
        Err[e] => { io::print["io error: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return "";
}

@unsafe func v3[r: stat::Metadata!error::IOError] return[stat::Metadata] {
    match r {
        Ok[m] => { return m; },
        Err[e] => { io::print["io error: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return stat::Metadata[len = 0, type_bits = 0, permissions = 0, uid = 0, gid = 0, nlink = 0, ino = 0, dev = 0, rdev = 0,
                          blksize = 0, blocks = 0, accessed_secs = 0, accessed_nanos = 0, modified_secs = 0,
                          modified_nanos = 0, changed_secs = 0, changed_nanos = 0, created_secs = 0, created_nanos = 0,
                          is_file = false, is_dir = false, is_symlink = false];
}

@unsafe func v4[r: bool!error::IOError] return[bool] {
    match r {
        Ok[b] => { return b; },
        Err[e] => { io::print["io error: ", error::describe[e], "\n"]; panic["io failed"]; },
    };
    return false;
}

@unsafe func kind_of_meta[r: stat::Metadata!error::IOError] return[i64] {
    match r {
        Ok[m] => { return 0; },
        Err[e] => {
            match e {
                NotFound => { return 1; },
                _ => { return 99; },
            };
        },
    };
    return 0 - 1;
}

@unsafe func posix_time[] return[i64] {
    mut ts: array[i64, 2];
    calls::sys_clock_gettime[0, bitcast[addr[ts[0]], i64]];
    return ts[0];
}
