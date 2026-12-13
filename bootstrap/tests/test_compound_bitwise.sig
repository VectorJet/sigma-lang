// test_compound_bitwise.sig — compound bitwise update operators in limit step slots
// (same pattern as += / -= in test_three_slot_limit: the update targets the loop var)
//
//   &=  : z &= z - 1      clear lowest set bit -> 31,30,28,24,16 (exits at 0)
//   |=  : w |= w + 1      grow top bits         -> 0,1,3,7       (exits at 15)
//   ^=  : v ^= v + 1      toggle top bits       -> 0,1,3,7       (exits at 15)
//   <<= : x <<= 1         powers of two         -> 1,2,4,8,16,32,64 (exits at 128)
//   >>= : y >>= 2         powers of four down   -> 256,64,16,4,1 (exits at 0)
// expect-out-raw: 1,2,4,8,16,32,64,256,64,16,4,1,31,30,28,24,16,0,1,3,7,0,1,3,7,

use[std.io];

declare func[main] {
    limit[x = 1][x <= 100][x <<= 1] { eval io.out[int][x]; eval io.out[str][","]; }
    limit[y = 256][y >= 1][y >>= 2] { eval io.out[int][y]; eval io.out[str][","]; }
    limit[z = 31][z >= 1][z &= z - 1] { eval io.out[int][z]; eval io.out[str][","]; }
    limit[w = 0][w <= 7][w |= w + 1] { eval io.out[int][w]; eval io.out[str][","]; }
    limit[v = 0][v <= 7][v ^= v + 1] { eval io.out[int][v]; eval io.out[str][","]; }
}
