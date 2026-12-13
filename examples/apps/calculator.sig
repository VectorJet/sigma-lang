/*
 * examples/apps/calculator.sig — the legacy interactive calculator, modernised.
 *
 * Three lines of input: integer, operator (+ - * /), integer.
 * Uses typed parsing, checked arithmetic and ordinary std::io.
 */

use[std::io];
use[std::core::strings];
use[std::core::integers];

func main[] return[i64] {
    mut first: array[u8, 128];
    mut operator: array[u8, 8];
    mut second: array[u8, 128];

    io::print["first number: "];
    expr na = io::readln[first[..]];
    match strings::parse_i64[first[0 until (na as u64)] as str] {
        Err[e] => {
            io::eprint[["calculator: invalid first integer\n"]];
            return 2;
        },
        Ok[a] => {
            io::print["operator (+, -, *, /): "];
            expr no = io::readln[operator[..]];
            if[no == 0] {
                io::eprint[["calculator: missing operator\n"]];
                return 2;
            };
            io::print["second number: "];
            expr nb = io::readln[second[..]];
            match strings::parse_i64[second[0 until (nb as u64)] as str] {
                Err[e] => {
                    io::eprint[["calculator: invalid second integer\n"]];
                    return 2;
                },
                Ok[b] => {
                    if[operator[0] == 43] {
                        match integers::add_checked[a, b] {
                            Ok[value] => { io::print["result: ", value, "\n"]; },
                            Err[e] => { io::eprint[["calculator: integer overflow\n"]]; return 1; },
                        };
                    } elif[operator[0] == 45] {
                        match integers::sub_checked[a, b] {
                            Ok[value] => { io::print["result: ", value, "\n"]; },
                            Err[e] => { io::eprint[["calculator: integer overflow\n"]]; return 1; },
                        };
                    } elif[operator[0] == 42] {
                        match integers::mul_checked[a, b] {
                            Ok[value] => { io::print["result: ", value, "\n"]; },
                            Err[e] => { io::eprint[["calculator: integer overflow\n"]]; return 1; },
                        };
                    } elif[operator[0] == 47] {
                        if[b == 0] {
                            io::eprint[["calculator: division by zero\n"]];
                            return 1;
                        };
                        if[a == (0 - 9223372036854775807 - 1) && b == 0 - 1] {
                            io::eprint[["calculator: integer overflow\n"]];
                            return 1;
                        };
                        io::print["result: ", a / b, "\n"];
                    } else {
                        io::eprint[["calculator: unknown operator\n"]];
                        return 2;
                    };
                },
            };
        },
    };
    return 0;
}
