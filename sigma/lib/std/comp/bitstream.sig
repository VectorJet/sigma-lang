/*
 * std/comp/bitstream — forward, least-significant-bit-first bit I/O.
 *
 * DEFLATE numbers bits from the low bit of each byte. Reader and Writer keep
 * an absolute bit cursor and borrow caller-owned byte slices. StreamReader
 * and StreamWriter bridge the same bit order to std::io with fixed 1 KiB
 * buffers. None of these APIs allocates. The backward reader used by
 * Zstandard's FSE/Huffman formats will live beside this API when added.
 */

mode[functional];

use[std::comp::error];
use[std::io::reader];
use[std::io::writer];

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
        mut value: u32 = 0;
        over[i = 0 until count] {
            expr at      = self.bit_pos + i;
            expr byte_at = at / 8;
            expr bit_at  = at % 8;
            expr bit     = ((self.data[byte_at] >> bit_at) & 1) as u32;
            set value    = value | (bit << (i as u32));
        };
        set self.bit_pos += count;
        return Ok[value];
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
    source:            reader::reader;
    mut buffer:        array[u8, 1024];
    mut pos:           i64;
    mut len:           i64;
    mut current:       u8;
    mut bits_left:     i64;
    mut consumed_bits: i64;

    private op next_byte[self: StreamReader] return[i64!error::CompError] {
        if[self.pos >= self.len] {
            @unsafe {
                match self.source.read_some[bitcast[addr[self.buffer[0]], i64], 1024] {
                    Ok[n] => {
                        if[n == 0] {
                            return Ok[-1];
                        };
                        set self.pos = 0;
                        set self.len = n;
                    },
                    Err[e] => { return Err[error::CompError.Io]; },
                };
            };
        };
        expr value = self.buffer[self.pos] as i64;
        set self.pos += 1;
        return Ok[value];
    }

    op read_bits[self: StreamReader, count: i64] return[u32!error::CompError] {
        if[count < 0 || count > 24] {
            return Err[error::CompError.CorruptData];
        };
        mut value: u32 = 0;
        over[i = 0 until count] {
            if[self.bits_left == 0] {
                expr next = self.next_byte[]?;
                if[next < 0] {
                    return Err[error::CompError.Truncated];
                };
                set self.current   = next as u8;
                set self.bits_left = 8;
            };
            expr bit         = self.current & 1;
            set value        = value | ((bit as u32) << (i as u32));
            set self.current = self.current >> 1;
            set self.bits_left -= 1;
            set self.consumed_bits += 1;
        };
        return Ok[value];
    }

    op read_bit[self: StreamReader] return[bool!error::CompError] {
        return Ok[self.read_bits[1]? != 0];
    }

    // Discard the unused high bits of the current byte.
    op align_byte[self: StreamReader] {
        set self.consumed_bits += self.bits_left;
        set self.bits_left = 0;
        set self.current   = 0;
    }

    op read_aligned_u8[self: StreamReader] return[u8!error::CompError] {
        if[self.bits_left != 0] {
            return Err[error::CompError.CorruptData];
        };
        return Ok[self.read_bits[8]? as u8];
    }

    op read_aligned_u16[self: StreamReader] return[u16!error::CompError] {
        expr lo = self.read_aligned_u8[]? as u16;
        expr hi = self.read_aligned_u8[]? as u16;
        return Ok[lo | (hi << 8)];
    }

    op read_byte_or_eof[self: StreamReader] return[i64!error::CompError] {
        if[self.bits_left != 0] {
            return Err[error::CompError.CorruptData];
        };
        expr next = self.next_byte[]?;
        if[next >= 0] {
            set self.consumed_bits += 8;
        };
        return Ok[next];
    }
}

func stream_reader_new[src: reader::reader] return[StreamReader] {
    return StreamReader[source = src, pos = 0, len = 0, bits_left = 0, consumed_bits = 0];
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
