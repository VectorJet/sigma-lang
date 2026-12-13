// helloworld.sig — module wrapper: exposes io.out as helloworld.print.
//
// Stress fixture for the module system: a module whose funcs delegate to
// std.io WITHOUT modifying std/io.sig. io.out stays exactly as it is; this
// module only re-exposes it under the names `print` and `line`.
//
//   use[helloworld];
//   eval helloworld.print["io.out"];   // prints "io.out" via io.out

use[std.io];

declare func[print(s)] {
    eval io.out[s];
}

declare func[line(s)] {
    eval io.out[str][s];
    eval io.out[str]["\n"];
}