/*
 * rustc-perf runtime-benchmarks/raytracer: 400x200, 100 samples per pixel,
 * over the same scene (4 large spheres plus the one small sphere the
 * constant "random" disc admits). f32 throughout like the Rust code. Rust
 * dispatches materials and models through `dyn` trait objects; here a
 * material is a tag and the scene a vector of spheres, which is what the
 * Rust optimizer devirtualises the Vec<Box<dyn Model>> loop into anyway.
 */
use[std::io];
use[std::time];
use[std::core::math];
use[std::alloc::heap];
use[vector_new from std::collections::vector];
use[vector from std::collections::vector];

const RUNS: i64       = 4;
const WARM: i64       = 1;
const WIDTH: i64      = 400;
const HEIGHT: i64     = 200;
const NSAMPLES: i64   = 100;
const T_MIN: f32      = 0.0001;
const LAMBERTIAN: i64 = 0;
const METAL: i64      = 1;
const DIELECTRIC: i64 = 2;

store V3 {
    mut x: f32;
    mut y: f32;
    mut z: f32;
}

store Sphere {
    mut center: V3;
    mut radius: f32;
    mut kind:   i64;
    mut albedo: V3;
    mut param:  f32; // fuzz (metal) or index (dielectric)
}

store Camera {
    mut origin: V3;
    mut u:      V3;
    mut v:      V3;
    mut llc:    V3;
    mut horiz:  V3;
    mut vert:   V3;
    mut lens:   f32;
}

store Hit {
    mut t:      f32;
    mut p:      V3;
    mut normal: V3;
    mut s:      i64; // sphere index
}

func v3[x: f32, y: f32, z: f32] return[V3] {
    return V3[x = x, y = y, z = z];
}

func add[a: V3, b: V3] return[V3] {
    return V3[x = a.x + b.x, y = a.y + b.y, z = a.z + b.z];
}

func sub[a: V3, b: V3] return[V3] {
    return V3[x = a.x - b.x, y = a.y - b.y, z = a.z - b.z];
}

func mul[a: V3, b: V3] return[V3] {
    return V3[x = a.x * b.x, y = a.y * b.y, z = a.z * b.z];
}

func scale[k: f32, a: V3] return[V3] {
    return V3[x = k * a.x, y = k * a.y, z = k * a.z];
}

func neg[a: V3] return[V3] {
    return V3[x = 0.0 - a.x, y = 0.0 - a.y, z = 0.0 - a.z];
}

