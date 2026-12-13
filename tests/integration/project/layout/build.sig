// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr k = plan::target["kernel"];
    k.source["kernel.sig"];
    k.arch["x86_64"];
    expr s = plan::target["scripted"];
    s.source["kernel.sig"];
    s.arch["aarch64"];
    s.linker_script["kernel.layout"];
    expr p = plan::target["placed"];
    p.source["kernel.sig"];
    p.arch["riscv64"];
    p.section[".text", 2097152];
    plan::section[".text", 1048576];
    plan::emit[];
}
