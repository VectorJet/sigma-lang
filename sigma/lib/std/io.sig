/*
 * std/io — I/O (book 25.5.2). The implementation is in io/:
 *
 *   io/fd        write, read: the raw write(2) / read(2) of the target; STDIN/OUT/ERR_FILENO
 *   io/stdio     eprint (slice[any]), readln
 *   io/print     println (a slice of `any`) and the element printers
 *   io/reader    the reader interface; fd, stdin and memory sources
 *   io/writer    the writer interface; fd, stdout/stderr, memory and null sinks
 *   io/buffered  bufw / bufr over any writer / reader; buf_writer / buf_reader on a descriptor
 *   io/format    numbers, hex, chars, padding, floats on a writer
 *   io/terminal  tty queries, raw mode, descriptor waits, ANSI, key decoding
 *   io/hold      hold descriptors 1 and 2 while a full-screen view is up
 *   io/concurrency  the runtime interface; future, async, concurrent, await,
 *                cancel (after Zig 0.16's Io: concurrency through a value)
 *   io/threaded  a runtime of native threads, one per launched unit
 *   io/tasks     a runtime of stackful tasks on one thread
 *   io/endpoint  a descriptor through a runtime, as a reader and a writer
 *   io/pool      a runtime of stackful tasks on several worker threads
 *   io/cancel    cancellation tokens; cancelable[rt, tok] makes any runtime honour one
 *   io/group     launch many units, wait for or cancel them all
 *   io/sync      mutex, condition, semaphore, channel that suspend units, not threads
 *
 * This module re-exports the long-standing names so `use[std::io]` and
 * `io::println[...]`, `io::write[...]`, `io::readln[...]` keep working.
 *
 * io::out, io::print, io::in and io::scan are lowered by the compiler per
 * argument type for now (sigma/compiler io_builtin, runtime/sigma_rt.sigil);
 * they are not defined anywhere in the library. io::print[a, b, ...] writes
 * each argument with io::out, in order; io::scan[x, y, ...] reads each with io::in.
 * The compiler recognises this module by its println / readln exports.
 */

mode[functional];

export use[STDERR_FILENO, STDIN_FILENO, STDOUT_FILENO, read, write from std::io::fd];
export use[eprint, readln from std::io::stdio];
export use[println from std::io::print];
export use[buf_reader, buf_writer from std::io::buffered];
export use[
    ConcurrencyError,
    WaitError,
    async,
    await,
    await_for,
    cancel,
    cancel_requested,
    concurrent,
    future,
    handle,
    handle_of,
    is_done,
    now_ns,
    read_on,
    runtime,
    sleep_on,
    write_on,
    from std::io::concurrency
];
export use[group, group_async, group_concurrent, group_new from std::io::group];
export use[
    ChannelError,
    channel,
    channel_new,
    condition,
    condition_new,
    mutex,
    mutex_new,
    semaphore,
    semaphore_new,
    from std::io::sync
];
export use[CancelToken, Cancelable, cancel_token_new, cancelable from std::io::cancel];
export use[threaded, threaded_new from std::io::threaded];
export use[async_local, tasks, tasks_new, tasks_seeded from std::io::tasks];
export use[endpoint, endpoint_new, endpoint_reader, endpoint_writer from std::io::endpoint];
export use[pool, pool_new from std::io::pool];
