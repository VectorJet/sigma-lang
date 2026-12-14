/*
 * examples/apps/brainfuck.sig — a small, safe Brainfuck interpreter.
 *
 * Run: ./build/brainfuck program.bf
 * The program is loaded from a file; ',' reads one byte from stdin and '.'
 * writes one byte to stdout. EOF stores zero, so ,[.,] echoes stdin to EOF:
 *     printf ',[.,]' > echo.bf
 *     ./build/brainfuck echo.bf    (type text, then press Ctrl+D)
 * or: printf 'hello' | ./build/brainfuck echo.bf
 * The 30,000-cell tape wraps byte values but not the data pointer. Bracket
 * scans detect malformed programs instead of wandering out of bounds.
 */

use[std::io];
use[std::io::writer];
use[std::io::reader];
use[std::fs::file];
use[std::fs::error];
use[std::process::args];
use[std::collections::text];

const TAPE_SIZE: i64 = 30000;

func scan_forward[program: str, ip: i64] return[i64] {
    mut depth: i64 = 1;
    mut i          = ip + 1;
    limit[i < (program.len as i64) && depth > 0][i += 1] {
        if[program[i] == 91] {
            set depth += 1;
        } elif[program[i] == 93] {
            set depth -= 1;
        };
    };
    if[depth != 0] {
        return 0 - 1;
    };
    return i;
}

func scan_backward[program: str, ip: i64] return[i64] {
    mut depth: i64 = 1;
    mut i          = ip - 1;
    limit[i >= 0 && depth > 0][i -= 1] {
        if[program[i] == 93] {
            set depth += 1;
        } elif[program[i] == 91] {
            set depth -= 1;
        };
    };
    if[depth != 0] {
        return 0 - 1;
    };
    return i + 2;
}

// Validate the complete source before executing it. Without this pass an
// unmatched '[' could go unnoticed when the current cell happened to be
// non-zero and execution simply fell off the end of the program.
func brackets_match[program: str] return[bool] {
    mut depth: i64 = 0;
    over[i = 0 until program.len] {
        if[program[i] == 91] {
            set depth += 1;
        } elif[program[i] == 93] {
            if[depth == 0] {
                return false;
            };
            set depth -= 1;
        };
    };
    return depth == 0;
}

func run[program: str] return[i64] {
    if[!brackets_match[program]] {
        io::eprint[["brainfuck: unmatched loop bracket\n"]];
        return 2;
    };
    mut tape: array[u8, TAPE_SIZE];
    mut dp: i64 = 0;
    mut ip: i64 = 0;
    expr output = writer::stdout[];
    expr input  = reader::stdin[];

    limit[ip < (program.len as i64)] {
        expr instruction = program[ip];
        if[instruction == 62] {
            if[dp + 1 >= TAPE_SIZE] {
                io::eprint[["brainfuck: data pointer moved past tape\n"]];
                return 1;
            };
            set dp += 1;
            set ip += 1;
        } elif[instruction == 60] {
            if[dp == 0] {
                io::eprint[["brainfuck: data pointer moved before tape\n"]];
                return 1;
            };
            set dp -= 1;
            set ip += 1;
        } elif[instruction == 43] {
            set tape[dp] = ((tape[dp] as i64 + 1) & 255) as u8;
            set ip += 1;
        } elif[instruction == 45] {
            set tape[dp] = ((tape[dp] as i64 + 255) & 255) as u8;
            set ip += 1;
        } elif[instruction == 46] {
            match output.write_byte[tape[dp]] {
                Ok[n] => {},
                Err[e] => { io::eprint[["brainfuck: output error\n"]]; return 1; },
            };
            set ip += 1;
        } elif[instruction == 44] {
            mut one: array[u8, 1];
            mut address: i64 = 0;
            @unsafe {
                set address = bitcast[addr[one[0]], i64];
            };
            match input.read_some[address, 1] {
                Ok[n] => {
                    if[n == 0] {
                        set tape[dp] = 0;
                    } else {
                        set tape[dp] = one[0];
                    };
                },
                Err[e] => { io::eprint[["brainfuck: input error\n"]]; return 1; },
            };
            set ip += 1;
        } elif[instruction == 91] {
            if[tape[dp] == 0] {
                expr next_ip = scan_forward[program, ip];
                if[next_ip < 0] {
                    io::eprint[["brainfuck: unmatched '['\n"]];
                    return 2;
                };
                set ip = next_ip;
            } else {
                set ip += 1;
            };
        } elif[instruction == 93] {
            if[tape[dp] != 0] {
                expr next_ip = scan_backward[program, ip];
                if[next_ip < 0] {
                    io::eprint[["brainfuck: unmatched ']'\n"]];
                    return 2;
                };
                set ip = next_ip;
            } else {
                set ip += 1;
            };
        } else {
            // Brainfuck ignores every byte outside its eight instructions.
            set ip += 1;
        };
    };
    return 0;
}

func main[] return[i64] {
    if[args::count[] < 2] {
        io::print["usage: brainfuck PROGRAM.bf\n"];
        return 2;
    };
    match file::load[args::get[1]] {
        Ok[program] => {
            expr status = run[program];
            text::free[program];
            return status;
        },
        Err[e] => {
            io::eprint[["brainfuck: cannot read program: ", error::describe[e], "\n"]];
            return 1;
        },
    };
}
