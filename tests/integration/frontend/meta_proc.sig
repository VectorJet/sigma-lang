// Procedural syntax forms (book 22.17.1): a form with no pattern is read
// by its parse function, which drives the compiler's parser through a
// cursor. Here: a state machine with its own grammar (a -> b;), and an
// imported statement form (when ... else ...) with a contextual word.
// expect-out: 0 1 2 0 3
// expect-out: mid
use[std::io];
use[tests::integration::frontend::mods::pforms];
// machine Name { a -> b; ... }: a state machine. The form's grammar is the
// parse function's own: it drives the compiler's parser through p.
syntax item machine => parse_machine;
@comptime func parse_machine[p: parser] return[expr] {
    expr name = p.ident[];
    p.expect["{"];
    mut consts = @ast { };
    mut steps = @ast { };
    mut n: i64 = 0;
    limit[!p.at["}"]] {
        expr from = p.ident[];
        p.expect["->"];
        expr to = p.ident[];
        p.expect[";"];
        set consts = consts ++ @ast {
            const (from): i64 = n;
        };
        set steps = steps ++ @ast {
            if[s == from] {
                return to;
            };
        };
        set n += 1;
    };
    p.expect["}"];
    return consts ++ @ast {
        func (name)_next[s: i64] return[i64] { steps; return s; }
        func (name)_states[] return[i64] { return n; }
    };
}
machine light {
    red -> green;
    green -> amber;
    amber -> red;
}
func main[] {
    mut s: i64 = red;
    mut k: i64 = 0;
    limit[k < 4][k += 1] {
        io::print[s, " "];
        set s = light_next[s];
    };
    io::print[light_states[], "\n"];
    mut n: i64 = 5;
    when n > 10 {
        io::print["big\n"];
    } else n > 3 {
        io::print["mid\n"];
    };
}
