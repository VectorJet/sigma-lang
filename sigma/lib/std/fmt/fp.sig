/*
 * std/fmt/fp — floating-point conversion and numeric field layout.
 *
 * The decimal digit conversion is shared with std::io::format. This module
 * owns fmt-specific precision limits, sign handling and field alignment.
 */

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[std::io::writer];
use[std::io::format];
use[std::core::math];
use[std::core::integers];
use[write_fill from std::fmt::text];

private func decimal_exponent[value: f64] return[i64] {
    if[value == 0.0] { return 0; };
    mut scaled        = value;
    mut exponent: i64 = 0;
    limit[scaled >= 10.0][exponent += 1] {
        set scaled = scaled / 10.0;
    };
    limit[scaled < 1.0][exponent -= 1] {
        set scaled = scaled * 10.0;
    };
    return exponent;
}

// Current supported floating presentations are default/Display, Debug and
// fixed (`f`). Precision is capped at nine fractional digits by the shared
// allocation-free io::format conversion routine.
// unsafe: the internal renderer relies on the writer callback and state remaining valid for the duration of each write.
internal @unsafe func write_float[w: writer::writer, x: f64, options: spec::FormatSpec] return[i64!error::FormatError] {
    expr verb = options.verb[];
    if[verb != 0 && verb != 63 && verb != 118 && verb != 102 &&
        verb != 101 && verb != 69 && verb != 103 && verb != 71 &&
        verb != 98 && verb != 120 && verb != 88] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    mut magnitude = x;
    expr negative = math::signbit[x];
    if[negative] { set magnitude = 0.0 - x; };

    // Go's exact binary form: integer significand followed by p and the
    // signed power-of-two exponent (no decimal conversion or rounding).
    // Hex form is the exact IEEE significand in base 16.
    if[verb == 98 || verb == 120 || verb == 88] {
        mut tmp_radix: array[u8, 128];
        mut radix_sink    = writer::sink_new[bitcast[addr[tmp_radix[0]], i64], 128];
        expr rsp          = addr[radix_sink];
        expr rw           = writer::sink_writer[bitcast[rsp, i64]];
        mut exponent: i64 = 0;
        if[math::is_nan[magnitude]] {
            error::map_core[rw.write_str["NaN"]]?;
        } elif[math::is_inf[magnitude]] {
            error::map_core[rw.write_str["Inf"]]?;
        } elif[verb == 98] {
            expr bits            = math::to_bits[magnitude];
            expr encoded_exp     = (bits >> 52) & 2047;
            expr fraction_bits   = bits & 4503599627370495;
            mut significand: u64 = fraction_bits as u64;
            if[encoded_exp != 0] {
                set significand = significand | (4503599627370496 as u64);
                set exponent    = encoded_exp - 1023 - 52;
            } else {
                set exponent = 0 - 1022 - 52;
            };
            error::map_core[format::write_u64[rw, significand]]?;
            error::map_core[rw.write_byte[112]]?;
            if[exponent < 0] {
                error::map_core[rw.write_byte[45]]?;
                error::map_core[format::write_i64[rw, 0 - exponent]]?;
            } else {
                error::map_core[rw.write_byte[43]]?;
                error::map_core[format::write_i64[rw, exponent]]?;
            };
        } else {
            expr bits          = math::to_bits[magnitude];
            expr encoded_exp   = (bits >> 52) & 2047;
            expr fraction_bits = bits & 4503599627370495;
            mut leading: u8    = 49;
            if[encoded_exp == 0] {
                set leading = 48;
                if[fraction_bits == 0] {
                    set exponent = 0;
                } else {
                    set exponent = 0 - 1022;
                };
            } else {
                set exponent = encoded_exp - 1023;
            };
            error::map_core[rw.write_str["0x"]]?;
            if[verb == 88] {
                // Replace lowercase prefix with uppercase without another
                // formatting path.
                rsp.clear[];
                error::map_core[rw.write_str["0X"]]?;
            };
            mut digits: array[u8, 13];
            mut i: i64                   = 0;
            mut last_nonzero: i64        = 0;
            mut fraction_for_output: u64 = fraction_bits as u64;
            mut output_digits: i64       = 13;
            if[options.precision[] >= 0] {
                if[options.precision[] > 1000000] { return Err[error::FormatError.LimitExceeded]; };
                set output_digits = options.precision[];
                if[output_digits < 13] {
                    expr discarded = (13 - output_digits) * 4;
                    expr halfway   = (1 as u64) << ((discarded - 1) as u64);
                    expr rounded   = ((fraction_bits as u64) + halfway) >> (discarded as u64);
                    if[output_digits == 0] {
                        if[rounded != 0] {
                            set leading = (leading + 1) as u8;
                            set exponent += 1;
                        };
                    } else {
                        expr carry = (1 as u64) << ((output_digits * 4) as u64);
                        if[rounded >= carry] {
                            set leading = (leading + 1) as u8;
                            set exponent += 1;
                            set fraction_for_output = 0;
                        } else {
                            set fraction_for_output = rounded;
                        };
                    };
                };
            };
            limit[i < 13][i += 1] {
                mut shift = (12 - i) * 4;
                if[output_digits >= 0 && output_digits < 13] {
                    if[i < output_digits] {
                        set shift = (output_digits - i - 1) * 4;
                    } else {
                        set shift = 0;
                    };
                };
                mut nibble: i64 = 0;
                if[output_digits < 13] {
                    if[i < output_digits && output_digits > 0] {
                        set nibble = ((fraction_for_output >> (shift as u64)) & 15) as i64;
                    };
                } else {
                    set nibble = ((fraction_for_output >> (shift as u64)) & 15) as i64;
                };
                mut character = nibble + 48;
                if[nibble >= 10 && verb == 88] { set character = nibble + 55; };
                if[nibble >= 10 && verb != 88] { set character = nibble + 87; };
                set digits[i] = character as u8;
                if[nibble != 0] { set last_nonzero = i + 1; };
            };
            error::map_core[rw.write_byte[leading]]?;
            mut digit_count = last_nonzero;
            if[options.precision[] >= 0] { set digit_count = output_digits; };
            if[digit_count > 0 || options.alternate[]] {
                error::map_core[rw.write_byte[46]]?;
                mut j: i64 = 0;
                limit[j < digit_count][j += 1] {
                    if[j < 13] {
                        error::map_core[rw.write_byte[digits[j]]]?;
                    } else {
                        error::map_core[rw.write_byte[48]]?;
                    };
                };
            };
            if[verb == 88] {
                error::map_core[rw.write_byte[80]]?;
            } else {
                error::map_core[rw.write_byte[112]]?;
            };
            if[exponent < 0] {
                error::map_core[rw.write_byte[45]]?;
                error::map_core[format::write_i64_padded[rw, 0 - exponent, 2, 48]]?;
            } else {
                error::map_core[rw.write_byte[43]]?;
                error::map_core[format::write_i64_padded[rw, exponent, 2, 48]]?;
            };
        };

        mut rendered  = rsp.text[];
        mut sign: i64 = 0;
        if[negative] { set sign = 45; }
        elif[options.sign[] == 1] { set sign = 43; }
        elif[options.sign[] == 2] { set sign = 32; };
        expr width   = options.width[];
        mut pad: i64 = 0;
        if[width > (rendered.len as i64) + ((sign != 0) as i64)] {
            set pad = width - (rendered.len as i64) - ((sign != 0) as i64);
        };
        mut left: i64       = 0;
        mut right: i64      = 0;
        mut zeroes: i64     = 0;
        mut after_sign: i64 = 0;
        if[options.zero_pad[] && options.align[] == 0] {
            set zeroes = pad;
        } elif[options.align[] == 4] {
            set after_sign = pad;
        } elif[options.align[] == 1] {
            set right = pad;
        } elif[options.align[] == 3] {
            set left  = pad / 2;
            set right = pad - left;
        } else {
            set left = pad;
        };
        mut total: i64 = 0;
        if[left > 0] { set total += write_fill[w, options.fill[], left]?; };
        if[sign != 0] { set total += error::map_core[w.write_byte[sign as u8]]?; };
        if[after_sign > 0] { set total += write_fill[w, options.fill[], after_sign]?; };
        if[zeroes > 0] { set total += error::map_core[w.repeat[48, zeroes]]?; };
        if[rendered.len > 0] { set total += error::map_core[w.write_str[rendered]]?; };
        if[right > 0] { set total += write_fill[w, options.fill[], right]?; };
        return Ok[total];
    };

    mut precision     = options.precision[];
    mut exponent_form = verb == 101 || verb == 69;
    mut general       = verb == 103 || verb == 71 || verb == 0 || verb == 118 || verb == 63;
    mut exponent: i64 = 0;
    mut mantissa      = magnitude;

    if[general && precision < 0] { set precision = 9; };
    if[!general && precision < 0] { set precision = 6; };
    if[general && precision == 0] { set precision = 1; };
    if[precision > 9] { return Err[error::FormatError.LimitExceeded]; };

    if[math::is_finite[magnitude] && magnitude != 0.0] {
        set exponent = decimal_exponent[magnitude];
    };
    if[general] {
        if[exponent < 0 - 4 || exponent >= precision] {
            set exponent_form = true;
        } else {
            set exponent_form = false;
        };
    };

    mut fractional: i64 = precision;
    if[exponent_form] {
        if[math::is_finite[magnitude] && magnitude != 0.0] {
            set mantissa = magnitude;
            if[exponent > 0] {
                mut steps = exponent;
                limit[steps > 0][steps -= 1] { set mantissa = mantissa / 10.0; };
            } elif[exponent < 0] {
                mut steps = 0 - exponent;
                limit[steps > 0][steps -= 1] { set mantissa = mantissa * 10.0; };
            };
        };
        if[general] { set fractional = precision - 1; };
    } elif[general] {
        set fractional = precision - exponent - 1;
        if[fractional < 0] { set fractional = 0; };
    };
    if[fractional > 9] { return Err[error::FormatError.LimitExceeded]; };

    // A local fixed sink avoids heap allocation. Its borrowed view is consumed
    // in this frame so Sigma's escape checker can prove the lifetime.
    mut tmp: array[u8, 128];
    mut sink = writer::sink_new[bitcast[addr[tmp[0]], i64], 128];
    expr sp  = addr[sink];
    expr sw  = writer::sink_writer[bitcast[sp, i64]];
    error::map_core[format::write_f64[sw, mantissa, fractional]]?;
    mut rendered = sp.text[];

    // General formatting removes insignificant fractional zeroes unless #
    // explicitly requests the alternate form.
    mut rendered_len = rendered.len as i64;
    if[general && !options.alternate[]] {
        mut has_dot = false;
        mut i: i64  = 0;
        limit[i < rendered_len][i += 1] {
            if[rendered[i] == 46] { set has_dot = true; };
        };
        if[has_dot] {
            limit[rendered_len > 0 && rendered[rendered_len - 1] == 48][rendered_len -= 1] {};
            if[rendered_len > 0 && rendered[rendered_len - 1] == 46] {
                set rendered_len -= 1;
            };
        };
    };
    if[options.alternate[] && fractional == 0 && !general] {
        error::map_core[sw.write_byte[46]]?;
        set rendered     = sp.text[];
        set rendered_len = rendered.len as i64;
    };

    // Detect a rounded 9.999... -> 10.000... mantissa and renormalize it.
    // This keeps the exponent and significant-digit count coherent.
    if[exponent_form && general && rendered_len >= 2 &&
        rendered[0] == 49 && rendered[1] == 48] {
        set exponent += 1;
        sp.clear[];
        set mantissa = 1.0;
        error::map_core[format::write_f64[sw, mantissa, fractional]]?;
        set rendered     = sp.text[];
        set rendered_len = rendered.len as i64;
    };

    mut sign: i64 = 0;
    if[negative] {
        set sign = 45;
    } elif[options.sign[] == 1] {
        set sign = 43;
    } elif[options.sign[] == 2] {
        set sign = 32;
    };
    mut chars               = rendered_len;
    mut exponent_chars: i64 = 0;
    if[exponent_form && math::is_finite[magnitude] && magnitude != 0.0] {
        mut e             = integers::unsigned_abs[exponent] as i64;
        mut e_digits: i64 = 1;
        limit[e >= 10][e_digits += 1] { set e = e / 10; };
        if[e_digits < 2] { set e_digits = 2; };
        set exponent_chars = 2 + e_digits;
    };
    set chars += exponent_chars;
    expr width   = options.width[];
    mut pad: i64 = 0;
    if[width > chars + ((sign != 0) as i64)] {
        set pad = width - chars - ((sign != 0) as i64);
    };
    mut left: i64       = 0;
    mut right: i64      = 0;
    mut zeroes: i64     = 0;
    mut after_sign: i64 = 0;
    if[options.zero_pad[] && options.align[] == 0 && options.precision[] < 0] {
        set zeroes = pad;
    } elif[options.align[] == 4] {
        set after_sign = pad;
    } elif[options.align[] == 1] {
        set right = pad;
    } elif[options.align[] == 3] {
        set left  = pad / 2;
        set right = pad - left;
    } else {
        set left = pad;
    };
    mut total: i64 = 0;
    if[left > 0] { set total += write_fill[w, options.fill[], left]?; };
    if[sign != 0] { set total += error::map_core[w.write_byte[sign as u8]]?; };
    if[after_sign > 0] { set total += write_fill[w, options.fill[], after_sign]?; };
    if[zeroes > 0] { set total += error::map_core[w.repeat[48, zeroes]]?; };
    if[rendered_len > 0] { set total += error::map_core[w.write_str[rendered[0 until rendered_len]]]?; };
    if[exponent_chars > 0] {
        if[verb == 69 || verb == 71] {
            set total += error::map_core[w.write_byte[69]]?;
        } else {
            set total += error::map_core[w.write_byte[101]]?;
        };
        if[exponent < 0] {
            set total += error::map_core[w.write_byte[45]]?;
        } else {
            set total += error::map_core[w.write_byte[43]]?;
        };
        set total += error::map_core[format::write_i64_padded[w, integers::unsigned_abs[exponent] as i64, 2, 48]]?;
    };
    if[right > 0] { set total += write_fill[w, options.fill[], right]?; };
    return Ok[total];
}
