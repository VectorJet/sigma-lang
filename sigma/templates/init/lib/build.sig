// the build program: `sig build` packages the library (sig build lib) and
// `sig test` runs the @test blocks of src/lib.sig
use[std::build::plan];

func main[] {
    plan::library["{{name}}", "src/lib.sig", "build/lib/{{name}}"];
    plan::task[
        "test",
        plan::of[[
            "sh",
            "-c",
            "mkdir -p build/test && \"$0\" --test src/lib.sig -o build/test/{{name}} && build/test/{{name}} \"$@\"",
            "sig",
        ]],
    ];
    plan::emit[];
}
