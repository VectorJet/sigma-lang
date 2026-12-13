// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr app = plan::target["app"];
    app.compile["main.sig"];
    app.mode["release"];
    app.files_at["chk/*.sig", plan::of[["bounds=Unchecked"]], @line[]];
    app.files_at["ctr/*.sig", plan::of[["contracts=Off"]], @line[]];
    app.files_at["dbg/*.sig", plan::of[["debug=On"]], @line[]];
    plan::emit[];
}
