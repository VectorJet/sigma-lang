use[std::build::plan];

func main[] {
    expr app = plan::target["app"];
    app.source["main.sig"];
    app.mode["release"];
    plan::emit[];
}
