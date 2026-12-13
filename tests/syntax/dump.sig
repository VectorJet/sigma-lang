/*
 * tests/syntax/dump.sig — std::syntax's tree, kinds, ops, names, types and
 * spans for a file, one node per line (tests/harness/syntax.sig compares it
 * with a golden). dump [--parse] FILE [sigc args...]
 */

use[std::io];
use[std::process::args];
use[std::process::env];
use[std::core::strings];
use[std::syntax];

mut G_depth: i64 = 0;

func kind_name[k: syntax::Kind] return[str] {
    return @tagName[k];
}

func line[n: syntax::Node] {
    mut i: i64 = 0;
    limit[i < G_depth][i += 1] {
        io::print["  "];
    };
    io::print[kind_name[n.kind[]]];
    if[n.name[].len > 0] {
        io::print[" name=", n.name[]];
    };
    if[n.literal[].len > 0] {
        io::print[" lit=", n.literal[]];
    };
    if[n.operator[] != syntax::Op.NoOp] {
        io::print[" op=", @tagName[n.operator[]]];
    };
    if[!n.ty[].is_none[] && n.ty[].name[].len > 0] {
        io::print[" ty=", n.ty[].name[]];
    };
    if[!n.decl[].is_none[]] {
        io::print[" decl=", @tagName[n.decl[].kind[]]];
    };
    expr t = n.text[];
    if[t.len > 0 && t.len < 40 && strings::find_byte[t, 10 as u8] < 0] {
        io::print[" `", t, "`"];
    };
    io::print["\n"];
}

func dump[n: syntax::Node] {
    line[n];
    set G_depth += 1;
    expr kids = n.children[];
    over[i = 0 until kids.count[]] {
        dump[kids.get[i]];
    };
    set G_depth -= 1;
}

func run[p: syntax::Program] return[i64] {
    dump[p.root[]];
    return 0;
}

func main[] return[i64] {
    mut parse_only = false;
    mut first: i64 = 1;
    if[args::get[1] == "--parse"] {
        set parse_only = true;
        set first      = 2;
    };
    mut v: array[str, 16];
    mut n: i64 = 0;
    limit[first + n < args::count[] && n < 16][n += 1] {
        set v[n] = args::get[first + n];
    };
    expr sigc = env::get["SIGC"];
    if[sigc.len > 0] {
        syntax::use_sigc[sigc];
    };
    if[parse_only] {
        return syntax::parse[v[0 until n], run];
    };
    return syntax::analyze[v[0 until n], run];
}
