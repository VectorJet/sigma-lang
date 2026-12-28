/*
 * std/comp/bitstream — forward, least-significant-bit-first bit I/O.
 *
 * DEFLATE numbers bits from the low bit of each byte. Reader and Writer keep
 * an absolute bit cursor and borrow caller-owned byte slices. StreamReader
 * and StreamWriter bridge the same bit order to std::io with fixed 1 KiB
 * buffers. None of these APIs allocates. Zstandard reads its bits backwards;
 * that is in std::comp::zstd.
 */

mode[functional];

use[std::comp::error];
use[std::io::reader];
use[std::io::writer];

// count bits (24 at most) of data from bit `at` on, all of them there
private func bits_at[data: slice[u8], at: i64, count: i64] return[u32] {
    if[count == 0] { return 0; };
    expr shift    = at & 7;
    expr last     = (at + count - 1) >> 3;
    mut word: u32 = 0;
    over[i = at >> 3 to last] {
        set word = word | ((data[i] as u32) << (((i - (at >> 3)) * 8) as u32));
    };
    return (word >> (shift as u32)) & (((1 << count) - 1) as u32);
}

store Reader {
    data:        slice[u8];
    mut bit_pos: i64;

    op position_bits[self: Reader] return[i64] {
        return self.bit_pos;
    }

    op position_bytes[self: Reader] return[i64] {
        return self.bit_pos / 8;
    }

    op remaining_bits[self: Reader] return[i64] {
        return (self.data.len as i64) * 8 - self.bit_pos;
    }

    // Read 0..24 bits, least-significant bit first. A request never reads
    // beyond the slice, including when the cursor is not byte-aligned.
    op read_bits[self: Reader, count: i64] return[u32!error::CompError] {
        if[count < 0 || count > 24] {
            return Err[error::CompError.CorruptData];
        };
        if[count > self.remaining_bits[]] {
            return Err[error::CompError.Truncated];
        };
        expr value = bits_at[self.data, self.bit_pos, count];
        set self.bit_pos += count;
        return Ok[value];
    }

    // go to a bit of data, or to its end
    internal op seek_bits[self: Reader, at: i64] {
        set self.bit_pos = at;
    }

    op read_bit[self: Reader] return[bool!error::CompError] {
        expr value = self.read_bits[1]?;
        return Ok[value != 0];
    }

    // Skip to the next byte boundary. Padding bits are ignored by DEFLATE.
    op align_byte[self: Reader] {
        set self.bit_pos = (self.bit_pos + 7) & (~7);
    }

    op read_aligned_u8[self: Reader] return[u8!error::CompError] {
        if[(self.bit_pos & 7) != 0] {
            return Err[error::CompError.CorruptData];
        };
        expr value = self.read_bits[8]?;
        return Ok[value as u8];
    }

    op read_aligned_u16[self: Reader] return[u16!error::CompError] {
        if[(self.bit_pos & 7) != 0] {
            return Err[error::CompError.CorruptData];
        };
        expr lo = self.read_bits[8]?;
        expr hi = self.read_bits[8]?;
        return Ok[(lo | (hi << 8)) as u16];
    }
}

func reader_new[src: slice[u8]] return[Reader] {
    return Reader[data = src, bit_pos = 0];
}

