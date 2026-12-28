// sort own|std N: see sort.c. std is sort_unstable.
use std::time::Instant;

fn quick(a: &mut [i64], mut lo: usize, mut hi: usize) {
    while hi - lo > 16 {
        let (x, y, z) = (a[lo], a[lo + (hi - lo) / 2], a[hi - 1]);
        let p = if x < y { if y < z { y } else if x < z { z } else { x } }
                else if x < z { x } else if y < z { z } else { y };
        let (mut i, mut j) = (lo as isize, hi as isize - 1);
        while i <= j {
            while a[i as usize] < p { i += 1 }
            while a[j as usize] > p { j -= 1 }
            if i <= j {
                a.swap(i as usize, j as usize);
                i += 1;
                j -= 1;
            }
        }
        let (i, e) = (i as usize, (j + 1) as usize);
        if e - lo < hi - i { quick(a, lo, e); lo = i } else { quick(a, i, hi); hi = e }
    }
    for i in lo + 1..hi {
        let v = a[i];
        let mut j = i;
        while j > lo && a[j - 1] > v { a[j] = a[j - 1]; j -= 1 }
        a[j] = v;
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let n: usize = args[2].parse().unwrap();
    let mut s = 7u64;
    let mut a: Vec<i64> = (0..n).map(|_| {
        s = s.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = s;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        ((z ^ (z >> 31)) >> 1) as i64
    }).collect();
    let t0 = Instant::now();
    if args[1] == "own" { quick(&mut a, 0, n) } else { a.sort_unstable() }
    let ns = t0.elapsed().as_nanos();
    assert!(a.windows(2).all(|w| w[0] <= w[1]));
    let h = a.iter().fold(0u64, |h, &v| h.wrapping_mul(31).wrapping_add(v as u64));
    println!("{} {}", ns, h >> 1);
}
