// build tasks (std::build::plan's task[...]): `sigc NAME args` runs one
use[std::build::plan];
func main[] {
    plan::task["greet", plan::of[["sh", "-c", "echo greet: $*", "sh"]]];
    plan::task["broken", plan::of[["sh", "-c", "echo broken; exit 3"]]];
    plan::emit[];
}
