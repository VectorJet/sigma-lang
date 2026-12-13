// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr k = plan::target["kernel"];
    k.source["kernel.sig"];
    k.freestanding[true];
    k.runtime["none"];
    k.entry["kmain"];
    k.arch["aarch64"];
    expr b = plan::target["bare"];
    b.source["bare.sig"];
    b.os["baremetal"];
    b.arch["x86_64"];
    plan::emit[];
}
