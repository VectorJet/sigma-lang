// Goto-style control flow implemented as a program-counter state machine.
//
// Sigma has structured control flow rather than a native goto statement. This
// example gives each logical label an integer address and dispatches on `pc`.
// Calling goto(state, label) changes the block executed by the next loop pass.

use[std.io];

const[int][LABEL_ENTRY] = 0;
const[int][LABEL_CHECK] = 1;
const[int][LABEL_ODD] = 2;
const[int][LABEL_EVEN] = 3;
const[int][LABEL_NEXT] = 4;
const[int][LABEL_DONE] = 5;
const[int][LABEL_HALT] = 6;

store[goto_state] {
    var[pc];
    var[value];
    var[sum];
}

// A goto updates the program counter. Store instances are passed by reference,
// so changing state.pc here changes the dispatch state seen by main.
declare func[goto(state[goto_state], target[int])] return[void] {
    op set[state.pc] = target;
}

declare func[main]() return[void] {
    expr[state] = goto_state[pc = LABEL_ENTRY, value = 1, sum = 0];

    // The compound condition also guards against an invalid negative label.
    limit[][state.pc != LABEL_HALT && state.pc >= LABEL_ENTRY][] {
        if[state.pc == LABEL_ENTRY] {
            op io.out[str]["goto demo\n"];
            eval goto[state, LABEL_CHECK];

        } elif[state.pc == LABEL_CHECK] {
            // Conditional forward jumps.
            if[state.value > 5] {
                eval goto[state, LABEL_DONE];
            } elif[state.value % 2 == 0] {
                eval goto[state, LABEL_EVEN];
            } else {
                eval goto[state, LABEL_ODD];
            };

        } elif[state.pc == LABEL_ODD] {
            op io.out[str]["odd: "];
            op io.out[int][state.value];
            op io.out[str]["\n"];
            op set[state.sum] = state.sum + state.value;
            eval goto[state, LABEL_NEXT];

        } elif[state.pc == LABEL_EVEN] {
            op io.out[str]["even: "];
            op io.out[int][state.value];
            op io.out[str]["\n"];
            op set[state.sum] = state.sum + state.value;
            eval goto[state, LABEL_NEXT];

        } elif[state.pc == LABEL_NEXT] {
            op set[state.value] = state.value + 1;
            // Backward jump to form the loop.
            eval goto[state, LABEL_CHECK];

        } elif[state.pc == LABEL_DONE] {
            op io.out[str]["sum: "];
            op io.out[int][state.sum];
            op io.out[str]["\n"];
            eval goto[state, LABEL_HALT];

        } else {
            // Unknown labels halt instead of spinning forever.
            eval goto[state, LABEL_HALT];
        };
    }
}
