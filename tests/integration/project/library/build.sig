// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr util = plan::target["util"];
    util.sources[plan::of[["util/a.sig", "util/b.sig"]]];
    util.output["build/util"];
    util.arch["x86_64"];
    expr app = plan::target["app"];
    app.source["app.sig"];
    app.output["build/app"];
    app.arch["x86_64"];
    app.depends[util];
    plan::emit[];
}
