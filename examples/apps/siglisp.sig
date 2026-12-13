/*
 * examples/apps/siglisp.sig — Σ-Lisp: a small Lisp, read and evaluated by an
 * interpreter written in Sigma, on the Sigma runtime.
 *
 *     build/sigc examples/apps/siglisp.sig -o build/siglisp && ./build/siglisp
 *
 * It is also registered in build.sig, so `build/sigc --build` builds it for every
 * target into build/sigma/<arch>/siglisp.
 *
 *
 * The interpreter is four imports: siglisp/cells (the object arena and the
 * error set), siglisp/reader (text to forms), siglisp/interp (environments,
 * special forms, builtins) and siglisp/coda (symbolic math and the math
 * types). This driver is the session: it embeds a script at compile time,
 * runs it, walks the error paths, and prints a report.
 */

use[std::io];
use[std::alloc::heap];
use[vector_new from std::collections::vector];
use[std::time];
use[std::thread];
use[std::fs];
use[std::core::option];
use[siglisp::cells];
use[siglisp::reader];
use[siglisp::interp];
use[siglisp::coda];

// ── compile time ────────────────────────────────────────────────────────

// the script is embedded in the binary, not read at run time
const SCRIPT: str      = @embedFile["examples/apps/siglisp/demo.lisp"];
const BROKEN: str      = @embedFile["examples/apps/siglisp/broken.lisp"];
const REPORT_PATH: str = "build/siglisp-report.txt";

// a comptime block (book 21.3): a loop that folds to the fuel tank's size
const FUEL: i64 = @comptime {
    mut n: i64 = 1;
    limit[n < 1000000][n *= 4] {
    };
    return n;
};

// a comptime generator (book 22.1): @ast is spliced at every call site,
// with the parameters replaced by the arguments
@comptime func bar[part: i64, whole: i64] return[expr] {
    return @ast { part * 24 / whole };
}

// what one line of the report measures
store form_stat {
    mut cost_us:    i64;
    mut cells_used: i64;
}

// how the session ended (book 14.1: a variant-only enum)
store[enum] outcome {
    Complete;
    Halted;
}

// ── an interface and the store that implements it (book 17.13) ──────────

interface meter {
    op note[self: meter, n: i64] return[i64];
}

store[meter] cell_meter {
    mut count: i64;
    op note[self: cell_meter, n: i64] return[i64] {
        set self.count += n;
        return self.count;
    }
}

// ── generics (book 16.2) ────────────────────────────────────────────────
// a constraint names the operations a type must provide; primitives
// satisfy it through their operators (add is +, lt is <)

constraint Combines[T] {
    op add[l: T, r: T] return[T];
}

func sum3[T: Combines][a: T, b: T, c: T] return[T] {
    return add[add[a, b], c];
}

func pick[T][xs: slice[T], i: i64, dflt: T] return[T] {
    if[i < 0 || i >= xs.len as i64] {
        return dflt;
    };
    return xs[i];
}

// ── closures (book 13.16) ───────────────────────────────────────────────

func fold_costs[xs: slice[i64], n: i64, f: closure[i64, i64] return[i64], init: i64] return[i64] {
    mut acc    = init;
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set acc = f[acc, xs[i]];
    };
    return acc;
}

// ── the worker's own work: no shared state, only its own locals ─────────

isolated func fib_iter[n: i64] return[i64] {
    mut a: i64 = 0;
    mut b: i64 = 1;
    mut k: i64 = 0;
    limit[k < n][k += 1] {
        expr t = a + b;
        set a  = b;
        set b  = t;
    };
    return a;
}

// ── the report file (book 25.5.4) ───────────────────────────────────────

func save[path: str, body: str] return[i64!fs::IOError] {
    expr fd = fs::open[path, fs::O_WRONLY | fs::O_CREAT | fs::O_TRUNC]?;
    expr n  = fs::write_all[fd, body]?;
    fs::close[fd];
    return Ok[n];
}

