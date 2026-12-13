// Interface values across modules (book 17.13, 18.12): the interface, its
// implementation and its callers in three modules; contracts on the
// interface's ops hold through a dynamic call (R011 at put[-2]).
// expect-out: 10 7
// expect-exit: 11
use[std::io];
use[tests::integration::frontend::mods::sinks];
use[tests::integration::frontend::mods::sink_impls];
use[sink from tests::integration::frontend::mods::sinks];
func three[s: noescape sink] return[i64] {
    return s.put[3];
}
func main[] return[i64] {
    mut c = sink_impls::counter[seen = 4];
    io::print[sinks::twice[addr[c], 1], " ", three[addr[c]], "\n"];
    expr s: sinks::sink = addr[c];
    mut v: i64 = 0 - 2;
    return s.put[v];
}
