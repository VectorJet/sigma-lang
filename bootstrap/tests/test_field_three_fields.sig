// expect-out-raw: 2030

use[std.io];

store[vec3] {
    var[x];
    var[y];
    var[z];
}

declare func[main]() return[void] {
    expr[v] = vec3[x = 10, y = 20, z = 30];
    expr[vy] = v.y;
    expr[vz] = v.z;
    op io.out[int][vy];
    op io.out[int][vz];
}
