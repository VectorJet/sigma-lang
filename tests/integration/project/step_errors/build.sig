// the build program (book 24.3); test.txt replaces it case by case
use[std::build::plan];
func main[] {
    expr a = plan::target["a"];
    a.run[plan::of[["true"]], plan::list[], plan::list[]];
    plan::emit[];
}
