// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr app = plan::target["app"];
    app.compile["main.sig"];
    app.files_at["hot/*.sig", plan::of[["opt=O2"]], @line[]];
    plan::emit[];
}
