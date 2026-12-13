// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr app = plan::target["app"];
    app.source["src/main.sig"];
    plan::emit[];
}
