/*
 * examples/apps/life.sig — a tiny terminal-sized Conway's Game of Life.
 *
 * Run: build/sigc examples/apps/life.sig -o build/life && ./build/life
 *      ./build/life 400                 (number of generations)
 *
 * In a terminal it animates; when piped, it prints a few plain-text frames.
 * The world is deliberately fixed-size and allocation-free. The only
 * low-level work (terminal escape sequences and the monotonic clock) lives
 * behind the standard library's safe interfaces.
 */

use[std::io];
use[std::io::writer];
use[std::io::buffered];
use[std::io::format];
use[std::io::terminal];
use[std::time];
use[std::process::args];
use[std::core::strings];

const WIDTH: i64  = 40;
const HEIGHT: i64 = 18;
const CELLS: i64  = WIDTH * HEIGHT;

// Seed a lively world with a small xorshift generator. Keeping the PRNG here
// makes the example self-contained; it is not intended for cryptography.
func seed[board: mut slice[u8]] {
    mut rng: u64 = (time::nanos[] as u64) | 1;
    over[i = 0 until CELLS] {
        set rng = rng ^^ (rng << 13);
        set rng = rng ^^ (rng >> 7);
        set rng = rng ^^ (rng << 17);
        if[rng % 100 < 27] {
            set board[i] = 1;
        } else {
            set board[i] = 0;
        };
    };
}

// Count the living cells.
func population[board: slice[u8]] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until CELLS] {
        set n += board[i] as i64;
    };
    return n;
}

// Compute one generation. The world has hard edges: cells beyond the frame
// are empty, rather than wrapping around to the opposite side.
func evolve[src: slice[u8], dst: mut slice[u8]] {
    over[y = 0 until HEIGHT] {
        over[x = 0 until WIDTH] {
            expr at             = y * WIDTH + x;
            expr alive          = src[at] != 0;
            mut neighbours: i64 = 0;
            over[dy = -1 until 2] {
                over[dx = -1 until 2] {
                    expr nx = x + dx;
                    expr ny = y + dy;
                    if[(dx != 0 || dy != 0) && nx >= 0 && nx < WIDTH && ny >= 0 && ny < HEIGHT] {
                        set neighbours += src[ny * WIDTH + nx] as i64;
                    };
                };
            };
            if[neighbours == 3 || (alive && neighbours == 2)] {
                set dst[at] = 1;
            } else {
                set dst[at] = 0;
            };
        };
    };
}

// Draw one frame through a buffered writer. ANSI is only used when stdout
// really is a terminal, so redirecting the program never captures escape junk.
func draw[w: writer::writer, board: slice[u8], generation: i64, live: i64, ansi: bool] {
    if[ansi] {
        terminal::clear_screen[w];
        terminal::sgr[w, 1];
    };
    w.write_str["SIGMA // LIFE\n"];
    w.write_str["generation "];
    format::write_i64[w, generation];
    w.write_str["   population "];
    format::write_i64[w, live];
    w.write_str["\n+----------------------------------------+\n"];
    if[ansi] {
        terminal::sgr[w, 30 + terminal::GREEN];
    };
    over[y = 0 until HEIGHT] {
        w.write_str["|"];
        over[x = 0 until WIDTH] {
            if[board[y * WIDTH + x] != 0] {
                w.write_byte[35];
            } else {
                w.write_byte[32];
            };
        };
        w.write_str["|\n"];
    };
    if[ansi] {
        terminal::sgr[w, 0];
    };
    w.write_str["+----------------------------------------+\n"];
    if[ansi] {
        w.write_str["Ctrl-C to stop\n"];
    } else {
        w.write_str["\n"];
    };
}

func main[] return[i64] {
    expr animate    = terminal::is_tty[1];
    mut frames: i64 = 4;
    if[animate] {
        set frames = 140;
    };

    // An optional frame count is handy for screenshots, benchmarks and pipes.
    if[args::count[] > 1] {
        match strings::parse_i64[args::get[1]] {
            Ok[n] => {
                if[n < 1 || n > 10000] {
                    io::print["usage: life [frames: 1..10000]\n"];
                    return 2;
                };
                set frames = n;
            },
            Err[e] => {
                io::print["usage: life [frames: 1..10000]\n"];
                return 2;
            },
        };
    };

    mut current: array[u8, CELLS];
    mut next: array[u8, CELLS];
    mut current_view: mut slice[u8] = current[..];
    mut next_view: mut slice[u8]    = next[..];
    seed[current_view];

    mut output_buffer: array[u8, 4096];
    mut output      = buffered::bufw_new_at[writer::stdout[], addr[output_buffer[0]], 4096];
    expr output_ptr = addr[output];
    expr out        = buffered::bufw_writer_of[output_ptr];

    over[generation = 0 until frames] {
        draw[out, current_view, generation, population[current_view], animate];
        output_ptr.flush[];
        if[animate] {
            time::sleep[90];
        };
        evolve[current_view, next_view];
        over[i = 0 until CELLS] {
            set current_view[i] = next_view[i];
        };
    };
    return 0;
}
