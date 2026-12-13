/*
 * std/time/civil — proleptic Gregorian calendar arithmetic and Unix time
 * conversion (UTC, no time zones, no leap seconds), allocation-free.
 *
 *   expr d  = civil::days_from_civil[2026, 11, 26];   // days since 1970-01-01
 *   expr dt = civil::from_unix[1764115200, 0];        // civil::datetime, UTC
 *   expr wd = civil::weekday[d];                      // 0 = Sunday .. 6
 *
 * Algorithms are Howard Hinnant's chrono-compatible date algorithms; they are
 * exact for every i64 day count whose year fits comfortably in an i64.
 */
mode[functional];

use[std::core::integers];

const SECS_PER_DAY: i64  = 86400;
const NANOS_PER_SEC: i64 = 1000000000;

// one civil instant; offset is minutes east of UTC (0 for UTC)
store datetime {
    mut year:   i64;
    mut month:  i64; // 1..12
    mut day:    i64; // 1..31
    mut hour:   i64; // 0..23
    mut minute: i64; // 0..59
    mut second: i64; // 0..60 (60 only from a parsed leap second)
    mut nanos:  i64; // 0..999999999
    mut offset: i64; // minutes east of UTC, -1439..1439
}

func is_leap[y: i64] return[bool] {
    return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
}

func days_in_month[y: i64, m: i64] return[i64] {
    if[m == 2] {
        if[is_leap[y]] {
            return 29;
        };
        return 28;
    };
    if[m == 4 || m == 6 || m == 9 || m == 11] {
        return 30;
    };
    return 31;
}

// 1-based day of the year
func day_of_year[y: i64, m: i64, d: i64] return[i64] {
    return days_from_civil[y, m, d] - days_from_civil[y, 1, 1] + 1;
}

// days since 1970-01-01 (negative before)
func days_from_civil[y0: i64, m: i64, d: i64] return[i64] {
    mut y = y0;
    if[m <= 2] {
        set y -= 1;
    };
    expr era = integers::div_floor[y, 400];
    expr yoe = y - era * 400;
    mut mp   = m - 3;
    if[m <= 2] {
        set mp = m + 9;
    };
    expr doy = (153 * mp + 2) / 5 + d - 1;
    expr doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}

// the date of a day count since 1970-01-01, as a datetime at midnight UTC
func civil_from_days[z0: i64] return[datetime] {
    expr z   = z0 + 719468;
    expr era = integers::div_floor[z, 146097];
    expr doe = z - era * 146097;
    expr yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    expr doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    expr mp  = (5 * doy + 2) / 153;
    expr d   = doy - (153 * mp + 2) / 5 + 1;
    mut m    = mp + 3;
    if[mp >= 10] {
        set m = mp - 9;
    };
    mut y = yoe + era * 400;
    if[m <= 2] {
        set y += 1;
    };
    return datetime[year = y, month = m, day = d, hour = 0, minute = 0, second = 0, nanos = 0, offset = 0];
}

// 0 = Sunday .. 6 = Saturday
func weekday[days: i64] return[i64] {
    return integers::mod_floor[days + 4, 7];
}

// ISO 8601 weekday: 1 = Monday .. 7 = Sunday
func iso_weekday[days: i64] return[i64] {
    return integers::mod_floor[days + 3, 7] + 1;
}

// the UTC datetime of Unix seconds plus nanos (0..999999999)
func from_unix[secs: i64, nanos: i64] return[datetime] {
    expr days     = integers::div_floor[secs, SECS_PER_DAY];
    expr rem      = secs - days * SECS_PER_DAY;
    mut dt        = civil_from_days[days];
    set dt.hour   = rem / 3600;
    set dt.minute = (rem % 3600) / 60;
    set dt.second = rem % 60;
    set dt.nanos  = nanos;
    return dt;
}

// the same instant shown at offset minutes east of UTC
func from_unix_offset[secs: i64, nanos: i64, offset: i64] return[datetime] {
    mut dt        = from_unix[secs + offset * 60, nanos];
    set dt.offset = offset;
    return dt;
}

// Unix seconds of dt (its offset applied; second 60 counts as the next :00)
func to_unix[dt: datetime] return[i64] {
    expr days = days_from_civil[dt.year, dt.month, dt.day];
    return days * SECS_PER_DAY + dt.hour * 3600 + dt.minute * 60 + dt.second - dt.offset * 60;
}

// Unix nanoseconds (overflows past year ~2262, like every i64 nanosecond clock)
func to_unix_nanos[dt: datetime] return[i64] {
    return to_unix[dt] * NANOS_PER_SEC + dt.nanos;
}

func from_unix_nanos[ns: i64] return[datetime] {
    expr s = integers::div_floor[ns, NANOS_PER_SEC];
    return from_unix[s, ns - s * NANOS_PER_SEC];
}

// is every field in range (dates checked against the month's length)?
func valid[dt: datetime] return[bool] {
    if[dt.month < 1 || dt.month > 12] {
        return false;
    };
    if[dt.day < 1 || dt.day > days_in_month[dt.year, dt.month]] {
        return false;
    };
    if[dt.hour < 0 || dt.hour > 23 || dt.minute < 0 || dt.minute > 59] {
        return false;
    };
    if[dt.second < 0 || dt.second > 60 || dt.nanos < 0 || dt.nanos >= NANOS_PER_SEC] {
        return false;
    };
    return dt.offset > -1440 && dt.offset < 1440;
}
