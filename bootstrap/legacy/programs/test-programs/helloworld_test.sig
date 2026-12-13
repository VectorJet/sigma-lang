// helloworld_test.sig — stress driver for the helloworld wrapper module.
//
// Exercises the wrapped io.out from every angle while proving std/io.sig is
// untouched (io.out invoked directly in the same program must keep working):
//   * helloworld.print[...]   — wrapper func (module func → io.out chain)
//   * helloworld.line[...]    — wrapper func with newline
//   * io.out[...] direct       — the original store, still callable
//   * wrapper inside a store op (sibling-store pattern from sigIL)
//   * wrapper in a loop (repeated spliced-func dispatch)

use[std.io];
use[helloworld];

store[wrap_stress] {
    declare op[emit(s)] {
        eval helloworld.print[s];
    };
}

declare func[main] {
    eval helloworld.print["io.out"];
    eval io.out[str]["\n"];

    eval helloworld.line["wrapped + newline"];
    eval io.out[str]["direct io.out still works\n"];

    expr[i] = 0;
    limit[][i < 5][i += 1] {
        eval helloworld.print["loop #"];
        eval io.out[int][i];
        eval io.out[str][": via wrapper\n"];
    }

    eval wrap_stress.emit["from a store op"];
    eval io.out[str]["\n"];
}