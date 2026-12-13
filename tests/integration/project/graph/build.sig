// the build program (book 24.3): compiled by sigc --build, it emits the plan
use[std::build::plan];
func main[] {
    expr boot = plan::target["bootloader"];
    boot.source["boot.sig"];
    boot.freestanding[true];
    boot.entry["boot"];
    expr drivers = plan::target["drivers"];
    drivers.sources[plan::of[["drivers/uart.sig", "drivers/timer.sig"]]];
    expr k = plan::target["kernel"];
    k.source["kernel.sig"];
    k.depends[boot];
    k.depends[drivers];
    plan::emit[];
}
