// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr gen = plan::target["gen"];
    gen.source["gen.sig"];
    gen.output["bin/gen"];
    expr t = plan::target["text"];
    expr s = t.step[];
    s.arg["sh"];  s.arg["-c"];  s.arg["\"$0\" > out/gen.txt"];  s.tool[gen];
    s.output["out/gen.txt"];
    t.run[plan::of[["cmp", "out/gen.txt", "expect.txt"]], plan::of[["out/gen.txt"]], plan::list[]];
    plan::emit[];
}
