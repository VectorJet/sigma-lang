/*
 * tests/harness/term.sig — sigma/lib/term end to end, a std::test::harness
 * program (it replaced tests/term/{grapheme,input_vectors,tui}.sh).
 *
 *   grapheme       term::text's clusters against Unicode 17's GraphemeBreakTest
 *                  (tests/integration/term/grapheme_vectors.txt)
 *   input vectors  term::input against opentui's own events for the same input
 *                  (tests/integration/term/input_vectors.txt)
 *   tui ...        examples/term/tui_demo.sig and tui_showcase.sig in a pseudo-
 *                  terminal: tests/term/pty_drive.sigs answers the terminal's
 *                  queries and replays the output through a small VT emulator
 *
 * Host target only. Run from the repository root.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::io];

mut G_sigc: str = "";
mut G_dir: str  = "build/test/term";

func exe[name: str] return[str] {
    return harness::cat[[G_dir, "/", name]];
}

func build[src: str, name: str] return[bool] {
    mut c = cmd::new[];
    c.arg[G_sigc]; c.arg[src]; c.arg["-o"]; c.arg[exe[name]];
    expr r = harness::run[c];
    if[r.code != 0] {
        test::fail[harness::cat[["does not build: ", src, "\n", r.out, r.err]]];
        return false;
    };
    return true;
}

// a vectors harness: built, fed its vectors file on stdin, exit 0
func vectors[src: str, name: str, input: str] {
    if[!build[src, name]] {
        return;
    };
    mut c = cmd::new[];
    c.arg[exe[name]];
    expr r = harness::run_input[c, harness::read[input]];
    if[r.code != 0] {
        test::fail[harness::cat[[name, ": exit ", harness::itoa[r.code], "\n", harness::tail[harness::cat[[r.out, r.err]], 30]]]];
    } elif[!test::quiet[]] {
        io::print["  ", harness::tail[r.out, 1]];
    };
}

func grapheme_case[n: str] {
    vectors["tools/term/grapheme_harness.sig", "grapheme", "tests/integration/term/grapheme_vectors.txt"];
}

func input_case[n: str] {
    vectors["tools/term/input_vectors_harness.sig", "input_vectors", "tests/integration/term/input_vectors.txt"];
}

// ---- the PTY driver --------------------------------------------------------

// sigc run tests/term/pty_drive.sigs [--screen] COLS ROWS SCRIPT PROGRAM: what it printed
func drive[screen: bool, cols: str, rows: str, script: str, prog: str] return[str] {
    mut c = cmd::new[];
    c.arg[G_sigc]; c.arg["run"]; c.arg["tests/term/pty_drive.sigs"];
    if[screen] {
        c.arg["--screen"];
    };
    c.arg[cols]; c.arg[rows]; c.arg[script]; c.arg[exe[prog]];
    expr r = harness::run[c];
    if[r.code != 0] {
        test::fail[harness::cat[["pty_drive exit ", harness::itoa[r.code], ": ", r.err]]];
    };
    return r.out;
}

// the screen must show text
func shows[screen: str, text: str] {
    if[!strings::contains[screen, text]] {
        test::fail[harness::cat[["'", text, "' missing from the screen:\n", screen]]];
    };
}

// raw output must hold the bytes (escapes written \x1b)
func emits[raw: str, esc: str] {
    expr want = harness::unescape[esc];
    if[!strings::contains[raw, want]] {
        test::fail[harness::cat[["missing output bytes ", esc]]];
    };
}

func emits_glob[raw: str, pat: str] {
    if[!harness::glob_in[raw, harness::unescape[pat]]] {
        test::fail[harness::cat[["no output matches ", pat]]];
    };
}

func demo_case[n: str] {
    if[!build["examples/term/tui_demo.sig", "tui_demo"]] {
        return;
    };
    // the first screen
    expr s1 = drive[true, "70", "22", "[{\"wait\":300},{\"send\":\"q\"}]", "tui_demo"];
    shows[s1, "╭─ Tasks ─"];
    shows[s1, "│  ✔ Port the input parser"];
    shows[s1, "2 of 5"];
    shows[s1, "[x] Show finished tasks"];
    shows[s1, "EXIT 0"];
    // keys toggle a task, typing adds one, a click toggles another
    expr s2 = drive[true, "70", "24", "[{\"wait\":300},{\"send\":\"\\u001b[B\"},{\"send\":\"\\u001b[B\"},{\"send\":\"\\r\"},{\"send\":\"\\t\\t\"},{\"send\":\"Ship it\\r\"},{\"send\":\"\\u001b[<0;6;8M\"},{\"send\":\"\\u001b[<0;6;8m\"},{\"send\":\"\\u0003\"}]", "tui_demo"];
    shows[s2, "│  ✔ Layout"];
    shows[s2, "│    Ship it"];
    shows[s2, "│  ✔ Write the demo"];
    shows[s2, "added: Ship it"];
    shows[s2, "4 of 6"];
    // the filter hides finished tasks; a resize lays everything out again, clipped
    expr s3 = drive[true, "70", "22", "[{\"wait\":300},{\"send\":\"\\t\\t\\t\\t \"},{\"resize\":[56,16]},{\"wait\":300},{\"send\":\"q\"}]", "tui_demo"];
    shows[s3, "[ ] Show finished tasks"];
    shows[s3, "│    Layout"];
    shows[s3, "Tab focus · Enter toggle"];
    test::check[!strings::contains[s3, "Port the input"], "a finished task is still shown"];
    test::check[harness::lines[s3].count[] <= 17, "the resized screen has more than 17 lines"];
    // tabs: the table toggles a task, the notes are a multi-line text area
    expr s5 = drive[true, "70", "24", "[{\"wait\":300},{\"send\":\"\\t\"},{\"send\":\"\\u001b[C\"},{\"send\":\"\\t\"},{\"send\":\"\\u001b[B\\r\"},{\"wait\":200},{\"send\":\"\\u001b[Z\"},{\"send\":\"\\u001b[C\"},{\"send\":\"\\t\"},{\"send\":\"first line\\rsecond\"},{\"send\":\"\\u001b[A\"},{\"send\":\"!\"},{\"send\":\"\\u001b[Z\\u001b[Z\"},{\"send\":\"\\u0003\"}]", "tui_demo"];
    shows[s5, "─ Notes ─"];
    shows[s5, "│  first !line"];
    shows[s5, "│  second"];
    shows[s5, "toggled in the table: Cell buffe"];
    shows[s5, "│    Cell buffer and render"];
    expr s6 = drive[true, "70", "24", "[{\"wait\":300},{\"send\":\"\\t\"},{\"send\":\"\\u001b[C\"},{\"send\":\"q\"}]", "tui_demo"];
    shows[s6, "#  Task"];
    shows[s6, "State"];
    shows[s6, "1  Port the input parse  done"];
    // the image tab: half blocks where the terminal shows no images
    expr s7 = drive[true, "70", "24", "[{\"wait\":300},{\"send\":\"\\t\"},{\"send\":\"\\u001b[C\\u001b[C\\u001b[C\"},{\"send\":\"q\"}]", "tui_demo"];
    shows[s7, "─ Image ─"];
    shows[s7, "▄▄▀▀▀▀▀▀▀▀▀▀▀▀▀▄▄"];
    // ... and a real image where the terminal has the Kitty graphics protocol
    expr r8 = drive[false, "70", "32", "[{\"graphics\":true},{\"wait\":300},{\"send\":\"\\t\"},{\"send\":\"\\u001b[C\\u001b[C\\u001b[C\"},{\"wait\":200},{\"send\":\"\\u001b[D\"},{\"send\":\"q\"}]", "tui_demo"];
    emits[r8, "\\x1b_Ga=t,f=32,q=2,s=48,v=32,i="];
    emits[r8, "\\x1b_Ga=p,q=2,C=1,i="];
    emits[r8, "\\x1b_Ga=d,d=a,q=2"];
    // the terminal is given back: modes off, main screen, cursor shown
    expr r4 = drive[false, "70", "22", "[{\"wait\":300},{\"send\":\"q\"}]", "tui_demo"];
    emits[r4, "\\x1b[?1000l\\x1b[0m\\x1b[0 q\\x1b[?25h\\x1b[?1049l"];
}

func tea_case[n: str] {
    if[!build["examples/term/tea_demo.sig", "tea_demo"]] {
        return;
    };
    // init command, update loop and orderly quit
    expr s1 = drive[true, "80", "24", "[{\"wait\":200},{\"send\":\"q\"}]", "tea_demo"];
    shows[s1, "SIGMA  /  PLAYGROUND"];
    shows[s1, "Wire the event loop"];
    shows[s1, "EXITING"];
    shows[s1, "EXIT 0"];

    // Keyboard navigation and Space are separate input frames. This makes the
    // test deterministic even when the PTY runner is scheduled in parallel.
    expr sk = drive[true, "80", "24", "[{\"wait\":200},{\"send\":\"\\u001b[B\"},{\"wait\":100},{\"send\":\" \"},{\"wait\":100},{\"send\":\"q\"}]", "tea_demo"];
    shows[sk, "Update the application model"];
    shows[sk, "PROGRESS   1 / 3"];
    shows[sk, "1 saved"];

    // A mouse click on the second task drives the exact same update/effect path.
    expr sm = drive[true, "80", "24", "[{\"wait\":200},{\"send\":\"\\u001b[<0;6;11M\\u001b[<0;6;11m\"},{\"wait\":100},{\"send\":\"q\"}]", "tea_demo"];
    shows[sm, "Update the application model"];
    shows[sm, "PROGRESS   1 / 3"];
    shows[sm, "1 saved"];

    // reset is also an explicit command whose result returns as a message
    expr sr = drive[true, "80", "24", "[{\"wait\":200},{\"send\":\" \"},{\"send\":\"r\"},{\"send\":\"q\"}]", "tea_demo"];
    shows[sr, "PROGRESS   0 / 3"];
    shows[sr, "1 saved"];

    // bracketed paste is consumed while its borrowed session bytes are alive;
    // resize is forwarded as a Program message and changes the compact view
    expr s3 = drive[true, "80", "24", "[{\"wait\":200},{\"send\":\"\\u001b[200~hello world\\u001b[201~\"},{\"resize\":[60,18]},{\"wait\":200},{\"send\":\"q\"}]", "tea_demo"];
    shows[s3, "PASTE 11"];
    shows[s3, "60x18"];
}

func showcase_case[n: str] {
    if[!build["examples/term/tui_showcase.sig", "showcase"]] {
        return;
    };
    // clusters counted and measured; the editor counts clusters as they are
    // typed; the status bar follows a resize
    expr s1 = drive[true, "72", "22", "[{\"wait\":300},{\"send\":\"q\"}]", "showcase"];
    shows[s1, "       3      1         1"];
    shows[s1, "│  👍🏽      8      1         2"];
    shows[s1, "      9      1         2"];
    shows[s1, "precomposed é"];
    shows[s1, " 72 x 22"];
    expr s2 = drive[true, "72", "22", "[{\"wait\":300},{\"send\":\"\\u001b[C\"},{\"send\":\"\\t\"},{\"send\":\"\\u001b[F 👍🏽!\"},{\"resize\":[60,16]},{\"wait\":300},{\"send\":\"\\u0003\"}]", "showcase"];
    shows[s2, "Arrows move by cluster, not by byte. 👍🏽!"];
    shows[s2, "101  bytes  79  clusters"];
    shows[s2, "│  Type here: emoji 👍🏽, flags 🇯🇵, accents é."];
    shows[s2, " 60 x 16"];
    // a clipped image is placed cropped (Kitty) and drawn as a sixel elsewhere
    expr r3 = drive[false, "72", "11", "[{\"graphics\":true},{\"wait\":300},{\"send\":\"\\u001b[C\\u001b[C\"},{\"wait\":300},{\"send\":\"q\"}]", "showcase"];
    emits_glob[r3, "\\x1b_Ga=p,q=2,C=1,i=[0-9]*,p=1,c=32,r=[0-7],x=0,y=0,w=64,h="];
    expr s4 = drive[true, "72", "30", "[{\"sixel\":true},{\"wait\":300},{\"send\":\"\\u001b[C\\u001b[C\"},{\"wait\":300},{\"send\":\"q\"}]", "showcase"];
    shows[s4, "images ✔ sixel"];
    expr r4 = drive[false, "72", "30", "[{\"sixel\":true},{\"wait\":300},{\"send\":\"\\u001b[C\\u001b[C\"},{\"wait\":300},{\"send\":\"q\"}]", "showcase"];
    emits[r4, "\\x1bP0;1;0q\\\"1;1;320;160"];
    // zoomed past its box and scrolled with the wheel: cropped to the window
    expr s5 = drive[true, "72", "24", "[{\"wait\":300},{\"send\":\"\\u001b[C\\u001b[C\"},{\"send\":\"++++\"},{\"wait\":200},{\"send\":\"q\"}]", "showcase"];
    shows[s5, "96 x 24 cells · a cell is 10 x 20 px"];
    expr r5 = drive[false, "72", "24", "[{\"graphics\":true},{\"wait\":300},{\"send\":\"\\u001b[C\\u001b[C\"},{\"send\":\"++++\"},{\"send\":\"\\u001b[<65;30;12M\\u001b[<65;30;12M\"},{\"wait\":300},{\"send\":\"q\"}]", "showcase"];
    emits_glob[r5, "\\x1b_Ga=p,q=2,C=1,i=[0-9]*,p=1,c=68,r=17,x=0,y=8,w=45,h=22"];
}


// a program under tests/term: built, run, its output compared with name.out
func golden_run[name: str] {
    if[!build[harness::cat[["tests/term/", name, ".sig"]], name]] {
        return;
    };
    mut c = cmd::new[];
    c.arg[exe[name]];
    expr r = harness::run[c];
    if[r.code != 0] {
        test::fail[harness::cat[[name, " exit ", harness::itoa[r.code], ": ", r.err]]];
        return;
    };
    harness::golden[harness::cat[["tests/term/", name, ".out"]], r.out];
}

func widgets_case[n: str] {
    golden_run["widgets_headless"];
}

func views_case[n: str] {
    golden_run["views_headless"];
}

func composer_case[n: str] {
    golden_run["composer_headless"];
}

func vlist_case[n: str] {
    golden_run["vlist_headless"];
}

func events_case[n: str] {
    golden_run["events_headless"];
}

func headless_case[n: str] {
    if[!build["tests/term/headless_snapshot.sig", "headless_snapshot"]] {
        return;
    };
    mut c = cmd::new[];
    c.arg[exe["headless_snapshot"]];
    expr r = harness::run[c];
    if[r.code != 0] {
        test::fail[harness::cat[["headless_snapshot exit ", harness::itoa[r.code], ": ", r.err]]];
        return;
    };
    harness::golden["tests/term/headless_snapshot.out", r.out];
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc = harness::sigc_or["build/sigc"];
    harness::mkdirs[G_dir];
    harness::case["grapheme", grapheme_case];
    harness::case["input vectors", input_case];
    harness::case["tui demo", demo_case];
    harness::case["tui showcase", showcase_case];
    harness::case["tea program demo", tea_case];
    harness::case["headless snapshot", headless_case];
    harness::case["headless widgets", widgets_case];
    harness::case["headless events", events_case];
    harness::case["vlist", vlist_case];
    harness::case["composer", composer_case];
    harness::case["headless views", views_case];
    return harness::finish[];
}
