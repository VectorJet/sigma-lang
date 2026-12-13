# process

Process startup views and child processes.

- `args`: `argc` / `argv` as allocation-free string views.
- `env`: the read-only environment block (`block_addr` is the envp children inherit).
- `cmd`: `Cmd` builds and runs one command (nob.h's `Nob_Cmd`, Rust's `Command`).
  It handles fork/exec with a PATH search, stdin/stdout/stderr redirects to files,
  and a `[CMD] ...` echo to stderr (`cmd::set_echo`). `run` succeeds only on exit 0,
  `status` returns the exit code (also kept as `c.exit_code[]`), `output` returns
  stdout in memory, and `spawn` with `wait`/`wait_code` runs it
  asynchronously. A failure to start is reported by the parent as `NotFound` /
  `PermissionDenied`, not as exit code 127.
- `proc`: `Procs` runs commands in parallel with a slot limit (0 = `nprocs[]`).
  `wait_all` succeeds only when every child exited 0 (nob's `.async` and `.max_procs`).
- `chain`: `Chain` builds pipelines (`a | b | c`) without a shell. Every stage must
  exit 0 (pipefail), and the chain can read its input from a file and write its
  output to one.
- `pty`: pseudo-terminals (`/dev/ptmx`). `pty::open` gives the master; `resize`,
  `send` and `pump` (wait up to ms for output, append it to a builder) drive it.
  `c.terminal[p.slave_path[]]` runs a `Cmd` on the slave as its controlling
  terminal, so the program gets SIGWINCH on a resize.

Not yet implemented: signals sent to children, a
modified environment for the child, setting its working directory, and anything
on targets without Linux processes (arm32/GBA).

Tests: `tests/integration/libsig-unit/process_test.sig`.