store Writer {
    mut data:    mut slice[u8];
    mut bit_pos: i64;

    op position_bits[self: Writer] return[i64] {
        return self.bit_pos;
    }

    op position_bytes[self: Writer] return[i64] {
        return (self.bit_pos + 7) / 8;
    }

    // Write 0..24 bits, least-significant bit first. Bits are overwritten,
    // not ORed into prior contents, so an uninitialized output buffer is safe.
    op write_bits[self: Writer, value: u32, count: i64] return[i64!error::CompError] {
        if[count < 0 || count > 24] {
            return Err[error::CompError.CorruptData];
        };
        if[count > (self.data.len as i64) * 8 - self.bit_pos] {
            return Err[error::CompError.OutputTooSmall];
        };
        over[i = 0 until count] {
            expr at      = self.bit_pos + i;
            expr byte_at = at / 8;
            expr bit_at  = at % 8;
            expr mask    = (1 << bit_at) as u8;
            if[((value >> (i as u32)) & 1) != 0] {
                set self.data[byte_at] = self.data[byte_at] | mask;
            } else {
                set self.data[byte_at] = self.data[byte_at] & (~mask);
            };
        };
        set self.bit_pos += count;
        return Ok[self.bit_pos];
    }

    op write_bit[self: Writer, value: bool] return[i64!error::CompError] {
        if[value] {
            return self.write_bits[1, 1];
        };
        return self.write_bits[0, 1];
    }

    op align_byte[self: Writer] return[i64!error::CompError] {
        expr padding = (8 - (self.bit_pos & 7)) & 7;
        return self.write_bits[0, padding];
    }

    op write_aligned_u8[self: Writer, value: u8] return[i64!error::CompError] {
        if[(self.bit_pos & 7) != 0] {
            return Err[error::CompError.CorruptData];
        };
        return self.write_bits[value as u32, 8];
    }

    op write_aligned_u16[self: Writer, value: u16] return[i64!error::CompError] {
        if[(self.bit_pos & 7) != 0] {
            return Err[error::CompError.CorruptData];
        };
        self.write_bits[(value & 255) as u32, 8]?;
        return self.write_bits[(value >> 8) as u32, 8];
    }
}

func writer_new[dst: mut slice[u8]] return[Writer] {
    return Writer[data = dst, bit_pos = 0];
}

// A pull-based bit reader over std::io::reader. It refills a small internal
// byte buffer on demand, so a codec can consume arbitrarily large streams
// without first collecting the compressed input in a caller-sized slice.
store StreamReader {
    source:              reader::reader;
    internal mut buffer: array[u8, 1024];
    internal mut bit_at: i64; // of buffer: the next bit
    internal mut len:    i64; // bytes in buffer

    internal op held_bits[self: StreamReader] return[i64] {
        return self.len * 8 - self.bit_at;
    }

    // n bits that are held are taken
    internal op take[self: StreamReader, n: i64] {
        set self.bit_at += n;
    }

    // Have `count` bits (64 at most) in the buffer; false: the source ends
    // before. It is not asked for anything while there are enough.
    internal op need[self: StreamReader, count: i64] return[bool!error::CompError] {
        limit[self.held_bits[] < count] {
            expr gone = self.bit_at >> 3;
            over[i = gone until self.len] { set self.buffer[i - gone] = self.buffer[i]; };
            set self.len -= gone;
            set self.bit_at -= gone * 8;
            @unsafe {
                match self.source.read_some[bitcast[addr[self.buffer[self.len]], i64], 1024 - self.len] {
                    Ok[n] => {
                        if[n == 0] { return Ok[false]; };
                        set self.len += n;
                    },
                    Err[e] => { return Err[error::CompError.Io]; },
                };
            };
        };
        return Ok[true];
    }

    op read_bits[self: StreamReader, count: i64] return[u32!error::CompError] {
        if[count < 0 || count > 24] {
            return Err[error::CompError.CorruptData];
        };
        if[!self.need[count]?] {
            return Err[error::CompError.Truncated];
        };
        expr value = bits_at[self.buffer[..], self.bit_at, count];
        self.take[count];
        return Ok[value];
    }

    op read_bit[self: StreamReader] return[bool!error::CompError] {
        return Ok[self.read_bits[1]? != 0];
    }

    // Discard the unused high bits of the current byte.
    op align_byte[self: StreamReader] {
        set self.bit_at = (self.bit_at + 7) & (~7);
    }

    op read_aligned_u8[self: StreamReader] return[u8!error::CompError] {
        if[(self.bit_at & 7) != 0] {
            return Err[error::CompError.CorruptData];
        };
        return Ok[self.read_bits[8]? as u8];
    }

    op read_aligned_u16[self: StreamReader] return[u16!error::CompError] {
        expr lo = self.read_aligned_u8[]? as u16;
        expr hi = self.read_aligned_u8[]? as u16;
        return Ok[lo | (hi << 8)];
    }

    // the next byte, or -1 at the end of the source
    op read_byte_or_eof[self: StreamReader] return[i64!error::CompError] {
        if[(self.bit_at & 7) != 0] {
            return Err[error::CompError.CorruptData];
        };
        if[!self.need[8]?] {
            return Ok[-1];
        };
        return Ok[self.read_bits[8]? as i64];
    }
}

