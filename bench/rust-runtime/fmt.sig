/*
 * rustc-perf runtime-benchmarks/fmt: fmt-write-str (5M formatted lines into
 * a preallocated 256 MiB buffer) and fmt-debug-derive (Debug of 1M Person
 * records, Rust's `{persons:?}`). Sigma has no derive, so the Debug output
 * goes through std::fmt::debug's write_struct builder, which is what a
 * derived impl would call.
 */
use[std::io];
use[std::time];
use[std::fmt];
use[std::fmt::debug];
use[std::fmt::error];
use[std::io::writer];
use[std::alloc::heap];
use[std::collections::text];
use[vector_new from std::collections::vector];
use[Buffer from std::fmt::buffer];
use[buffer_new from std::fmt::buffer];
use[buffer_writer_at from std::fmt::buffer];

const RUNS: i64 = 4;
const WARM: i64 = 1;

store Person {
    mut first_name: str;
    mut last_name:  str;
    mut age:        u8;
}

// grow b to at least 256 MiB, then empty it (String::with_capacity)
func presize[b: inout ptr[Buffer], chunk: str] {
    over[i = 0 until 256] {
        b.append[chunk];
    };
    b.clear[];
}

func main[] return[i64!error::FormatError] {
    expr a = heap::default_allocator[];
    mut cb = text::builder_new[a];
    over[i = 0 until 1048576] {
        cb.append["x"];
    };
    expr chunk = cb.to_owned[]?;
    mut people = vector_new[Person][a];
    over[i = 0 until 1000000] {
        expr f = fmt::format_text["Jake {}", [i]]?;
        expr l = fmt::format_text["Novak {}", [i]]?;
        people.push[Person[first_name = f, last_name = l, age = (i % 100) as u8]];
    };
    mut names: array[str, 3] = ["first_name", "last_name", "age"];

    over[it = 0 until RUNS] {
        mut b = buffer_new[a];
        presize[addr[b], chunk];
        expr bp              = addr[b];
        expr iterations: i64 = 5000000;
        expr t0              = time::nanos[];
        over[i = 0 until iterations] {
            bp.format["Iteration {} out of {}: {}", [i, iterations, "foobar"]]?;
        };
        expr ns = time::nanos[] - t0;
        if[it >= WARM] {
            io::print["fmt-write-str ", ns, " ", b.count[], "\n"];
        };
        b.release[];
    };

    over[it = 0 until RUNS] {
        mut b = buffer_new[a];
        presize[addr[b], chunk];
        expr bp = addr[b];
        expr w  = buffer_writer_at[bp];
        expr t0 = time::nanos[];
        w.write_byte[91];
        over[i = 0 until people.count[]] {
            if[i > 0] {
                w.write_str[", "];
            };
            expr p = people.get[i];
            debug::write_struct[w, "Person", names[..], [p.first_name, p.last_name, p.age]]?;
        };
        w.write_byte[93];
        expr ns = time::nanos[] - t0;
        if[it >= WARM] {
            io::print["fmt-debug-derive ", ns, " ", b.count[], "\n"];
        };
        b.release[];
    };
    return Ok[0];
}
