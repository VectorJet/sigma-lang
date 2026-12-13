// term::color_policy: CLICOLOR_FORCE / NO_COLOR / CLICOLOR / FORCE_COLOR precedence.
// flags: --test
// args: -q
use[term::color_policy];
use[std::io::terminal];

func auto[tty: bool, cf: str, has_cf: bool, nc: str, cc: str, fc: str, has_fc: bool, term: str, ct: str] return[i64] {
    return color_policy::auto_level[tty, cf, has_cf, nc, cc, fc, has_fc, term, ct];
}

func test_precedence[] {
    test::eq[auto[false, "1", true, "", "", "", false, "dumb", ""], terminal::COLOR_BASIC];
    test::eq[auto[true, "0", true, "set", "1", "3", true, "xterm-256color", "truecolor"], terminal::COLOR_NONE];
    test::eq[auto[true, "", false, "", "0", "3", true, "xterm-256color", ""], terminal::COLOR_NONE];
    test::eq[auto[false, "", false, "", "1", "", false, "xterm-256color", ""], terminal::COLOR_NONE];
    test::eq[auto[true, "", false, "", "1", "3", true, "xterm", ""], terminal::COLOR_TRUE];
    test::eq[auto[true, "", false, "", "1", "", false, "xterm-256color", ""], terminal::COLOR_256];
    test::eq[auto[true, "", false, "", "1", "", false, "xterm", ""], terminal::COLOR_BASIC];
}

func test_explicit_choices[] {
    test::eq[color_policy::level_for[color_policy::ALWAYS, 99], terminal::COLOR_TRUE];
    test::eq[color_policy::level_for[color_policy::ALWAYS_ANSI, 99], terminal::COLOR_TRUE];
    test::eq[color_policy::level_for[color_policy::NEVER, 99], terminal::COLOR_NONE];
}
