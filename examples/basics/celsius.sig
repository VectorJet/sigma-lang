// The historical filename keeps its original spelling; the output is Celsius.
use[std::io];

func main[] return[void] {
    mut fahrenheit: f64 = 0.0;
    limit[fahrenheit = 0.0][fahrenheit <= 300.0][fahrenheit += 20.0] {
        expr celsius = (5.0 / 9.0) * (fahrenheit - 32.0);
        io::print[fahrenheit, "\t", celsius, "\n"];
    };
}
