use[std::io];

func main[] return[void] {
    mut name: array[u8, 256];
    io::print["Enter Your Name: "];
    io::readln[name[..]];
    io::print["Hello, ", name[..]];
}
