/*
 * A small app built with term::dsl: declarative components, named state,
 * human-readable key bindings, responsive breakpoints, a draggable split
 * pane, a modal, a toast and a status bar.
 *
 *   build/sigc examples/term/dsl_demo.sig -o /tmp/dsl_demo && /tmp/dsl_demo
 *
 *   Tab / Shift+Tab  move focus
 *   Up / Down        change the selection
 *   Enter in filter  keep the filter
 *   m                toggle the modal
 *   q / Ctrl+C       quit
 */

use[term::dsl];
use[term::layout];
use[term::session];

const CMD_QUIT: i64  = 1;
const CMD_MODAL: i64 = 2;
const CMD_SAVED: i64 = 3;

expr TASKS: array[str, 5] = [
    "Port the input parser",
    "Cell buffer and renderer",
    "Declarative UI API",
    "Headless test host",
    "Write the demo",
];

func main[] {
    mut keys = dsl::keys_new[16];
    expr kb  = addr[keys];
    kb.bind["q", CMD_QUIT];
    kb.bind["ctrl+c", CMD_QUIT];
    kb.bind["m", CMD_MODAL];
    kb.bind["ctrl+s", CMD_SAVED];

    mut view       = dsl::new[session::MOUSE];
    expr vp        = addr[view];
    mut show_modal = false;

    limit[vp.frame[100]] {
        expr cmd = vp.poll_keys[kb, 0, vp.millis[]];
        if[cmd == CMD_QUIT] {
            vp.quit[];
            continue;
        };
        if[cmd == CMD_MODAL] {
            set show_modal = !show_modal;
        };
        if[cmd == CMD_SAVED] {
            vp.toast["Saved"];
        };

        vp.col["root", layout::style[].column[].grow[]];
        vp.status_bar["dsl demo", "q quit · m modal"];

        if[vp.narrow[]] {
            // one pane on a narrow terminal
            vp.box["list", layout::style[].column[].grow[].pad[1]];
            vp.title["Tasks"];
            vp.select["tasks", TASKS[..], 0];
            vp.close[];
        } else {
            // two panes with a draggable divider
            vp.split_pane["split", false, layout::style[].grow[]];
            vp.split_pane_a["split", layout::style[].column[].pad_x[1]];
            vp.box["list", layout::style[].column[].grow[].pad[1]];
            vp.title["Tasks"];
            vp.select["tasks", TASKS[..], 0];
            vp.close[];
            vp.close[];
            vp.split_pane_divider["split"];
            vp.split_pane_b["split", layout::style[].column[].pad_x[1]];
            vp.box["detail", layout::style[].column[].grow[].pad[1]];
            vp.title["Detail"];
            expr i = vp.select_index["tasks"];
            vp.label[TASKS[i], layout::style[].bold[]];
            vp.label["Filter:", layout::style[].dim[]];
            vp.input["filter", 16];
            vp.toggle["done", "Show finished tasks"];
            vp.close[];
            vp.close[];
            vp.close[];
        };

        vp.toast_bar[layout::style[]];

        if[show_modal] {
            vp.modal["confirm", "Confirm", 22, 6];
            vp.label["Close this demo?", layout::style[]];
            vp.toggle["really", "Yes, really"];
            vp.modal_close[];
        };
        vp.close[];
    };
    vp.finish[];
}
