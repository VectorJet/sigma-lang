/*
 * std/io/endpoint — a descriptor used through a concurrency runtime, as a
 * reader and a writer (libsig io). Everything built on reader / writer
 * (buffered, format, print helpers) then does its I/O through the runtime:
 * on io::tasks a read that would block suspends only the calling task.
 *
 *   mut ep = io::endpoint_new[addr[rt], fd];
 *   expr w = io::endpoint_writer[addr[ep]];
 *   w.write_all[...];
 *
 * The endpoint must not move while its reader / writer is in use (their
 * context is its address), and the runtime must outlive it.
 */

mode[functional];

use[std::io::concurrency];
use[std::io::reader];
use[std::io::writer];

store endpoint {
    private rt_self:  i64; // the runtime interface value's two words
    private rt_table: i64;
    private fd:       i64;
}

// the descriptor fd used through rt
isolated func endpoint_new[rt: noescape concurrency::runtime, fd: i64] return[endpoint] {
    @unsafe {
        expr w = bitcast[addr[rt], ptr[array[i64, 2]]];
        return endpoint[rt_self = deref[w][0], rt_table = deref[w][1], fd = fd];
    };
}

// unsafe: e must be the address of a live endpoint whose runtime is live
private isolated @unsafe func runtime_of[e: i64] return[concurrency::runtime] {
    mut words: array[i64, 2];
    set words[0] = bitcast[e, ptr[endpoint]].rt_self;
    set words[1] = bitcast[e, ptr[endpoint]].rt_table;
    return deref[bitcast[addr[words[0]], ptr[concurrency::runtime]]];
}

private isolated @unsafe func endpoint_read[impl: i64, buf: i64, len: i64] return[i64] {
    expr rt = runtime_of[impl];
    return rt.read[bitcast[impl, ptr[endpoint]].fd, buf, len];
}

private isolated @unsafe func endpoint_write[impl: i64, buf: i64, len: i64] return[i64] {
    expr rt = runtime_of[impl];
    return rt.write[bitcast[impl, ptr[endpoint]].fd, buf, len];
}

// the reader of the endpoint at address e
func endpoint_reader[e: noescape ptr[endpoint]] return[reader::reader] {
    @unsafe {
        return reader::reader_new[bitcast[e, i64], endpoint_read];
    };
}

// the writer of the endpoint at address e
func endpoint_writer[e: noescape ptr[endpoint]] return[writer::writer] {
    @unsafe {
        return writer::writer_new[bitcast[e, i64], endpoint_write];
    };
}
