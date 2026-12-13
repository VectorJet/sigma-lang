// a build file that is a program (book 24.3): func main makes sigc compile
// it against std::build::plan, run it, and execute the plan it emits
use[std::build::plan];

func main[] {
    expr app = plan::target["app"];
    app.source["main.sig"];
    expr msg = plan::target["msg"];
    msg.run[plan::of[["sh", "-c", "mkdir -p out && echo hello > out/msg.txt"]],
            plan::list[], plan::of[["out/msg.txt"]]];
    msg.run[plan::of[["cmp", "out/msg.txt", "expect.txt"]],
            plan::of[["out/msg.txt", "expect.txt"]], plan::list[]];
    plan::emit[];
}
