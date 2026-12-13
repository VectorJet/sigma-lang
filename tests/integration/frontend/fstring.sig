// f"..." interpolation (book 4.6.1): the literal is its item list, spliced
// where it stands.
// expect-out: hello sigma, n=42, sum=43
// expect-out: braces {literal} and 5 chars
// expect-out: 4242
// expect-out: plain
// expect-out: multi sigma
// expect-out: line 84
// expect-out: nested x=42 done
// expect-out: list sigma 42
use[std::io];
use[std::core::strings];

func main[] return[i64] {
    expr name = "sigma";
    expr n    = 42;
    io::print[f"hello {name}, n={n}, sum={n + 1}\n"];
    io::print[f"braces {{literal}} and {strings::len[name]} chars\n"];
    io::print[f"{n}{n}\n"];
    io::print[f"plain\n"];
    io::print[f""];
    io::print[f"""multi {name}
line {n * 2}
"""];
    io::print[f"nested {f"x={n}"} done\n"];
    io::print[f"list {name} ", n, "\n"];
    return 0;
}
