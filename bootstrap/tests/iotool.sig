// iotool.sig — a module that itself imports std.io, exactly like a stdlib
// module written as a module file would. The main file ALSO imports std.io:
// each file binds the name io locally, so the two use[std.io] clauses coexist
// (E024 is scoped per module), and the module's ops can use io.out directly.

use[std.io];

store[iotool] {
    declare op[greet()] {
        op io.out[str]["hi\n"];
    };
}
