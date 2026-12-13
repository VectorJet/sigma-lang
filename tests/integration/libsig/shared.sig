// std/sync/shared: threads share a counter and a channel through owned
// handles, with no unsafe in the caller (book 5.13).
// expect-out: 4000 ok
use[std::io];
use[std::thread];
use[std::sync::shared];
use[Counter, Chan, Shared, counter_new, chan_new, shared_new from std::sync::shared];

isolated func inc[x: i64] return[i64] { return x + 1; }

func body[] return[i64!shared::SharedError] {
    expr n = counter_new[0]?;
    expr c1 = n.clone[];
    expr c2 = n.clone[];
    expr c3 = n.clone[];
    expr c4 = n.clone[];
    expr t1 = thread::spawn[closure[move[c1]][] { over[i = 0 until 1000] { c1.add[1]; }; c1.drop[]; }];
    expr t2 = thread::spawn[closure[move[c2]][] { over[i = 0 until 1000] { c2.add[1]; }; c2.drop[]; }];
    expr t3 = thread::spawn[closure[move[c3]][] { over[i = 0 until 1000] { c3.add[1]; }; c3.drop[]; }];
    expr t4 = thread::spawn[closure[move[c4]][] { over[i = 0 until 1000] { c4.add[1]; }; c4.drop[]; }];
    thread::join[t1]; thread::join[t2]; thread::join[t3]; thread::join[t4];
    io::print[n.get[], " "];
    n.drop[];

    expr ch = chan_new[i64][4]?;
    expr tx = ch.clone[];
    expr prod = thread::spawn[closure[move[tx]][] {
        over[i = 1 until 11] { tx.send[i]; };
        tx.close[];
        tx.drop[];
    }];
    mut sum: i64 = 0;
    limit {
        match ch.recv[] {
            Ok[v] => { set sum += v; },
            Err[e] => { break; },
        };
    };
    thread::join[prod];
    ch.drop[];
    expr cell = shared_new[i64][10]?;
    expr cc1 = cell.clone[];
    expr cc2 = cell.clone[];
    expr u1 = thread::spawn[closure[move[cc1]][] { over[i = 0 until 500] { cc1.update[inc]; }; cc1.drop[]; }];
    expr u2 = thread::spawn[closure[move[cc2]][] { over[i = 0 until 500] { cc2.update[inc]; }; cc2.drop[]; }];
    thread::join[u1]; thread::join[u2];
    expr total = cell.get[];
    cell.drop[];
    if[sum == 55 && total == 1010] {
        io::print["ok\n"];
    };
    return Ok[0];
}

func main[] {
    match body[] {
        Ok[v] => {},
        Err[e] => { io::print["failed\n"]; },
    };
}