func stream_reader_new[src: reader::reader] return[StreamReader] {
    return StreamReader[source = src, bit_at = 0, len = 0];
}

// Push-based bit writer. DEFLATE blocks can be appended without byte-aligning
// between them; complete bytes are buffered and flushed to the sink in chunks.
store StreamWriter {
    sink:            writer::writer;
    mut buffer:      array[u8, 1024];
    mut used:        i64;
    mut accumulator: u32;
    mut bit_count:   i64;
    mut total_bytes: i64;

    private op flush_buffer[self: StreamWriter] return[i64!error::CompError] {
        if[self.used == 0] {
            return Ok[0];
        };
        @unsafe {
            match self.sink.write_all[bitcast[addr[self.buffer[0]], i64], self.used] {
                Ok[n] => {},
                Err[e] => { return Err[error::CompError.Io]; },
            };
        };
        expr n = self.used;
        set self.total_bytes += n;
        set self.used = 0;
        return Ok[n];
    }

    op write_bits[self: StreamWriter, value: u32, count: i64] return[i64!error::CompError] {
        if[count < 0 || count > 24] {
            return Err[error::CompError.CorruptData];
        };
        mut mask: u32 = 0;
        if[count > 0] {
            set mask = (1 << (count as u32)) - 1;
        };
        set self.accumulator = self.accumulator | ((value & mask) << (self.bit_count as u32));
        set self.bit_count += count;
        limit[self.bit_count >= 8] {
            set self.buffer[self.used] = (self.accumulator & 255) as u8;
            set self.accumulator       = self.accumulator >> 8;
            set self.bit_count -= 8;
            set self.used += 1;
            if[self.used == 1024] {
                self.flush_buffer[]?;
            };
        };
        return Ok[self.total_bytes + self.used];
    }

    op write_bit[self: StreamWriter, value: bool] return[i64!error::CompError] {
        if[value] {
            return self.write_bits[1, 1];
        };
        return self.write_bits[0, 1];
    }

    op align_byte[self: StreamWriter] return[i64!error::CompError] {
        expr padding = (8 - self.bit_count) & 7;
        return self.write_bits[0, padding];
    }

    op write_aligned_u8[self: StreamWriter, value: u8] return[i64!error::CompError] {
        if[self.bit_count != 0] {
            return Err[error::CompError.CorruptData];
        };
        return self.write_bits[value as u32, 8];
    }

    op write_aligned_u16[self: StreamWriter, value: u16] return[i64!error::CompError] {
        if[self.bit_count != 0] {
            return Err[error::CompError.CorruptData];
        };
        self.write_aligned_u8[(value & 255) as u8]?;
        return self.write_aligned_u8[(value >> 8) as u8];
    }

    op finish[self: StreamWriter] return[i64!error::CompError] {
        self.align_byte[]?;
        self.flush_buffer[]?;
        return Ok[self.total_bytes];
    }
}

func stream_writer_new[dst: writer::writer] return[StreamWriter] {
    return StreamWriter[sink = dst, used = 0, accumulator = 0, bit_count = 0, total_bytes = 0];
}
