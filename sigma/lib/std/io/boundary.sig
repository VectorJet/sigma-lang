/*
 * std/io/boundary — task entries as error boundaries (book 23.8), the task
 * counterpart of thread::spawn_result. A unit launched with async_result
 * returns i64!E; an Ok is the future's value, an Err cannot be propagated
 * any further, so std::zork reports it and the program exits with status 1.
 *
 *   use[std::io::boundary];
 *   expr fu = boundary::async_result[E][rt, closure[][] return[i64!E] { ... }];
 *   expr v = io::await[i64][rt, fu];
 *
 * (A unit whose caller wants the error back is just io::async[i64!E]: the
 * awaiter receives the Err.) This is not re-exported by the std::io hub:
 * std::zork imports std::io, so the hub cannot import std::zork.
 */

mode[functional];

use[std::io];
use[std::zork];

// run f as a unit of rt; an Err it returns is reported as a boundary
func async_result[E][rt: noescape io::runtime, f: isolated closure[] return[i64!E]] return[io::future[i64]] {
    return io::async[i64][rt, closure[move[f]][] return[i64] {
        return f[] catch[e] {
            zork::fail[e];
            0
        };
    }];
}
