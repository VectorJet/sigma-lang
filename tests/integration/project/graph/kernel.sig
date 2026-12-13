use[uart];
use[timer];
func main[] return[i64] {
    return uart::port[] + timer::ticks[];
}
