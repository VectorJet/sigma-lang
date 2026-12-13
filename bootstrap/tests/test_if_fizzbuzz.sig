// FizzBuzz: if/elif/else with modulo conditions (sequential, no returns in if)
// expect-out-raw: 12142178120

use[std.io];

declare func[main] {
    // Value 1: not divisible by 3 or 5 -> output 1
    if[1 % 15 == 0] {
        eval io.out[int][0];
    } elif[1 % 3 == 0] {
        eval io.out[int][1];
    } elif[1 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][1];
    };

    // Value 2: not divisible -> output 2
    if[2 % 15 == 0] {
        eval io.out[int][0];
    } elif[2 % 3 == 0] {
        eval io.out[int][1];
    } elif[2 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][2];
    };

    // Value 3: Fizz -> output 1
    if[3 % 15 == 0] {
        eval io.out[int][0];
    } elif[3 % 3 == 0] {
        eval io.out[int][1];
    } elif[3 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][99];
    };

    // Value 4: not divisible -> output 4
    if[4 % 15 == 0] {
        eval io.out[int][0];
    } elif[4 % 3 == 0] {
        eval io.out[int][1];
    } elif[4 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][4];
    };

    // Value 5: Buzz -> output 2
    if[5 % 15 == 0] {
        eval io.out[int][0];
    } elif[5 % 3 == 0] {
        eval io.out[int][1];
    } elif[5 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][99];
    };

    // Value 6: Fizz -> output 1
    if[6 % 15 == 0] {
        eval io.out[int][0];
    } elif[6 % 3 == 0] {
        eval io.out[int][1];
    } elif[6 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][99];
    };

    // Value 7: not divisible -> output 7
    if[7 % 15 == 0] {
        eval io.out[int][0];
    } elif[7 % 3 == 0] {
        eval io.out[int][1];
    } elif[7 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][7];
    };

    // Value 8: not divisible -> output 8
    if[8 % 15 == 0] {
        eval io.out[int][0];
    } elif[8 % 3 == 0] {
        eval io.out[int][1];
    } elif[8 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][8];
    };

    // Value 9: Fizz -> output 1
    if[9 % 15 == 0] {
        eval io.out[int][0];
    } elif[9 % 3 == 0] {
        eval io.out[int][1];
    } elif[9 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][99];
    };

    // Value 10: Buzz -> output 2
    if[10 % 15 == 0] {
        eval io.out[int][0];
    } elif[10 % 3 == 0] {
        eval io.out[int][1];
    } elif[10 % 5 == 0] {
        eval io.out[int][2];
    } else {
        eval io.out[int][99];
    };

    // Value 15: FizzBuzz -> output 0
    if[15 % 15 == 0] {
        eval io.out[int][0];
    } elif[15 % 3 == 0] {
        eval io.out[int][99];
    } elif[15 % 5 == 0] {
        eval io.out[int][99];
    } else {
        eval io.out[int][99];
    };
}
