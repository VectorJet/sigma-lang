// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];

func copy[t: plan::Target, a: str, b: str] {
    t.run[plan::of[["cp", a, b]], plan::of[[a]], plan::of[[b]]];
}

func main[] {
    expr srcs = plan::glob["parts/*.txt"];
    expr names = plan::lines["names.list"];
    expr gen = plan::target["gen"];
    copy[gen, "data.txt", "out/a.txt"];
    copy[gen, "out/a.txt", "out/b.txt"];
    gen.run[plan::of[["sh", "-c", "cat out/a.txt out/b.txt > out/ab.txt"]],
            plan::of[["out/a.txt", "out/b.txt"]], plan::of[["out/ab.txt"]]];
    expr listed = plan::target["listed"];
    over[i = 0 until names.len[]] {
        expr nm = names.get[i as i64];
        copy[listed, plan::join[["parts/", nm, ".txt"]], plan::join[["out/", nm, ".copy"]]];
    };
    listed.run[plan::concat[plan::of[["sh", "-c", "cat \"$@\" > out/all.txt", "sh"]], srcs],
               srcs, plan::of[["out/all.txt"]]];
    expr check = plan::target["check"];
    check.depends[gen];
    check.depends[listed];
    check.run[plan::of[["cmp", "out/ab.txt", "expect/ab.txt"]], plan::of[["out/ab.txt"]], plan::list[]];
    check.run[plan::of[["cmp", "out/all.txt", "expect/all.txt"]], plan::of[["out/all.txt"]], plan::list[]];
    plan::emit[];
}
