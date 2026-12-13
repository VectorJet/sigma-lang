// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr app = plan::target["application"];
    app.source["app.sig"];
    app.extern_c["libc"];
    app.extern_c["m"];
    app.arch["x86_64"];
    plan::emit[];
}
