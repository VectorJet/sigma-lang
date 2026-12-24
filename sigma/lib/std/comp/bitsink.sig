/*
 * std/comp/bitsink — a bit writer for the entropy coders: least significant
 * bit first, eight bytes stored at a time.
 *
 * Running out of room is remembered in `full` instead of being an error on
 * every write; the encoders look at it once per block.
 */

mode[functional];

use[store64 from std::comp::wire];

store BitSink {
    mut data:  mut slice[u8];
    mut at:    i64; // whole bytes stored
    mut acc:   u64; // the bits after them
    mut count: i64; // how many, always under 8 between writes
    mut full:  bool;

    // append the low n bits of v, 0 <= n <= 56; the bits above them are zero
    op put[self: BitSink, v: u64, n: i64] {
        set self.acc = self.acc | (v << (self.count as u64));
        set self.count += n;
        if[self.at + 8 > (self.data.len as i64)] {
            self.put_slow[];
            return;
        };
        store64[self.data, self.at, self.acc];
        expr whole     = self.count >> 3;
        set self.at    = self.at + whole;
        set self.count = self.count & 7;
        // at most 7 + 56 bits were held, so whole is 7 at most
        set self.acc = self.acc >> ((whole * 8) as u64);
    }

    private op put_slow[self: BitSink] {
        limit[self.count >= 8] {
            if[self.at >= (self.data.len as i64)] {
                set self.full  = true;
                set self.count = self.count & 7;
                set self.acc   = 0;
                return;
            };
            set self.data[self.at] = (self.acc & 255) as u8;
            set self.at += 1;
            set self.acc = self.acc >> 8;
            set self.count -= 8;
        };
    }

    // pad with zeros to a byte boundary; returns the bytes written so far
    op align[self: BitSink] return[i64] {
        if[self.count > 0] {
            set self.count = 8;
            self.put_slow[];
        };
        return self.at;
    }
}

func bit_sink[data: mut slice[u8], at: i64] return[BitSink] {
    return BitSink[data = data, at = at, acc = 0, count = 0, full = false];
}
