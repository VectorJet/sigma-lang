/*
 * std/crypto/x509/time — RFC 5280 Time parsing and comparison.
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::x509];

private func digit[c: u8] return[bool] { return c >= 48 && c <= 57; }

private func two_digits[b: slice[u8], at: i64] return[i64] {
    if[at + 2 > (b.len as i64) || !digit[b[at]] || !digit[b[at + 1]]] { return 0 - 1; };
    return ((b[at] - 48) as i64) * 10 + ((b[at + 1] - 48) as i64);
}

private func valid_calendar[y: i64, m: i64, d: i64, hh: i64, mm: i64, ss: i64] return[bool] {
    if[y < 1 || m < 1 || m > 12 || hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59 || d < 1] { return false; };
    expr leap     = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
    mut days: i64 = 31;
    if[m == 4 || m == 6 || m == 9 || m == 11] { set days = 30; };
    if[m == 2] {
        set days = 28;
        if[leap] { set days = 29; };
    };
    return d <= days;
}

// RFC 5280 UTCTime (YYMMDDHHMMSSZ) or GeneralizedTime (YYYYMMDDHHMMSSZ),
// normalised to YYYYMMDDHHMMSSZ
private func normalize_time[raw: slice[u8], out: mut slice[u8]] return[bool] {
    if[out.len < 15] { return false; };
    mut year: i64    = 0;
    mut time_at: i64 = 4;
    if[raw.len == 13 && raw[12] == 90] {
        expr yy = two_digits[raw, 0];
        if[yy < 0] { return false; };
        if[yy >= 50] { set year = 1900 + yy; } else { set year = 2000 + yy; };
        set time_at = 2;
    } elif[raw.len == 15 && raw[14] == 90] {
        expr hi = two_digits[raw, 0];
        expr lo = two_digits[raw, 2];
        if[hi < 0 || lo < 0] { return false; };
        set year = hi * 100 + lo;
    } else {
        return false;
    };
    expr month  = two_digits[raw, time_at];
    expr day    = two_digits[raw, time_at + 2];
    expr hour   = two_digits[raw, time_at + 4];
    expr minute = two_digits[raw, time_at + 6];
    expr second = two_digits[raw, time_at + 8];
    if[!valid_calendar[year, month, day, hour, minute, second]] { return false; };
    set out[0] = (48 + year / 1000) as u8;
    set out[1] = (48 + (year / 100) % 10) as u8;
    set out[2] = (48 + (year / 10) % 10) as u8;
    set out[3] = (48 + year % 10) as u8;
    over[i = 0 until 10] { set out[4 + i] = raw[time_at + i]; };
    set out[14] = 90;
    return true;
}

internal func compare_time[a: slice[u8], b: slice[u8]] return[i64] {
    over[i = 0 until 15] {
        if[a[i] < b[i]] { return 0 - 1; };
        if[a[i] > b[i]] { return 1; };
    };
    return 0;
}

// the time TLV at t, normalised; false when it is not a valid Time
internal func read_time[b: slice[u8], t: der::Tlv, out: mut slice[u8]] return[bool] {
    if[t.tag == 0x17 && t.len != 13] { return false; };
    if[t.tag == 0x18 && t.len != 15] { return false; };
    if[t.tag != 0x17 && t.tag != 0x18] { return false; };
    return normalize_time[content[b, t], out];
}

internal func now_norm[now: str, out: mut slice[u8]] return[bool] {
    expr n = now as slice[u8];
    if[n.len != 15 || n[14] != 90] { return false; };
    return normalize_time[n, out];
}

func valid_at[b: slice[u8], cert: Certificate, now: str] return[bool] {
    mut nn: array[u8, 15];
    if[!now_norm[now, nn[..]]] { return false; };
    mut before: array[u8, 15];
    mut after: array[u8, 15];
    if[!normalize_time[span[b, cert.not_before_at, cert.not_before_len], before[..]] ||
        !normalize_time[span[b, cert.not_after_at, cert.not_after_len], after[..]]] {
        return false;
    };
    return compare_time[before[..], nn[..]] <= 0 && compare_time[nn[..], after[..]] <= 0;
}

// days since 1970-01-01 for a proleptic Gregorian date
private func days_from_civil[y0: i64, m: i64, d: i64] return[i64] {
    mut y = y0;
    if[m <= 2] { set y -= 1; };
    mut era = y / 400;
    if[y < 0 && y % 400 != 0] { set era -= 1; };
    expr yoe = y - era * 400;
    mut mp   = m - 3;
    if[m <= 2] { set mp = m + 9; };
    expr doy = (153 * mp + 2) / 5 + d - 1;
    expr doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}

// milliseconds since the Unix epoch for a normalised YYYYMMDDHHMMSSZ
internal func epoch_ms[t: slice[u8]] return[i64] {
    expr y    = two_digits[t, 0] * 100 + two_digits[t, 2];
    expr days = days_from_civil[y, two_digits[t, 4], two_digits[t, 6]];
    expr secs = days * 86400 + two_digits[t, 8] * 3600 + two_digits[t, 10] * 60 + two_digits[t, 12];
    return secs * 1000;
}
