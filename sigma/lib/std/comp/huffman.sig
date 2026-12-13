/*
 * std/comp/huffman — canonical Huffman code construction and decoding.
 *
 * The compact representation stores code counts by length and symbols in
 * canonical order. It is deliberately format-neutral; DEFLATE supplies
 * lengths up to 15 and uses the forward LSB-packed bit reader. Symbols can be
 * decoded from either a slice-backed Reader or a pull-based StreamReader.
 * Incomplete trees are accepted (DEFLATE permits a one-symbol distance
 * alphabet), while oversubscribed and empty alphabets are rejected.
 */

mode[functional];

use[std::comp::error];
use[std::comp::bitstream];

const MAX_BITS: i64    = 15;
const MAX_SYMBOLS: i64 = 288;

store Huffman {
    mut counts:   array[i64, 16];
    mut symbols:  array[i64, 288];
    mut total:    i64;
    mut max_bits: i64;

    // Replace this tree with the canonical code described by `lengths`.
    // Zero lengths mean unused symbols; nonzero entries preserve symbol order.
    op build[self: Huffman, lengths: slice[u8]] return[i64!error::CompError] {
        if[lengths.len == 0 || lengths.len > MAX_SYMBOLS as u64] {
            return Err[error::CompError.CorruptData];
        };
        over[i = 0 until 16] {
            set self.counts[i] = 0;
        };
        set self.total    = 0;
        set self.max_bits = 0;
        over[i = 0 until lengths.len] {
            expr len = lengths[i] as i64;
            if[len > MAX_BITS] {
                return Err[error::CompError.CorruptData];
            };
            if[len != 0] {
                set self.counts[len] += 1;
                set self.total += 1;
                if[len > self.max_bits] {
                    set self.max_bits = len;
                };
            };
        };
        if[self.total == 0] {
            return Err[error::CompError.CorruptData];
        };

        // A negative remainder means the code lengths require more leaves
        // than the binary tree can contain (an oversubscribed tree).
        mut left: i64 = 1;
        over[bits = 1 until self.max_bits + 1] {
            set left = (left << 1) - self.counts[bits];
            if[left < 0] {
                return Err[error::CompError.CorruptData];
            };
        };

        mut offsets: array[i64, 16];
        over[bits = 1 until 16] {
            set offsets[bits] = offsets[bits - 1] + self.counts[bits - 1];
        };
        over[symbol = 0 until lengths.len] {
            expr len = lengths[symbol] as i64;
            if[len != 0] {
                set self.symbols[offsets[len]] = symbol as i64;
                set offsets[len] += 1;
            };
        };
        return Ok[self.total];
    }

    // Decode one symbol using the canonical count/symbol representation.
    // Huffman code bits are read most-significant code bit first, even though
    // the containing DEFLATE byte stream is packed least-significant bit first.
    op decode[self: Huffman, bits: bitstream::Reader] return[i64!error::CompError] {
        mut code: i64  = 0;
        mut first: i64 = 0;
        mut index: i64 = 0;
        over[len = 1 until self.max_bits + 1] {
            expr bit   = bits.read_bits[1]? as i64;
            set code   = (code << 1) | bit;
            expr count = self.counts[len];
            if[code >= first && code - first < count] {
                return Ok[self.symbols[index + code - first]];
            };
            set index += count;
            set first = (first + count) << 1;
        };
        return Err[error::CompError.CorruptData];
    }

    // Same canonical decoder over a pull-based std::io reader.
    op decode_stream[self: Huffman, bits: bitstream::StreamReader] return[i64!error::CompError] {
        mut code: i64  = 0;
        mut first: i64 = 0;
        mut index: i64 = 0;
        over[len = 1 until self.max_bits + 1] {
            expr bit   = bits.read_bits[1]? as i64;
            set code   = (code << 1) | bit;
            expr count = self.counts[len];
            if[code >= first && code - first < count] {
                return Ok[self.symbols[index + code - first]];
            };
            set index += count;
            set first = (first + count) << 1;
        };
        return Err[error::CompError.CorruptData];
    }
}

func huffman_new[] return[Huffman] {
    return Huffman[total = 0, max_bits = 0];
}