func dot[a: V3, b: V3] return[f32] {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

func cross[a: V3, b: V3] return[V3] {
    return V3[x = a.y * b.z - a.z * b.y, y = 0.0 - (a.x * b.z - a.z * b.x), z = a.x * b.y - a.y * b.x];
}

func sqrtf[x: f32] return[f32] {
    return math::sqrt[x as f64] as f32;
}

func length[a: V3] return[f32] {
    return sqrtf[dot[a, a]];
}

func divs[a: V3, r: f32] return[V3] {
    return scale[1.0 / r, a];
}

func unit[a: V3] return[V3] {
    return divs[a, length[a]];
}

func reflect[v: V3, n: V3] return[V3] {
    return sub[v, scale[2.0 * dot[v, n], n]];
}

func camera_new[lookfrom: V3, lookat: V3, vup: V3, vfov: f32, aspect: f32, aperture: f32, focus: f32] return[Camera] {
    expr theta = vfov * 3.14159265 / 180.0;
    expr hh    = math::tan[(theta / 2.0) as f64] as f32;
    expr hw    = aspect * hh;
    expr w     = unit[sub[lookfrom, lookat]];
    expr u     = unit[cross[vup, w]];
    expr v     = cross[w, u];
    return Camera[
        origin = lookfrom,
        u = u,
        v = v,
        llc = sub[lookfrom, scale[focus, add[add[scale[hw, u], scale[hh, v]], w]]],
        horiz = scale[focus * 2.0 * hw, u],
        vert = scale[focus * 2.0 * hh, v],
        lens = aperture / 2.0,
    ];
}

func hit_sphere[s: Sphere, o: V3, d: V3, h: noescape ptr[Hit]] return[bool] {
    expr oc   = sub[o, s.center];
    expr a    = dot[d, d];
    expr hb   = dot[oc, d];
    expr c    = dot[oc, oc] - s.radius * s.radius;
    expr disc = hb * hb - a * c;
    if[disc > 0.0] {
        expr t1 = (0.0 - hb - sqrtf[disc]) / a;
        if[t1 >= T_MIN] {
            expr p       = add[o, scale[t1, d]];
            set h.t      = t1;
            set h.p      = p;
            set h.normal = divs[sub[p, s.center], s.radius];
            return true;
        };
        expr t2 = (0.0 - hb + sqrtf[disc]) / a;
        if[t2 >= T_MIN] {
            expr p       = add[o, scale[t2, d]];
            set h.t      = t2;
            set h.p      = p;
            set h.normal = divs[sub[p, s.center], s.radius];
            return true;
        };
    };
    return false;
}

func hit_world[w: vector[Sphere], o: V3, d: V3, best: noescape ptr[Hit]] return[bool] {
    mut any = false;
    mut h   = Hit[t = 0.0, p = v3[0.0, 0.0, 0.0], normal = v3[0.0, 0.0, 0.0], s = 0];
    over[i = 0 until w.count[]] {
        if[hit_sphere[w.get[i], o, d, addr[h]]] {
            if[!any || h.t < best.t] {
                set best.t      = h.t;
                set best.p      = h.p;
                set best.normal = h.normal;
                set best.s      = i;
                set any         = true;
            };
        };
    };
    return any;
}

func color[w: vector[Sphere], o0: V3, d0: V3] return[V3] {
    expr white   = v3[1.0, 1.0, 1.0];
    expr sky     = add[scale[0.3, v3[0.5, 0.7, 1.0]], scale[0.7, white]];
    expr rsphere = v3[0.5, 0.5, 0.5];
    mut att      = white;
    mut o        = o0;
    mut d        = d0;
    mut depth    = 0;
    mut h        = Hit[t = 0.0, p = v3[0.0, 0.0, 0.0], normal = v3[0.0, 0.0, 0.0], s = 0];
    limit[hit_world[w, o, d, addr[h]]] {
        expr s = w.get[h.s];
        if[s.kind == LAMBERTIAN] {
            set att     = mul[att, s.albedo];
            expr target = add[add[h.p, h.normal], rsphere];
            set o       = h.p;
            set d       = sub[target, h.p];
        } elif[s.kind == METAL] {
            set att = mul[att, s.albedo];
            expr nd = add[reflect[d, h.normal], scale[s.param, rsphere]];
            if[dot[nd, h.normal] <= 0.0] {
                break;
            };
            set o = h.p;
            set d = nd;
        } else {
            // Dielectric: computes the refraction and discards it, then reflects
            mut on = h.normal;
            mut ni = 1.0 / s.param;
            if[dot[d, h.normal] > 0.0] {
                set on = neg[h.normal];
                set ni = s.param;
            };
            expr uv   = unit[d];
            expr dt   = dot[uv, on];
            expr disc = 1.0 - ni * ni * (1.0 - dt * dt);
            if[disc > 0.0] {
                expr refr = sub[scale[ni, sub[uv, scale[dt, on]]], scale[sqrtf[disc], on]];
            };
            set att = mul[att, white];
            set o   = h.p;
            set d   = reflect[d, h.normal];
        };
        set depth += 1;
        if[depth >= 50] {
            break;
        };
    };
    expr sun = unit[v3[1.0, 1.0, 1.0]];
    expr ud  = unit[d];
    if[dot[sun, ud] >= math::cos[5.0 * 3.14159265 / 180.0] as f32] {
        return mul[v3[5.0, 5.0, 3.0], att];
    };
    expr t = 0.5 * (ud.y + 1.0);
    return mul[add[scale[1.0 - t, white], scale[t, sky]], att];
}

func to_u8[f: f32] return[i64] {
    if[f < 0.0] {
        return 0;
    };
    if[f >= 1.0] {
        return 255;
    };
    return (f * 255.9) as i64;
}

func render[w: vector[Sphere], cam: Camera] return[i64] {
    mut sum: i64 = 0;
    expr disc    = scale[cam.lens, v3[0.5, 0.5, 0.0]];
    over[y = 0 until HEIGHT] {
        expr j = HEIGHT - 1 - y;
        over[i = 0 until WIDTH] {
            mut col = v3[0.0, 0.0, 0.0];
            over[k = 0 until NSAMPLES] {
                expr u  = ((i as f32) + 0.5) / (WIDTH as f32);
                expr v  = ((j as f32) + 0.5) / (HEIGHT as f32);
                expr o  = add[add[cam.origin, scale[disc.x, cam.u]], scale[disc.y, cam.v]];
                expr dd = sub[add[add[cam.llc, scale[u, cam.horiz]], scale[v, cam.vert]], o];
                set col = add[col, color[w, o, dd]];
            };
            set col = divs[col, NSAMPLES as f32];
            set sum = sum + to_u8[sqrtf[col.x]] + to_u8[sqrtf[col.y]] + to_u8[sqrtf[col.z]];
        };
    };
    return sum;
}

func sphere[c: V3, r: f32, kind: i64, albedo: V3, param: f32] return[Sphere] {
    return Sphere[center = c, radius = r, kind = kind, albedo = albedo, param = param];
}

func main[] {
    mut w = vector_new[Sphere][heap::default_allocator[]];
    w.push[sphere[v3[0.0, 0.0, 0.0 - 1000.0], 1000.0, LAMBERTIAN, v3[1.0, 0.6, 0.5], 0.0]];
    w.push[sphere[v3[0.0 - 4.0, 0.0, 2.0], 2.0, LAMBERTIAN, v3[0.6, 0.2, 0.2], 0.0]];
    w.push[sphere[v3[0.0, 0.0, 2.0], 2.0, DIELECTRIC, v3[0.0, 0.0, 0.0], 1.5]];
    w.push[sphere[v3[4.0, 0.0, 2.0], 2.0, METAL, v3[0.85, 0.9, 0.7], 0.0]];
    over[n = 0 until 500] {
        expr r: f32 = 0.4;
        expr pos    = add[scale[20.0, v3[0.5, 0.5, 0.0]], v3[0.0, 0.0, r]];
        mut ok      = true;
        over[k = 0 until w.count[]] {
            expr s = w.get[k];
            if[length[sub[s.center, pos]] < s.radius + r] {
                set ok = false;
            };
        };
        if[ok] {
            w.push[sphere[pos, r, LAMBERTIAN, v3[0.5, 0.5, 0.5], 0.0]];
        };
    };
    expr lookfrom = v3[20.0 * (math::cos[0.47] as f32), 20.0 * (math::sin[0.47] as f32), 3.0];
    expr lookat   = v3[0.0, 0.0, 1.0];
    expr cam = camera_new[
        lookfrom,
        lookat,
        v3[0.0, 0.0, 1.0],
        20.0,
        (WIDTH as f32) / (HEIGHT as f32),
        0.3,
        length[sub[lookfrom, lookat]],
    ];
    over[it = 0 until RUNS] {
        expr t0  = time::nanos[];
        expr sum = render[w, cam];
        expr ns  = time::nanos[] - t0;
        if[it >= WARM] {
            io::print["raytracer ", ns, " ", sum, " ", w.count[], "\n"];
        };
    };
}
