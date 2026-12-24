# Processes

`std::process` provides access to program arguments and the environment and executes other
programs.

## Arguments and environment

| Function | Semantics |
|---|---|
| `args::count[]` | the number of arguments, including the program name |
| `args::get[i]` | argument `i`, or `""`; argument 0 is the program name |
| `args::has["--verbose"]` | whether the argument is present |
| `env::get["HOME"]` | the value of a variable, or `""` |
| `env::has["HOME"]` | whether the variable is defined |

```sigma run title="Arguments and environment"
use[std::io];
use[std::process::args];
use[std::process::env];

func main[] {
    io::print[args::count[], " ", args::get[1].len, " ", env::has["NO_SUCH_VARIABLE"], "\n"];
}
```

```text expect=0
1 0 false
```

## Execution of a program

A `Cmd` holds a program name and its arguments. No shell is involved, and arguments are
passed without interpretation.

```sigma run title="Output and exit status"
use[std::io];
use[std::process::cmd];
use[std::collections::text];

func main[] return[i64!_] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    defer c.deinit[];

    c.args_from[["echo", "two words"]];
    expr out = c.output[]?;
    io::print[out[..]];
    text::free[out];

    c.args_from[["sh", "-c", "exit 3"]];
    io::print["status ", c.status[]?, "\n"];
    return Ok[0];
}
```

```text expect=0
two words
status 3
```

| Operation | Waits | Result |
|---|---|---|
| `run[]?` | yes | an error if the exit status is not 0 |
| `status[]?` | yes | the exit status |
| `output[]?` | yes | standard output as an `own str` |
| `spawn[]?` | no | the process identifier, for `cmd::wait[pid]?` |

- Each command is written to standard error with the prefix `[CMD]`.
  `cmd::set_echo[false]` disables this output.
- `stdin[path]`, `stdout[path]`, and `stderr[path]` redirect the streams to files. `cwd[dir]`
  sets the working directory.
- `run` and `status` clear the arguments, so a `Cmd` can be reused.
- Arguments are stored as views and must remain valid until the command is executed.
- A program that cannot be started results in an error such as `NotFound` or
  `PermissionDenied`.

## Pipelines

```sigma run title="A pipeline"
use[std::process::cmd];
use[std::process::chain];

func main[] return[i64!_] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    defer c.deinit[];
    mut pipe = chain::begin[];
    defer pipe.deinit[];
    c.args_from[["printf", "b\na\nb\n"]];
    pipe.cmd[c]?;
    c.args_from[["sort", "-u"]];
    pipe.cmd[c]?;
    pipe.end[]?;
    return Ok[0];
}
```

```text expect=0
a
b
```

`end[]` waits for all programs and returns an error if one of them failed. `end_to[path]`
writes the output to a file.

## Parallel execution

`proc::procs_new[n]` executes up to `n` programs at a time. The value 0 selects the number of
processors. `ps.run[c]?` starts a program and waits only if the limit is reached.
`ps.wait_all[]?` waits for the remaining programs and reports a failure.

`std::process::pty` executes a program in a pseudoterminal.
