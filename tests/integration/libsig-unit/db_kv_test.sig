// std::db::kv: reopen, transactions, crash at every byte, compaction, the
// writer lock, sealed stores and rekeying.
// flags: --test
// args: -q
// expect-out: test result: ok. 6 passed; 0 failed; 0 filtered out
use[std::db::kv];
use[std::fs::file];
use[std::fs::dir];
use[std::collections::text];
use[std::alloc::heap];
use[std::platform::syscall::calls];

// per-process temp names: the target lanes run this file at the same time
mut G_pid: array[u8, 24];
mut G_pidlen: i64 = 0;

func tmp[name: str] return[str] {
    if[G_pidlen == 0] {
        mut p: i64 = 0;
        @unsafe { set p = calls::sys_getpid[]; };
        mut d: array[u8, 24];
        mut n: i64 = 0;
        limit[p > 0] {
            set d[n] = (48 + p % 10) as u8;
            set p = p / 10;
            set n += 1;
        };
        over[i = 0 until n] {
            set G_pid[i] = d[n - 1 - i as i64];
        };
        set G_pidlen = n;
    };
    @unsafe {
        expr pid = view[bitcast[addr[G_pid[0]], ptr[u8]], G_pidlen] as str;
        match text::concat["/tmp/sigma_db_", pid] {
            Ok[a] => {
                match text::concat[a, name] {
                    Ok[b] => { return b; },
                    Err[e] => {},
                };
            },
            Err[e] => {},
        };
    };
    return "/tmp/sigma_db_oom";
}

func wipe[p: str] {
    match dir::remove_file[p] { Ok[n] => {}, Err[e] => {}, };
    match text::concat[p, ".lock"] {
        Ok[l] => { match dir::remove_file[l] { Ok[n] => {}, Err[e] => {}, }; },
        Err[e] => {},
    };
    match text::concat[p, ".tmp"] {
        Ok[l] => { match dir::remove_file[l] { Ok[n] => {}, Err[e] => {}, }; },
        Err[e] => {},
    };
}

// open p or end the run: every later check needs the store
func must[p: str] return[kv::Db] {
    mut r = kv::open[p];
    match r {
        Ok[db] => { return db; },
        Err[e] => {
            test::fail[p];
            @unsafe { calls::sys_exit_group[1]; };
        },
    };
    return must[p];
}

func cheap[] return[kv::Kdf] {
    return kv::Kdf[t = 1, m = 8];
}

func test_basics[] {
    expr p = tmp["basics"];
    wipe[p];
    mut db = must[p];
    test::eq[db.count[], 0];
    match db.put["user", "ada"] { Ok[n] => {}, Err[e] => { test::check[false, "put"]; }, };
    match db.put["lang", "sigma"] { Ok[n] => {}, Err[e] => { test::check[false, "put"]; }, };
    match db.put["user", "vector"] { Ok[n] => {}, Err[e] => { test::check[false, "overwrite"]; }, };
    match db.delete["lang"] { Ok[n] => {}, Err[e] => { test::check[false, "delete"]; }, };
    match db.put["empty", ""] { Ok[n] => {}, Err[e] => { test::check[false, "empty"]; }, };
    test::check[db.get["user"] == "vector", "get"];
    test::check[!db.has["lang"], "deleted"];
    test::eq[db.count[], 2];
    db.close[];

    mut again = must[p];
    test::eq[again.count[], 2];
    test::check[again.get["user"] == "vector", "reopened"];
    test::check[again.has["empty"] && again.get["empty"] == "", "empty value"];
    test::check[!again.has["lang"], "delete survives"];
    again.close[];
    wipe[p];
}

func test_txn[] {
    expr p = tmp["txn"];
    wipe[p];
    mut db = must[p];
    db.begin[];
    db.put["a", "1"];
    db.put["b", "2"];
    test::check[!db.has["a"], "invisible before commit"];
    db.rollback[];
    db.begin[];
    db.put["c", "3"];
    db.put["d", "4"];
    match db.commit[] { Ok[n] => {}, Err[e] => { test::check[false, "commit"]; }, };
    match db.commit[] { Ok[n] => { test::check[false, "no txn"]; }, Err[e] => {}, };
    db.close[];
    mut again = must[p];
    test::check[!again.has["a"] && !again.has["b"], "rolled back"];
    test::check[again.get["c"] == "3" && again.get["d"] == "4", "committed"];
    again.close[];
    wipe[p];
}

