/*
 * examples/apps/goto.sig — the old goto demonstration, using modern stores.
 *
 * Sigma has structured control flow, but a program-counter state machine
 * still gives you explicit labels, forward/backward jumps and dispatch.
 */

use[std::io];

const ENTRY: i64 = 0;
const CHECK: i64 = 1;
const ODD: i64   = 2;
const EVEN: i64  = 3;
const NEXT: i64  = 4;
const DONE: i64  = 5;
const HALT: i64  = 6;

store machine {
    mut pc:    i64;
    mut value: i64;
    mut sum:   i64;

    op jump[self: machine, label: i64] {
        set self.pc = label;
    }
}

func main[] {
    mut vm = machine[pc = ENTRY, value = 1, sum = 0];
    io::print["goto demo: classify 1 through 5\n"];

    limit[vm.pc != HALT] {
        match vm.pc {
            ENTRY => { vm.jump[CHECK]; },
            CHECK => {
                if[vm.value > 5] {
                    vm.jump[DONE];
                } elif[vm.value % 2 == 0] {
                    vm.jump[EVEN];
                } else {
                    vm.jump[ODD];
                };
            },
            ODD => {
                io::print["odd: ", vm.value, "\n"];
                set vm.sum += vm.value;
                vm.jump[NEXT];
            },
            EVEN => {
                io::print["even: ", vm.value, "\n"];
                set vm.sum += vm.value;
                vm.jump[NEXT];
            },
            NEXT => {
                set vm.value += 1;
                vm.jump[CHECK];
            },
            DONE => {
                io::print["sum: ", vm.sum, "\n"];
                vm.jump[HALT];
            },
            _ => { vm.jump[HALT]; },
        };
    };
}
