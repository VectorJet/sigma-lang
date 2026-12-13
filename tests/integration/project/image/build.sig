// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr os = plan::target["os"];
    os.bootloader_src["boot.sig"];
    os.kernel_src["kernel.sig"];
    os.image["disk.img"];
    os.arch["riscv64"];
    plan::emit[];
}