// Cut the log at every byte: the store must reopen as exactly the last
// transaction that fits, and accept writes afterwards.
func test_crash[] {
    expr p = tmp["crash"];
    expr q = tmp["crash_cut"];
    wipe[p];
    mut db = must[p];
    mut sizes: array[i64, 4];
    set sizes[0] = 64;
    match db.put["k1", "first"] { Ok[n] => { set sizes[1] = n; }, Err[e] => {}, };
    db.begin[];
    db.put["k2", "second"];
    db.delete["k1"];
    match db.commit[] { Ok[n] => { set sizes[2] = n; }, Err[e] => {}, };
    match db.put["k3", "third value, a little longer"] { Ok[n] => { set sizes[3] = n; }, Err[e] => {}, };
    db.close[];
    mut log: str = "";
    match file::load[p] { Ok[s] => { set log = s; }, Err[e] => { test::check[false, "load"]; }, };
    test::eq[log.len as i64, sizes[3]];
    over[cut = 0 until log.len + 1] {
        wipe[q];
        match file::save[q, log[0 until cut] as str] { Ok[n] => {}, Err[e] => {}, };
        mut c = must[q];
        mut want: i64 = 0;
        over[i = 0 until 4] {
            if[sizes[i] <= cut as i64] { set want = i as i64; };
        };
        if[want == 0] { test::eq[c.count[], 0]; };
        if[want == 1] { test::check[c.count[] == 1 && c.get["k1"] == "first", "after 1"]; };
        if[want == 2] { test::check[c.count[] == 1 && c.get["k2"] == "second", "after 2"]; };
        if[want == 3] { test::check[c.count[] == 2 && c.has["k3"], "after 3"]; };
        match c.put["new", "x"] { Ok[n] => {}, Err[e] => { test::check[false, "write after cut"]; }, };
        c.close[];
        mut d = must[q];
        test::check[d.get["new"] == "x", "commit after recovery"];
        d.close[];
    };
    // a flipped byte in the last record is a corrupt tail, not a crash
    mut bad = text::builder_new[heap::default_allocator[]];
    bad.append[log];
    @unsafe {
        expr at = bitcast[bad.data + bad.len - 3, ptr[u8]];
        set deref[at] = deref[at] ^^ 255;
    };
    wipe[q];
    match file::save[q, bad.as_str[]] { Ok[n] => {}, Err[e] => {}, };
    mut c = must[q];
    test::check[c.count[] == 1 && c.has["k2"], "corrupt tail dropped"];
    c.close[];
    bad.release[];
    wipe[p];
    wipe[q];
}

func test_compact[] {
    expr p = tmp["compact"];
    wipe[p];
    mut db = must[p];
    over[i = 0 until 50] {
        db.put["counter", "0123456789"];
    };
    db.put["keep", "me"];
    db.delete["counter"];
    mut before: i64 = 0;
    match file::load[p] { Ok[s] => { set before = s.len as i64; }, Err[e] => {}, };
    match db.compact[] { Ok[n] => { test::check[n < before, "smaller"]; }, Err[e] => { test::check[false, "compact"]; }, };
    db.put["after", "compaction"];
    db.close[];
    mut again = must[p];
    test::eq[again.count[], 2];
    test::check[again.get["keep"] == "me" && again.get["after"] == "compaction", "compacted state"];
    again.close[];
    wipe[p];
}

func test_lock[] {
    expr p = tmp["lock"];
    wipe[p];
    mut db = must[p];
    match kv::open[p] {
        Ok[other] => {
            test::check[false, "second writer"];
            other.close[];
        },
        Err[e] => { test::check[e == kv::DbError.Locked, "Locked"]; },
    };
    db.close[];
    mut again = must[p];
    again.close[];
    wipe[p];
}

func test_sealed[] {
    expr p = tmp["sealed"];
    wipe[p];
    match kv::open_sealed[p, "hunter2", cheap[]] {
        Ok[db] => {
            db.put["token", "secret-value"];
            db.close[];
        },
        Err[e] => { test::check[false, "create sealed"]; },
    };
    mut raw: str = "";
    match file::load[p] { Ok[s] => { set raw = s; }, Err[e] => {}, };
    over[i = 0 until raw.len - 6] {
        test::check[!(raw[i until i + 6] as str == "secret"), "plaintext on disk"];
    };
    match kv::open_sealed[p, "wrong", cheap[]] {
        Ok[db] => { test::check[false, "wrong password"]; db.close[]; },
        Err[e] => { test::check[e == kv::DbError.BadKey, "BadKey"]; },
    };
    match kv::open[p] {
        Ok[db] => { test::check[false, "opened plain"]; db.close[]; },
        Err[e] => { test::check[e == kv::DbError.BadKey, "plain vs sealed"]; },
    };
    match kv::open_sealed[p, "hunter2", cheap[]] {
        Ok[db] => {
            test::check[db.get["token"] == "secret-value", "sealed read"];
            match db.rekey["correct horse", cheap[]] { Ok[n] => {}, Err[e] => { test::check[false, "rekey"]; }, };
            db.put["after", "rekey"];
            db.close[];
        },
        Err[e] => { test::check[false, "reopen sealed"]; },
    };
    match kv::open_sealed[p, "hunter2", cheap[]] {
        Ok[db] => { test::check[false, "old password"]; db.close[]; },
        Err[e] => {},
    };
    match kv::open_sealed[p, "correct horse", cheap[]] {
        Ok[db] => {
            test::check[db.get["token"] == "secret-value" && db.get["after"] == "rekey", "rekeyed"];
            db.close[];
        },
        Err[e] => { test::check[false, "new password"]; },
    };
    wipe[p];
}
