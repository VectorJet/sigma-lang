// std::time::{civil, rfc3339}: calendar arithmetic, Unix conversion, RFC 3339.
// flags: --test
// args: -q
// expect-out: test result: ok. 5 passed; 0 failed; 0 filtered out
use[std::time::civil];
use[std::time::rfc3339];
use[std::collections::text];

func pd[s: str] return[civil::datetime] {
    match rfc3339::parse[s] {
        Ok[dt] => { return dt; },
        Err[e] => { test::check[false, s]; },
    };
    return civil::civil_from_days[0];
}

func bad[s: str] return[bool] {
    match rfc3339::parse[s] {
        Ok[dt] => { return false; },
        Err[e] => { return true; },
    };
    return true;
}

func test_days[] {
    test::eq[civil::days_from_civil[1970, 1, 1], 0];
    test::eq[civil::days_from_civil[2000, 3, 1], 11017];
    test::eq[civil::days_from_civil[1969, 12, 31], -1];
    test::eq[civil::days_from_civil[1, 1, 1], -719162];
    test::eq[civil::weekday[0], 4];                         // Thursday
    test::eq[civil::iso_weekday[civil::days_from_civil[2026, 11, 26]], 4];
    test::eq[civil::day_of_year[2024, 12, 31], 366];
    test::check[civil::is_leap[2000] && !civil::is_leap[1900] && civil::is_leap[2024], "leap"];
    // round trip across a wide span
    mut z = -800000;
    limit[z < 800000][z += 997] {
        expr dt = civil::civil_from_days[z];
        test::eq[civil::days_from_civil[dt.year, dt.month, dt.day], z];
        test::check[civil::valid[dt], "valid"];
    };
}

func test_unix[] {
    expr dt = civil::from_unix[1764149400, 5];
    test::eq[dt.year, 2025];
    test::eq[dt.month, 11];
    test::eq[dt.day, 26];
    test::eq[dt.hour, 9];
    test::eq[dt.minute, 30];
    test::eq[civil::to_unix[dt], 1764149400];
    expr neg = civil::from_unix[-1, 0];
    test::eq[neg.year, 1969];
    test::eq[neg.second, 59];
    test::eq[civil::to_unix_nanos[civil::from_unix_nanos[-1500000000]], -1500000000];
}

func test_parse[] {
    expr a = pd["1985-04-12T23:20:50.52Z"];
    test::eq[civil::to_unix[a], 482196050];
    test::eq[a.nanos, 520000000];
    expr b = pd["1996-12-19T16:39:57-08:00"];
    test::eq[civil::to_unix[b], 851042397];
    test::eq[b.offset, -480];
    expr c = pd["1990-12-31t23:59:60z"];
    test::eq[c.second, 60];
    expr d = pd["2026-11-26 01:02:03.123456789123+05:30"];
    test::eq[d.nanos, 123456789];
    test::eq[civil::to_unix_nanos[pd["1970-01-01T00:00:01.5Z"]], 1500000000];
}

func test_reject[] {
    test::check[bad["2026-02-29T00:00:00Z"], "feb 29"];
    test::check[bad["2026-11-26T24:00:00Z"], "hour"];
    test::check[bad["2026-11-26T00:00:00"], "no zone"];
    test::check[bad["2026-11-26T00:00:00.Z"], "empty frac"];
    test::check[bad["2026-11-26T00:00:00+0100"], "offset colon"];
    test::check[bad["2026-11-26T00:00:00Zx"], "trailing"];
}

func test_format[] {
    mut buf: array[u8, 40];
    expr t = civil::from_unix[482196050, 520000000];
    expr n = rfc3339::format[t, buf[..], rfc3339::FRAC_AUTO];
    test::eq_str[buf[0 until n] as str, "1985-04-12T23:20:50.52Z"];
    expr m = rfc3339::format[t, buf[..], 0];
    test::eq_str[buf[0 until m] as str, "1985-04-12T23:20:50Z"];
    expr o = civil::from_unix_offset[851042397, 0, -480];
    match rfc3339::format_owned[o, 3] {
        Ok[s] => {
            test::eq_str[s[..], "1996-12-19T16:39:57.000-08:00"];
            text::free[s];
        },
        Err[e] => { test::check[false, "format_owned"]; },
    };
}
