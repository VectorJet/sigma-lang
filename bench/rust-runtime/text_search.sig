/*
 * rustc-perf runtime-benchmarks/text-search: count matches of two regexes
 * over the Sherlock Holmes corpus (data/sherlock.txt.gz, gunzipped by the
 * runner; Rust decompresses it before timing too). Rust uses the regex
 * crate (DFA/Pike VM); this uses std::text::regex (backtracking).
 *   text_search <sherlock.txt>
 */
use[std::io];
use[std::time];
use[std::script];
use[std::fs::file];
use[std::text::regex];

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

func count[re: regex::regex, s: str] return[i64] {
    mut m      = regex::captures_new[];
    mut n: i64 = 0;
    mut at     = 0;
    limit[re.search[s, at, m]] {
        set n += 1;
        set at = m.next[];
    };
    m.deinit[];
    return n;
}

func bench[name: str, re: regex::regex, s: str] {
    over[it = 0 until RUNS] {
        expr t0 = time::nanos[];
        expr n  = count[re, s];
        expr ns = time::nanos[] - t0;
        if[it >= WARM] {
            io::print[name, " ", ns, " ", n, "\n"];
        };
    };
}

func main[] {
    expr text = load[script::arg[0]];
    match regex::compile["[a-zA-Z]+ing", 0] {
        Ok[re] => { bench["regex-search-1", re, text]; },
        Err[e] => { panic["bad regex 1"]; },
    };
    match regex::compile["(Sherlock|Holmes|Watson|Irene|Adler|John|Baker)", 0] {
        Ok[re] => { bench["regex-capture-1", re, text]; },
        Err[e] => { panic["bad regex 2"]; },
    };
}
