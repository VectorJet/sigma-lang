// expect-out-raw: 63,16,sigma,8,63,62,60,56,48,32,0,4,8,16,32,64,128,256,512,1024\n

use[std.io];

expr[g] = 63;
expr[h] = 4;
expr[s] = "sigma";
expr[h2] = h * 2;

declare func[main]() return[void] {
    eval io.out[int][g];            // 63 (literal init)
    eval io.out[str][","];
    eval io.out[int][h * h];        // 16
    eval io.out[str][","];
    eval io.out[str][s];            // sigma (string init)
    eval io.out[str][","];
    eval io.out[int][h2];           // 8 (init references earlier global)
    eval io.out[str][","];
    limit[][g > 1][g &= g - 1] {
        eval io.out[int][g];
        eval io.out[str][","];
    }                               // 63,62,60,56,48,32, (global &=
    eval io.out[int][g];            // 0
    eval io.out[str][","];
    limit[][h < 1024][h <<= 1] {
        eval io.out[int][h];
        eval io.out[str][","];
    }                               // 4,8,16,32,64,128,256,512, (global <<=
    eval io.out[int][h];            // 1024
    eval io.out[str]["\n"];
}
