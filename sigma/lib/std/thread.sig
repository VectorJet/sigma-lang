/*
 * std/thread — threads (book 5.13, 25.5.8). spawn and join are std/sync/thread;
 * the OS side is std/platform/concurrency/interface; mutexes and condition
 * variables are std/sync/mutex. This module re-exports spawn and join so
 * `use[std::thread]` and `thread::spawn[...]` keep working.
 */

mode[functional];

export use[ThreadError, available, join, spawn, started, try_spawn from std::sync::thread];

use[std::sync::thread as sthread];
use[std::zork];

// run f on a new thread; an Err that f returns is a program boundary
// (book 23.8): std::zork reports it and the program exits with status 1
func spawn_result[E][f: isolated closure[] return[i64!E]] return[sthread::thread] {
    return sthread::spawn[closure[move[f]][] {
        f[] catch[e] {
            zork::fail[e];
            0
        };
    }];
}
