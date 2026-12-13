// the build program: `sig build` compiles it and runs it, and it emits the plan
use[std::build::plan];

func main[] {
    expr app = plan::target["{{name}}"];
    app.source["src/main.sig"];
    plan::emit[];
}
