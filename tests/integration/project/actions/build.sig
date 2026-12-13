// the build program (book 24.3): compiled by sigc --build, it emits the plan
// conditionals and loops are plain Sigma; a target's properties are read
// back with plan::prop.
use[std::build::plan];
use[std::core::strings];

func pick[os: str] return[str] {
    if[strings::equal[os, "baremetal"]] {
        return "bare";
    };
    return "hosted";
}

func main[] {
    expr parts: array[str, 2] = ["a.sig", "b.sig"];
    expr k = plan::target["kernel"];
    k.compile["kernel.sig"];
    k.linked[];
    k.arch["riscv64"];
    expr app = plan::target["app"];
    app.compile["main.sig"];
    over[i = 0 until 2] {
        app.compile[parts[i]];
    };
    // target.os is unset: the default, linux
    app.include[pick["linux"]];
    app.output["app-riscv64"];
    app.mode["debug"];
    plan::emit[];
}
