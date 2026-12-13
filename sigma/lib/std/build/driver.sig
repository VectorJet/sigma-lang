/*
 * std/build/driver.sig — the build executor's program (std/build/executor):
 * the runner `sigc --build` starts with the plan.
 */

use[std::build::executor];

func main[] return[i64] {
    return executor::run[];
}
