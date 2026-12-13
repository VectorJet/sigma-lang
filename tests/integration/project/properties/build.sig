// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr app = plan::target["app"];
    app.sources[plan::of[["main.sig", "math.sig"]]];
    app.output["app"];
    app.arch["x86_64"];
    app.os["linux"];
    app.mode["release"];
    expr rv = plan::target["app_rv"];
    rv.sources[plan::of[["main.sig", "math.sig"]]];
    rv.output["out/app-rv"];
    rv.arch["riscv64"];
    rv.mode["size"];
    expr arm = plan::target["app_arm"];
    arm.source["main.sig"];
    arm.arch["arm64"];
    arm.mode["profile"];
    plan::emit[];
}
