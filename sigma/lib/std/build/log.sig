/*
 * std/build/log — leveled messages for build programs (libsig build), after
 * nob.h's nob_log with its swappable Nob_Log_Handler.
 *
 *   log::info[["compiling ", file]];      // [INFO] compiling main.sig
 *   log::warn[["no tests in ", dir]];
 *   log::error[["cc failed"]];
 *   log::set_min_level[log::Level.Warn];  // drop Info
 *   log::set_handler[my_handler];         // func[log::Level, str] return[void]
 *
 * A message is the concatenation of its parts. The default handler writes
 * "[INFO] ...", "[WARNING] ..." and "[ERROR] ..." lines to stderr. Messages
 * below the minimum level never reach the handler. The "[CMD] ..." echo of
 * std::process::cmd is a separate switch (cmd::set_echo); quiet[] turns off both.
 */

mode[functional];

use[std::collections::text];
use[std::process::cmd];

store[enum] Level {
    Info;
    Warn;
    Error;
}

func level_rank[l: Level] return[i64] {
    match l {
        Level.Info => { return 0; },
        Level.Warn => { return 1; },
        Level.Error => { return 2; },
    };
    return 0;
}

func level_tag[l: Level] return[str] {
    match l {
        Level.Info => { return "[INFO] "; },
        Level.Warn => { return "[WARNING] "; },
        Level.Error => { return "[ERROR] "; },
    };
    return "";
}

// the default handler: "[LEVEL] message" on stderr
func default_handler[l: Level, msg: str] {
    cmd::write_err[level_tag[l]];
    cmd::write_err[msg];
    cmd::write_err["\n"];
}

// a handler that drops everything (nob_null_log_handler)
func null_handler[l: Level, msg: str] {
}

mut G_min: i64                               = 0;
mut G_handler: func[Level, str] return[void] = default_handler;

func set_handler[h: func[Level, str] return[void]] {
    set G_handler = h;
}

func set_min_level[l: Level] {
    set G_min = level_rank[l];
}

// no messages and no [CMD] echo
func quiet[] {
    set G_handler = null_handler;
    cmd::set_echo[false];
}

func log[l: Level, parts: noescape slice[str]] {
    if[level_rank[l] < G_min] {
        return;
    };
    if[parts.len == 1] {
        G_handler[l, parts[0]];
        return;
    };
    match text::join[parts, ""] {
        Ok[s] => {
            G_handler[l, s];
            text::free[s];
        },
        Err[e] => {
            G_handler[l, "(out of memory formatting a message)"];
        },
    };
}

func info[parts: noescape slice[str]] { log[Level.Info, parts]; }
func warn[parts: noescape slice[str]] { log[Level.Warn, parts]; }
func error[parts: noescape slice[str]] { log[Level.Error, parts]; }
