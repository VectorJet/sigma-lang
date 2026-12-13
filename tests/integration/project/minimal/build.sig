// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr t = plan::target["target"];
    t.source["kernel.sig"];
    t.arch["aarch64"];
    plan::emit[];
}
