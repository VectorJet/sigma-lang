// std::text::fuzzy: scores, smart case, ranking and match positions.
// expect-out: no match -1
// expect-out: word starts beat middles true
// expect-out: runs beat scattered true
// expect-out: smart case -1 true
// expect-out: src/main.sig src/domain.sig
// expect-out: 2 of 4
// expect-out: at 4 5 9
// expect-out: empty keeps order: zeta alpha
use[std::io];
use[std::text::fuzzy];

func main[] {
    io::print["no match ", fuzzy::score["xyz", "alpha"], "\n"];
    io::print["word starts beat middles ", fuzzy::score["fb", "foo_bar"] > fuzzy::score["fb", "affable"], "\n"];
    io::print["runs beat scattered ", fuzzy::score["main", "main.c"] > fuzzy::score["main", "m_a_i_n"], "\n"];
    io::print["smart case ", fuzzy::score["Ab", "about"], " ", fuzzy::score["ab", "About"] > 0, "\n"];

    mut files: array[str, 4] = ["src/domain.sig", "docs/readme.md", "src/main.sig", "Makefile"];
    mut hits: array[fuzzy::Hit, 3];
    expr n = fuzzy::rank["main", files[..], hits[..]];
    over[i = 0 until n] {
        if[i > 0] {
            io::print[" "];
        };
        io::print[files[hits[i].index]];
    };
    io::print["\n"];
    mut two: array[fuzzy::Hit, 2];
    io::print[fuzzy::rank["s", files[..], two[..]], " of ", files.len, "\n"];

    mut at: array[i64, 3];
    fuzzy::match_positions["mas", "src/main.sig", at[..]];
    io::print["at ", at[0], " ", at[1], " ", at[2], "\n"];

    mut names: array[str, 3] = ["zeta", "alpha", "beta"];
    expr k = fuzzy::rank["", names[..], two[..]];
    io::print["empty keeps order:"];
    over[i = 0 until k] {
        io::print[" ", names[two[i].index]];
    };
    io::print["\n"];
}
