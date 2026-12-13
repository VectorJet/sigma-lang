use[std::io];

func main[] {
    mut buf: array[u8, 256];

    limit {
        io::print["|> "];
        expr n = io::readln[buf[..]];
        if[n == 0] {
            break;
        };

        io::print["You entered: ", buf[0 until (n as u64)] as str, "\n"];
    }
}
