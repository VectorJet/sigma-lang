// examples/basics/fahr.sig — Fahrenheit-to-Celsius table (K&R, chapter 1).
use[std::io];

const LOWER: f64 = 0.0;
const UPPER: f64 = 300.0;
const STEP: f64  = 20.0;

func main[] {
    io::print["Fahrenheit\tCelsius\n"];

    mut fahr: f64 = LOWER;
    limit[fahr <= UPPER][fahr += STEP] {
        expr celsius = (5.0 / 9.0) * (fahr - 32.0);

        io::print[fahr, "\t", celsius, "\n"];
    };
}
