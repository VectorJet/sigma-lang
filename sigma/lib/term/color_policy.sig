/*
 * term/color_policy — user-facing color selection (after chalk, anstyle,
 * colored and termcolor).
 *
 * Auto mode respects CLICOLOR_FORCE, NO_COLOR and CLICOLOR before falling back
 * to the terminal's TERM/COLORTERM capability detection. Always / AlwaysAnsi
 * force ANSI color output; Never strips styling. The distinction between
 * Always and AlwaysAnsi matters on Windows console APIs; Sigma's current
 * terminal backend is ANSI-native, so both select truecolor here.
 *
 * Policy is a value, not a process-global singleton: stdout and stderr can
 * have different capabilities and callers can keep multiple policies.
 */
mode[functional];
use[std::process::env];
use[std::io::terminal];

const AUTO: i64        = 0;
const ALWAYS: i64      = 1;
const ALWAYS_ANSI: i64 = 2;
const NEVER: i64       = 3;

private func forced_level[s: str] return[i64] {
    if[s == "0" || s == "false"] { return terminal::COLOR_NONE; };
    if[s == "2"] { return terminal::COLOR_256; };
    if[s == "3"] { return terminal::COLOR_TRUE; };
    return terminal::COLOR_BASIC;
}

// Pure auto-mode decision so callers and tests can inspect precedence.
func auto_level[
    tty: bool,
    clicolor_force: str,
    has_clicolor_force: bool,
    no_color: str,
    clicolor: str,
    force_color: str,
    has_force_color: bool,
    term: str,
    colorterm: str,
] return[i64] {
    if[has_clicolor_force && clicolor_force != "0" && clicolor_force != "false"] {
        return forced_level[clicolor_force];
    };
    if[no_color.len > 0] { return terminal::COLOR_NONE; };
    if[clicolor == "0"] { return terminal::COLOR_NONE; };
    return terminal::color_level_of[tty, "", force_color, has_force_color, term, colorterm];
}

// Evaluate one stream without writing to it.
func level_for[choice: i64, fd: i64] return[i64] {
    if[choice == NEVER] { return terminal::COLOR_NONE; };
    if[choice == ALWAYS || choice == ALWAYS_ANSI] { return terminal::COLOR_TRUE; };
    return auto_level[
        terminal::is_tty[fd],
        env::get["CLICOLOR_FORCE"],
        env::has["CLICOLOR_FORCE"],
        env::get["NO_COLOR"],
        env::get["CLICOLOR"],
        env::get["FORCE_COLOR"],
        env::has["FORCE_COLOR"],
        env::get["TERM"],
        env::get["COLORTERM"],
    ];
}

store Policy {
    choice:       i64;
    stdout_level: i64;
    stderr_level: i64;

    op level[self: Policy, fd: i64] return[i64] {
        if[fd == 2] { return self.stderr_level; };
        return self.stdout_level;
    }

    op enabled[self: Policy, fd: i64] return[bool] {
        return self.level[fd] > terminal::COLOR_NONE;
    }
}

func detect[choice: i64] return[Policy] {
    return Policy[
        choice = choice,
        stdout_level = level_for[choice, 1],
        stderr_level = level_for[choice, 2],
    ];
}
