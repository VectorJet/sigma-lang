// test_should_pass_module_shared_import.sig — a module's own use[std.io]
// coexists with the main file's use[std.io] (imports bind a name per file).
// Without module-scoped duplicate-namespace checking this would be E024.
//
// Expected output:
//   main
//   hi
use[std.io];
use[iotool];

declare func[main] {
    eval io.out[str]["main\n"];
    op iotool.greet[];
}
