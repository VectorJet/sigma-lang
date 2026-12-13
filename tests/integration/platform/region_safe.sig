// Regions are safe to reserve, commit, decommit and release: ranges are
// checked against the region, and release consumes the handle. Reading or
// writing the memory still goes through addresses, which need unsafe.
// expect-out: ok
use[std::io];
use[std::platform::virtual_memory::region];
func main[] {
    match region::region_reserve[65536] {
        Ok[r] => {
            expr good = r.commit[0, 4096];
            expr bad = r.commit[0, 1048576];
            expr ro = r.protect[0, 4096, 1];
            expr noexec = r.protect[0, 4096, 5];
            expr oob = r.protect[0, 1048576, 1];
            expr again = r.decommit[0, 4096];
            expr rel = r.release[];
            match good { Ok[v] => {}, Err[e] => { io::print["commit failed\n"]; }, };
            match bad { Ok[v] => { io::print["no bounds check\n"]; }, Err[e] => {}, };
            match ro { Ok[v] => {}, Err[e] => { io::print["protect failed\n"]; }, };
            match noexec { Ok[v] => { io::print["exec allowed\n"]; }, Err[e] => {}, };
            match oob { Ok[v] => { io::print["no bounds check\n"]; }, Err[e] => {}, };
            match again { Ok[v] => {}, Err[e] => { io::print["decommit failed\n"]; }, };
            io::print["ok\n"];
        },
        Err[e] => { io::print["reserve failed\n"]; },
    };
}
