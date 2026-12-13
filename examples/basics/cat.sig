/*
 * examples/basics/cat.sig — a small cat. Concatenates files (or standard input) to
 * standard output.
 *
 *   cat [-nbEs] [--] [FILE ...]        FILE "-" is standard input; none means stdin
 *
 *   -n   number all output lines        -E   show a $ at the end of each line
 *   -b   number non-blank lines (-b wins over -n)
 *   -s   squeeze runs of blank lines into one
 *
 * Exit status 0, or 1 if any file could not be read. Showcases:
 * main[] with std/process/args (book 18.4), fs/file (copy_fd moves the
 * bytes in the kernel when no formatting is asked for), io/buffered + io/format
 * for the numbered path, and the platform errno messages for diagnostics.
 * Everything here is safe code: raw pointers, bitcast and typed raw
 * dereferences stay inside the stdlib's platform and buffering layers.
 */
use[std::io];
use[std::platform::linux::consts];
use[std::platform::syscall::errno];
use[std::io::writer];
use[std::io::buffered];
use[std::io::format];
use[std::fs::file];
use[std::fs::error];
use[std::process::args];

const OUT_BUF: i64 = 65536;

// what to do to each line, and where we are between files (numbering and the
// squeeze state carry across them, as in the real cat)
store plan {
    mut number_all:      bool;
    mut number_nonblank: bool;
    mut ends:            bool;
    mut squeeze:         bool;
    mut line_no:         i64;
    mut at_line_start:   bool;
    mut prev_blank:      bool;
}

func usage[] {
    io::eprint[["usage: cat [-nbEs] [--] [FILE ...]\n"]];
}

// "cat: path: message"
func complain[path: str, err: i64] {
    io::eprint[["cat: ", path, ": ", errno::message[err], "\n"]];
}

// does the plan change the bytes at all?
func is_plain[p: plan] return[bool] {
    return !p.number_all && !p.number_nonblank && !p.ends && !p.squeeze;
}

// the bytes of one chunk through the plan, onto w
func emit_chunk[p: noescape ptr[plan], w: writer::writer, data: slice[u8]] {
    over[i = 0 until data.len] {
        expr c     = data[i];
        expr blank = c == 10;
        if[p.at_line_start && !(p.squeeze && blank && p.prev_blank)] {
            if[p.number_all || (p.number_nonblank && !blank)] {
                set p.line_no += 1;
                format::write_i64_padded[w, p.line_no, 6, 32];
                w.write_byte[9];
            };
            set p.prev_blank    = blank;
            set p.at_line_start = false;
        };
        if[p.at_line_start] {
            continue;
        };
        if[blank] {
            if[p.ends] {
                w.write_byte[36];
            };
            w.write_byte[10];
            set p.at_line_start = true;
        } else {
            w.write_byte[c];
        };
    };
}

// one open descriptor to standard output; 0, or the errno that stopped it
func cat_fd[fd: i64, p: noescape ptr[plan], w: writer::writer] return[i64] {
    if[is_plain[deref[p]]] {
        // straight through; the kernel copies when it can
        match file::copy_fd[fd, 1] {
            Ok[n] => { return 0; },
            Err[e] => { return error::errno_of[e]; },
        };
    };
    mut chunk: array[u8, 65536];
    mut chunk_view: mut slice[u8] = chunk[..];
    limit {
        match file::read[fd, chunk_view] {
            Ok[got] => {
                if[got == 0] {
                    break;
                };
                expr used = got as u64;
                emit_chunk[p, w, chunk_view[0 until used]];
            },
            Err[e] => { return error::errno_of[e]; },
        };
    };
    return 0;
}

// one command-line operand: a path, or "-" for standard input
func cat_operand[operand: str, p: noescape ptr[plan], w: writer::writer] return[bool] {
    if[operand.len == 1 && operand[0] == 45] {
        expr e = cat_fd[0, p, w];
        if[e != 0] {
            complain["standard input", e];
            return false;
        };
        return true;
    };
    match file::open[operand, consts::O_RDONLY] {
        Err[e] => {
            complain[operand, error::errno_of[e]];
            return false;
        },
        Ok[fd] => {
            expr e = cat_fd[fd, p, w];
            file::close[fd];
            if[e != 0] {
                complain[operand, e];
                return false;
            };
            return true;
        },
    };
}

func main[] return[i64] {
    mut pl = plan[
        number_all = false,
        number_nonblank = false,
        ends = false,
        squeeze = false,
        line_no = 0,
        at_line_start = true,
        prev_blank = false,
    ];

    // options first, up to "--" or the first operand
    mut first_operand: i64 = 1;
    mut more_options       = true;
    limit[more_options && first_operand < args::count[]] {
        expr a = args::get[first_operand];
        if[a.len == 2 && a[0] == 45 && a[1] == 45] {
            set first_operand += 1;
            set more_options = false;
        } elif[a.len > 1 && a[0] == 45] {
            over[k = 1 until a.len] {
                if[a[k] == 110] {
                    set pl.number_all = true;
                } elif[a[k] == 98] {
                    set pl.number_nonblank = true;
                } elif[a[k] == 69] {
                    set pl.ends = true;
                } elif[a[k] == 115] {
                    set pl.squeeze = true;
                } else {
                    io::eprint[["cat: invalid option -- '", a[k until (k + 1)], "'\n"]];
                    usage[];
                    return 1;
                };
            };
            set first_operand += 1;
        } else {
            set more_options = false;
        };
    };
    if[pl.number_nonblank] {
        set pl.number_all = false;
    };

    // output goes through a buffer unless the bytes are copied untouched
    mut obuf: array[u8, 65536];
    mut out   = buffered::bufw_new_at[writer::stdout[], addr[obuf[0]], OUT_BUF];
    expr outp = addr[out];
    expr w    = buffered::bufw_writer_of[outp];
    expr plp  = addr[pl];

    mut ok = true;
    if[first_operand >= args::count[]] {
        set ok = cat_operand["-", plp, w];
    } else {
        over[i = first_operand until args::count[]] {
            if[!cat_operand[args::get[i], plp, w]] {
                set ok = false;
            };
        };
    };
    outp.flush[];
    if[ok] {
        return 0;
    };
    return 1;
}
