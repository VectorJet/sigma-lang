// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr u = plan::target["unit"];
    u.source["lib.sig"];
    u.test[true];
    expr c = plan::target["custom"];
    c.source["lib.sig"];
    c.harness["my_runner"];
    plan::emit[];
}
