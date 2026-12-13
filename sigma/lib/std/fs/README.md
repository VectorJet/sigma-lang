# fs

`std::fs` is a hub for the long-standing names; the implementation is here, modelled on
Rust's `std::fs` and musl's stdio / unistd. Built on std/platform/syscall.

| Module | What |
|---|---|
| `error` | `IOError` (Rust's ErrorKind set, mapped from errno), `io_error[errno]`, `describe` |
| `file` | `open` / `OpenOptions` / `open_with` / `create_new`, `read` / `write` / `write_all`, `pread` / `pwrite` / `read_exact` / `write_all_at`, `lseek` / `tell` / `rewind` / `file_len` / `set_len`, `allocate`, `advise`, `sync_all` / `sync_data` / `sync_fs`, `try_clone`, `lock_*` (flock), `copy` / `copy_fd` / `copy_range`, `save` / `append_to` / `load` / `read_all` |
| `stat` | `Metadata` (statx: type, size, permissions, owner, links, atime / mtime / ctime / birth), `metadata` / `symlink_metadata` / `fd_metadata`, `exists` / `is_file` / `is_dir` / `try_exists`, `set_permissions` / `set_owner` / `set_times` / `touch` / `set_len_path`, `fs_stats` (statfs) |
| `dir` | `mkdir` / `create_dir_all` / `rmdir` / `remove_dir_all` / `remove`, `dir_stream` (opendir / readdir / rewinddir), `read_dir` / `list` / `is_empty`, `walk` (nftw), `current_dir` / `set_current_dir` |
| `link` | `symlink`, `hard_link`, `read_link`, `canonicalize` (realpath), `rename` / `rename_noreplace` / `exchange`, `mkfifo` / `mknod`, `mkstemp` / `mkdtemp` / `tmpfile_in` |
| `path` | `basename` / `dirname`, `file_name` / `extension` / `stem` / `parent`, `join`, `normalize`, `component`, `fnmatch` |
| `stream` | musl's stdio `FILE`: `fopen` / `fdopen` / `freopen` / `tmpfile`, `fread` / `fwrite` / `fgetc` / `ungetc` / `fputc` / `fgets` / `fputs` / `getline` / `getdelim`, `fseek` / `ftell` / `rewind` / `fgetpos` / `fsetpos`, `fflush` / `setvbuf`, `feof` / `ferror` / `clearerr`, `fmemopen` / `open_memstream`, `as_reader` / `as_writer` |
