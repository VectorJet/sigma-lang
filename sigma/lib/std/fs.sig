/*
 * std/fs — the filesystem (book 25.5.4). The implementation is in fs/:
 *
 *   fs/error    IOError (Rust's ErrorKind set mapped from errno) and describe
 *   fs/file     open / OpenOptions / create_new, read, write, write_all, pread / pwrite,
 *               seek, tell, set_len, sync, try_clone, flock, fallocate, copy, save, load
 *   fs/stat     Metadata (statx), FileType, set_permissions / set_owner / set_times,
 *               exists, fs_stats (statfs)
 *   fs/dir      mkdir, create_dir_all, remove_dir_all, dir_stream (opendir / readdir),
 *               read_dir, walk (nftw), current_dir / set_current_dir
 *   fs/link     symlink, hard_link, read_link, canonicalize (realpath), rename and its
 *               flags, mkfifo, mknod, mkstemp / mkdtemp / tmpfile
 *   fs/path     basename / dirname, file_name, extension, stem, parent, join, normalize,
 *               components, fnmatch
 *   fs/stream   musl's stdio FILE: fopen / fread / fgets / getline / fseek / setvbuf,
 *               fmemopen, open_memstream, tmpfile, and as a reader / writer
 *
 * This module re-exports the long-standing names (the first version's open,
 * create, read, write, write_all, lseek, read_all, load, open_dir, read_dir, mkdir,
 * rmdir, remove, stat, FileInfo, IOError and the O_ flags) so `use[std::fs]` and
 * `fs::open[...]` keep working. Everything newer is reached by its module:
 * use[std::fs::stat], use[std::fs::stream], ... Built on std/platform/syscall.
 */

mode[functional];

export use[IOError, io_error from std::fs::error];
export use[close, cpath, create, load, lseek, open, read, read_all, write, write_all from std::fs::file];
export use[mkdir, open_dir, read_dir, remove, rmdir from std::fs::dir];
export use[FileInfo, stat from std::fs::stat];
export use[O_APPEND, O_CREAT, O_RDONLY, O_RDWR, O_TRUNC, O_WRONLY from std::platform::linux::consts];
