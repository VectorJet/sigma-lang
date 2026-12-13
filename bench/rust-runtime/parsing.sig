/*
 * rustc-perf runtime-benchmarks/parsing (nom-json): parse 100 copies of the
 * GitHub events JSON joined into one array. Rust parses with a nom-based
 * JSON parser into an enum tree; this uses std::encoding::json into a
 * document tree.
 *   parsing <github-events.json>
 */
use[std::io];
use[std::time];
use[std::script];
use[std::fs::file];
use[std::alloc::heap];
use[std::collections::text];
use[std::encoding::json];
use[std::encoding::document];

const RUNS: i64 = 4;
const WARM: i64 = 1;

func load[path: str] return[str] {
    match file::open[path, 0] {
        Ok[fd] => {
            match file::read_all[fd] {
                Ok[s] => { return s; },
                Err[e] => { panic["read failed"]; },
            };
        },
        Err[e] => { panic["open failed"]; },
    };
    return "";
}

func main[] return[i64!heap::AllocError] {
    expr a   = heap::default_allocator[];
    expr one = load[script::arg[0]];
    mut b    = text::builder_new[a];
    b.append["["]?;
    over[i = 0 until 100] {
        if[i > 0] {
            b.append[","]?;
        };
        b.append[one]?;
    };
    b.append["]"]?;
    expr src = b.to_owned[]?;
    over[it = 0 until RUNS] {
        mut d   = document::document_new[a];
        expr t0 = time::nanos[];
        match json::parse[d, src] {
            Ok[root] => {
                expr ns = time::nanos[] - t0;
                if[it >= WARM] {
                    io::print["nom-json ", ns, " ", d.count_nodes[], "\n"];
                };
            },
            Err[e] => { panic["parse failed"]; },
        };
        d.deinit[];
    };
    return Ok[0];
}
