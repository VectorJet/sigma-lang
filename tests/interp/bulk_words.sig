// std's bulk paths (a long copy, a long scan for a pattern's literal) under
// the interpreter, which has no vectors
use[std::io];
use[std::alloc::heap];
use[std::collections::text];
use[std::text::regex];

func main[] {
    mut b = text::builder_new[heap::default_allocator[]];
    over[i = 0 until 100] {
        b.append["0123456789abcdefghijklmnopqrstuvwxyz-"];
    };
    b.append["needle!"];
    match b.to_owned[] {
        Ok[s] => {
            match regex::compile["n(ee)dle", 0] {
                Ok[re] => {
                    mut m = regex::captures_new[];
                    io::print[re.search[s, 0, m], " ", m.start[0], " ", m.end[1], " ", s.len as i64, "\n"];
                    m.deinit[];
                    re.deinit[];
                },
                Err[_] => { io::print["error\n"]; },
            };
            text::free[s];
        },
        Err[_] => { io::print["oom\n"]; },
    };
}
