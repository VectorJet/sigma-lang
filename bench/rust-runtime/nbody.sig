// rustc-perf runtime-benchmarks/nbody (nbody_5k): 5000 bodies, 10 steps of
// the all-pairs force computation. Structure follows nbody.rs: positions,
// velocities and masses in separate vectors, each step builds new ones.
use[std::io];
use[std::time];
use[std::alloc::heap];
use[std::alloc::allocator];
use[vector_new from std::collections::vector];
use[vector from std::collections::vector];

const G: f64        = 0.0000000000667;
const TIMESTEP: f64 = 0.25;

store Position {
    mut x: f64;
    mut y: f64;
    mut z: f64;
}

store Velocity {
    mut dx: f64;
    mut dy: f64;
    mut dz: f64;
}

store Bodies {
    mut poss:   vector[Position];
    mut vels:   vector[Velocity];
    mut masses: vector[f64];
}

func init[a: allocator::allocator, count: i64] return[Bodies] {
    mut poss   = vector_new[Position][a];
    mut vels   = vector_new[Velocity][a];
    mut masses = vector_new[f64][a];
    over[n = 0 until count] {
        expr i = n as f64;
        poss.push[Position[x = 100.0 * (i * 0.1), y = 200.0 * (i * 0.1), z = 300.0 * (i * 0.1)]];
        vels.push[Velocity[dx = 400.0 + i, dy = 500.0 + i, dz = 600.0 + i]];
        masses.push[10000000.0 * (i + 100.2)];
    };
    return Bodies[poss = poss, vels = vels, masses = masses];
}

func compute_forces[a: allocator::allocator, bs: Bodies] return[Bodies] {
    expr n   = bs.poss.count[];
    mut accs = vector_new[Velocity][a];
    over[i = 0 until n] {
        expr p = bs.poss.get[i];
        expr m = bs.masses.get[i];
        mut fx = 0.0;
        mut fy = 0.0;
        mut fz = 0.0;
        over[j = 0 until n] {
            expr o  = bs.poss.get[j];
            expr dx = p.x - o.x;
            expr dy = p.y - o.y;
            expr dz = p.z - o.z;
            expr d  = dx * dx + dy * dy + dz * dz;
            expr f  = G * m * bs.masses.get[j] / d;
            set fx  = fx + f * dx / d;
            set fy  = fy + f * dy / d;
            set fz  = fz + f * dz / d;
        };
        accs.push[Velocity[dx = fx / m, dy = fy / m, dz = fz / m]];
    };
    mut poss = vector_new[Position][a];
    mut vels = vector_new[Velocity][a];
    over[i = 0 until n] {
        expr p = bs.poss.get[i];
        expr v = bs.vels.get[i];
        expr c = accs.get[i];
        poss.push[Position[x = p.x + v.dx * TIMESTEP, y = p.y + v.dy * TIMESTEP, z = p.z + v.dz * TIMESTEP]];
        vels.push[Velocity[dx = v.dx + c.dx * TIMESTEP, dy = v.dy + c.dy * TIMESTEP, dz = v.dz + c.dz * TIMESTEP]];
    };
    accs.deinit[];
    bs.poss.deinit[];
    bs.vels.deinit[];
    return Bodies[poss = poss, vels = vels, masses = bs.masses];
}

func main[] {
    expr a = heap::default_allocator[];
    over[it = 0 until 4] {
        mut bs  = init[a, 5000];
        expr t0 = time::nanos[];
        over[s = 0 until 10] {
            set bs = compute_forces[a, bs];
        };
        expr ns = time::nanos[] - t0;
        if[it >= 1] {
            io::print["nbody_5k ", ns, " ", bs.poss.get[4999].x, "\n"];
        };
        bs.poss.deinit[];
        bs.vels.deinit[];
        bs.masses.deinit[];
    };
}