// ── small helpers ───────────────────────────────────────────────────────

// read and evaluate every form of a snippet, reporting what comes back
func try_form[text: str] {
    reader::reset[];
    expr forms = reader::read_all[text] catch[0];
    if[forms == 0] {
        io::print["  read   ", cells::last_verdict[], " — ", cells::why[], "\n"];
        return;
    };
    mut cur = forms;
    limit[cells::is_pair[cur]][cur = cells::tail_of[cur]] {
        match interp::eval_top[cells::head_of[cur]] {
            Ok[v] => {
                io::print["  value  "];
                cells::show[v, ""];
                io::print["\n"];
            },
            Err[e] => {
                io::print["  error  ", cells::verdict[e], " — ", cells::why[], "\n"];
            },
        };
    };
}

// a 24-column gauge for the fuel burned
func gauge[used: i64] {
    expr filled = bar[used, FUEL];
    mut k: i64  = 0;
    limit[k < filled][k += 1] {
        io::print["#"];
    };
    limit[k < 24][k += 1] {
        io::print["."];
    };
}

// ── the session ─────────────────────────────────────────────────────────

func main[] return[i64] {
    defer io::print["\nΣ-Lisp: session closed.\n"];
    mut meter = cell_meter[count = 0];

    io::print[
        "Σ-Lisp — a Lisp interpreter written in Sigma, on the Sigma runtime\n",
        "  script  ",
        SCRIPT.len as i64,
        " bytes of Σ-Lisp, embedded at compile time (@embedFile)\n",
        "  banner  assembled at source line ",
        @line[],
        "\n  stat    form_stat is ",
        @typeInfo[form_stat].size,
        " bytes: ",
    ];
    expr fields = @fieldNames[form_stat];
    io::print[fields[0], ", ", fields[1], "\n"];

    // ── boot ──
    io::print["\n── boot ──\n  builtins  "];
    match interp::boot[FUEL] {
        Ok[frame] => { interp::show_prims[]; },
        Err[e] => {
            io::print["boot failed: ", cells::verdict[e], "\n"];
            return 1;
        },
    };
    io::print["\n  fuel      ", FUEL, " units\n"];

    // ── read ──
    reader::reset[];
    mut forms: i64  = 0;
    mut nforms: i64 = 0;
    match reader::read_all[SCRIPT] {
        Ok[fs] => {
            set forms  = fs;
            set nforms = cells::list_len[fs];
        },
        Err[e] => {
            io::print["\n── read ──\n  ", cells::verdict[e], " — ", cells::why[], "\n"];
            return 2;
        },
    };
    io::print[
        "\n── read ──\n  forms     ",
        nforms,
        " top-level, nested ",
        reader::deepest,
        " deep, ",
        cells::names_interned,
        " names interned\n",
    ];

    // ── run ──
    io::print["\n── run ──\n"];
    mut costs: array[i64, 64];
    mut results          = vector_new[i64][heap::default_allocator[]];
    mut worst            = form_stat[cost_us = 0, cells_used = 0];
    mut slowest_at: ?i64 = null;
    mut session: outcome = outcome.Complete;
    mut i: i64           = 0;
    mut cur              = forms;
    expr t_run           = time::nanos[];
    limit[cells::is_pair[cur]][cur = cells::tail_of[cur]] {
        expr cell_before = cells::high_water;
        expr t0          = time::nanos[];
        mut value: i64   = 0;
        match interp::eval_top[cells::head_of[cur]] {
            Ok[v] => { set value = v; },
            Err[e] => {
                io::print["  !! ", cells::verdict[e], " — ", cells::why[], "\n"];
                set session = outcome.Halted;
                break;
            },
        };
        expr cost = time::nanos[] - t0;
        expr grew = cells::high_water - cell_before;
        results.push[value];
        meter.note[grew];
        if[i < 64] {
            set costs[i] = cost;
            set i += 1;
        };
        if[cost > worst.cost_us] {
            set worst.cost_us    = cost;
            set worst.cells_used = grew;
            set slowest_at       = i - 1;
        };
    };
    expr session_nanos = time::nanos[] - t_run;
    expr used          = FUEL - interp::fuel_left[];
    expr evals_main    = interp::evals;
    expr steps_main    = interp::steps;
    expr globals_main  = interp::global_count[];
    io::print["  run       "];
    interp::describe[];
    io::print["\n"];

    // ── the error paths ──
    io::print["\n── errors ──\n"];
    reader::reset[];
    match reader::read_all[BROKEN] {
        Ok[fs] => { io::print["  the broken script parsed?!\n"]; },
        Err[e] => {
            io::print["  read   ", cells::verdict[e], " — ", cells::why[], "\n"];
        },
    };
    try_form["(undefined-name 1 2)"];
    try_form["(/ 1 0)"];
    try_form["(car ())"];
    try_form["(1 2 3)"];
    try_form["(fib 3)"];
    // a fresh, deliberately small tank: the gauge is what stops the recursion
    match interp::boot[400] {
        Ok[frame] => {},
        Err[e] => {},
    };
    try_form["(define loop (lambda (n) (loop (+ n 1)))) (loop 0)"];

    // ── a worker thread, on its own stack, with a captured value ──
    io::print["\n── worker ──\n"];
    expr n = 30;
    expr t = thread::spawn[closure[value[n]][] {
        io::print["  [worker] fib(", n, ") = ", fib_iter[n], "\n"];
    }];
    thread::join[t];

    // ── report ──
    io::print[
        "\n── report ──\n",
        "  forms     ",
        nforms,
        " read, ",
        results.count[],
        " values returned, ",
        globals_main,
        " globals — ",
    ];
    match session {
        Complete => io::print["the session completed\n"],
        Halted => io::print["the session halted early\n"],
    };
    io::print[
        "  cells     ",
        cells::high_water,
        " of ",
        cells::MAX_CELLS,
        " in the arena, ",
        cells::stop,
        " of ",
        cells::STR_CAP,
        " text bytes in ",
        cells::names_interned,
        " interned names\n",
        "  fuel      ",
    ];
    gauge[used];
    io::print[
        " ",
        used,
        " of ",
        FUEL,
        " units burned by ",
        evals_main,
        " evaluations and ",
        steps_main,
        " body steps\n",
        "  timing    ",
        session_nanos / 1000,
        " µs for the whole run, costliest form ",
        worst.cost_us / 1000,
        " µs and ",
        worst.cells_used,
        " cells at index ",
        option::unwrap_or[slowest_at, 0],
        " (",
        option::is_some[slowest_at],
        ")\n",
    ];
    expr total = fold_costs[costs, i, closure[][a: i64, b: i64] return[i64] {
        return a + b;
    }, 0];
    io::print[
        "  closures  fold over ",
        i,
        " form costs = ",
        total / 1000,
        " µs\n",
        "  generics  sum3(1, 2, 3) = ",
        sum3[1, 2, 3],
        ", sum3(0.5, 1.5, 2.0) = ",
        sum3[0.5, 1.5, 2.0],
    ];
    expr primes: array[i64, 5] = [2, 3, 5, 7, 11];
    io::print[
        ", pick[3] of 2, 3, 5, 7, 11 = ",
        pick[i64][primes[:], 3, 0 - 1],
        "\n",
        "  meter     ",
        meter.count,
        " cells allocated by the run, metered through the meter interface\n",
    ];

    // ── the coda ──
    io::print["\n── coda ──\n"];
    coda::calculus[];
    coda::linear_algebra[];

    // ── the report file ──
    match save[REPORT_PATH, "Σ-Lisp session report: script evaluated, all forms returned a value\n"] {
        Ok[written] => {
            io::print["\n  report    wrote ", written, " bytes to ", REPORT_PATH, "\n"];
        },
        Err[e] => {
            io::print["\n  report    could not be written\n"];
        },
    };

    return nforms;
}
