// Stress test (generated): 40 aliased imports fill alias_table to its
// exact 40-entry cap (128-bucket open-addressed hash table, linear
// probing). Every alias is resolved through the hash table by op-stmt
// (even) and eval-stmt (odd) set_tag dispatch, expression-level
// get_tag calls (expr[vXX] = aXX.get_tag[]), and alias field reads
// (expr[fXX] = aXX[tag]). Each store holds a DISTINCT value (1000+i),
// so the printed values + checksum prove each expr-level call and
// field read resolved to its OWN store — a regression of the old
// global op-name match would emit every call to m00's op and fail.
// expect-out-raw: 1000,1000,1001,1001,1002,1002,1003,1003,1004,1004,1005,1005,1006,1006,1007,1007,1008,1008,1009,1009,1010,1010,1011,1011,1012,1012,1013,1013,1014,1014,1015,1015,1016,1016,1017,1017,1018,1018,1019,1019,1020,1020,1021,1021,1022,1022,1023,1023,1024,1024,1025,1025,1026,1026,1027,1027,1028,1028,1029,1029,1030,1030,1031,1031,1032,1032,1033,1033,1034,1034,1035,1035,1036,1036,1037,1037,1038,1038,1039,1039,81560\n

use[std.io];
use[aliasmods.m00 as a00];
use[aliasmods.m01 as a01];
use[aliasmods.m02 as a02];
use[aliasmods.m03 as a03];
use[aliasmods.m04 as a04];
use[aliasmods.m05 as a05];
use[aliasmods.m06 as a06];
use[aliasmods.m07 as a07];
use[aliasmods.m08 as a08];
use[aliasmods.m09 as a09];
use[aliasmods.m10 as a10];
use[aliasmods.m11 as a11];
use[aliasmods.m12 as a12];
use[aliasmods.m13 as a13];
use[aliasmods.m14 as a14];
use[aliasmods.m15 as a15];
use[aliasmods.m16 as a16];
use[aliasmods.m17 as a17];
use[aliasmods.m18 as a18];
use[aliasmods.m19 as a19];
use[aliasmods.m20 as a20];
use[aliasmods.m21 as a21];
use[aliasmods.m22 as a22];
use[aliasmods.m23 as a23];
use[aliasmods.m24 as a24];
use[aliasmods.m25 as a25];
use[aliasmods.m26 as a26];
use[aliasmods.m27 as a27];
use[aliasmods.m28 as a28];
use[aliasmods.m29 as a29];
use[aliasmods.m30 as a30];
use[aliasmods.m31 as a31];
use[aliasmods.m32 as a32];
use[aliasmods.m33 as a33];
use[aliasmods.m34 as a34];
use[aliasmods.m35 as a35];
use[aliasmods.m36 as a36];
use[aliasmods.m37 as a37];
use[aliasmods.m38 as a38];
use[aliasmods.m39 as a39];

store[m00] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1000;
    };
    declare op[get_tag()] = tag;
}
store[m01] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1001;
    };
    declare op[get_tag()] = tag;
}
store[m02] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1002;
    };
    declare op[get_tag()] = tag;
}
store[m03] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1003;
    };
    declare op[get_tag()] = tag;
}
store[m04] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1004;
    };
    declare op[get_tag()] = tag;
}
store[m05] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1005;
    };
    declare op[get_tag()] = tag;
}
store[m06] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1006;
    };
    declare op[get_tag()] = tag;
}
store[m07] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1007;
    };
    declare op[get_tag()] = tag;
}
store[m08] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1008;
    };
    declare op[get_tag()] = tag;
}
store[m09] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1009;
    };
    declare op[get_tag()] = tag;
}
store[m10] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1010;
    };
    declare op[get_tag()] = tag;
}
store[m11] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1011;
    };
    declare op[get_tag()] = tag;
}
store[m12] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1012;
    };
    declare op[get_tag()] = tag;
}
store[m13] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1013;
    };
    declare op[get_tag()] = tag;
}
store[m14] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1014;
    };
    declare op[get_tag()] = tag;
}
store[m15] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1015;
    };
    declare op[get_tag()] = tag;
}
store[m16] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1016;
    };
    declare op[get_tag()] = tag;
}
store[m17] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1017;
    };
    declare op[get_tag()] = tag;
}
store[m18] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1018;
    };
    declare op[get_tag()] = tag;
}
store[m19] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1019;
    };
    declare op[get_tag()] = tag;
}
store[m20] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1020;
    };
    declare op[get_tag()] = tag;
}
store[m21] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1021;
    };
    declare op[get_tag()] = tag;
}
store[m22] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1022;
    };
    declare op[get_tag()] = tag;
}
store[m23] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1023;
    };
    declare op[get_tag()] = tag;
}
store[m24] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1024;
    };
    declare op[get_tag()] = tag;
}
store[m25] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1025;
    };
    declare op[get_tag()] = tag;
}
store[m26] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1026;
    };
    declare op[get_tag()] = tag;
}
store[m27] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1027;
    };
    declare op[get_tag()] = tag;
}
store[m28] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1028;
    };
    declare op[get_tag()] = tag;
}
store[m29] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1029;
    };
    declare op[get_tag()] = tag;
}
store[m30] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1030;
    };
    declare op[get_tag()] = tag;
}
store[m31] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1031;
    };
    declare op[get_tag()] = tag;
}
store[m32] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1032;
    };
    declare op[get_tag()] = tag;
}
store[m33] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1033;
    };
    declare op[get_tag()] = tag;
}
store[m34] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1034;
    };
    declare op[get_tag()] = tag;
}
store[m35] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1035;
    };
    declare op[get_tag()] = tag;
}
store[m36] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1036;
    };
    declare op[get_tag()] = tag;
}
store[m37] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1037;
    };
    declare op[get_tag()] = tag;
}
store[m38] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1038;
    };
    declare op[get_tag()] = tag;
}
store[m39] {
    var[tag];
    declare op[set_tag()] {
        op set[tag] = 1039;
    };
    declare op[get_tag()] = tag;
}

declare func[main()] return[void] {
    op a00.set_tag[];
    eval a01.set_tag[];
    op a02.set_tag[];
    eval a03.set_tag[];
    op a04.set_tag[];
    eval a05.set_tag[];
    op a06.set_tag[];
    eval a07.set_tag[];
    op a08.set_tag[];
    eval a09.set_tag[];
    op a10.set_tag[];
    eval a11.set_tag[];
    op a12.set_tag[];
    eval a13.set_tag[];
    op a14.set_tag[];
    eval a15.set_tag[];
    op a16.set_tag[];
    eval a17.set_tag[];
    op a18.set_tag[];
    eval a19.set_tag[];
    op a20.set_tag[];
    eval a21.set_tag[];
    op a22.set_tag[];
    eval a23.set_tag[];
    op a24.set_tag[];
    eval a25.set_tag[];
    op a26.set_tag[];
    eval a27.set_tag[];
    op a28.set_tag[];
    eval a29.set_tag[];
    op a30.set_tag[];
    eval a31.set_tag[];
    op a32.set_tag[];
    eval a33.set_tag[];
    op a34.set_tag[];
    eval a35.set_tag[];
    op a36.set_tag[];
    eval a37.set_tag[];
    op a38.set_tag[];
    eval a39.set_tag[];
    expr[v00] = a00.get_tag[];
    expr[v01] = a01.get_tag[];
    expr[v02] = a02.get_tag[];
    expr[v03] = a03.get_tag[];
    expr[v04] = a04.get_tag[];
    expr[v05] = a05.get_tag[];
    expr[v06] = a06.get_tag[];
    expr[v07] = a07.get_tag[];
    expr[v08] = a08.get_tag[];
    expr[v09] = a09.get_tag[];
    expr[v10] = a10.get_tag[];
    expr[v11] = a11.get_tag[];
    expr[v12] = a12.get_tag[];
    expr[v13] = a13.get_tag[];
    expr[v14] = a14.get_tag[];
    expr[v15] = a15.get_tag[];
    expr[v16] = a16.get_tag[];
    expr[v17] = a17.get_tag[];
    expr[v18] = a18.get_tag[];
    expr[v19] = a19.get_tag[];
    expr[v20] = a20.get_tag[];
    expr[v21] = a21.get_tag[];
    expr[v22] = a22.get_tag[];
    expr[v23] = a23.get_tag[];
    expr[v24] = a24.get_tag[];
    expr[v25] = a25.get_tag[];
    expr[v26] = a26.get_tag[];
    expr[v27] = a27.get_tag[];
    expr[v28] = a28.get_tag[];
    expr[v29] = a29.get_tag[];
    expr[v30] = a30.get_tag[];
    expr[v31] = a31.get_tag[];
    expr[v32] = a32.get_tag[];
    expr[v33] = a33.get_tag[];
    expr[v34] = a34.get_tag[];
    expr[v35] = a35.get_tag[];
    expr[v36] = a36.get_tag[];
    expr[v37] = a37.get_tag[];
    expr[v38] = a38.get_tag[];
    expr[v39] = a39.get_tag[];
    expr[f00] = a00[tag];
    expr[f01] = a01[tag];
    expr[f02] = a02[tag];
    expr[f03] = a03[tag];
    expr[f04] = a04[tag];
    expr[f05] = a05[tag];
    expr[f06] = a06[tag];
    expr[f07] = a07[tag];
    expr[f08] = a08[tag];
    expr[f09] = a09[tag];
    expr[f10] = a10[tag];
    expr[f11] = a11[tag];
    expr[f12] = a12[tag];
    expr[f13] = a13[tag];
    expr[f14] = a14[tag];
    expr[f15] = a15[tag];
    expr[f16] = a16[tag];
    expr[f17] = a17[tag];
    expr[f18] = a18[tag];
    expr[f19] = a19[tag];
    expr[f20] = a20[tag];
    expr[f21] = a21[tag];
    expr[f22] = a22[tag];
    expr[f23] = a23[tag];
    expr[f24] = a24[tag];
    expr[f25] = a25[tag];
    expr[f26] = a26[tag];
    expr[f27] = a27[tag];
    expr[f28] = a28[tag];
    expr[f29] = a29[tag];
    expr[f30] = a30[tag];
    expr[f31] = a31[tag];
    expr[f32] = a32[tag];
    expr[f33] = a33[tag];
    expr[f34] = a34[tag];
    expr[f35] = a35[tag];
    expr[f36] = a36[tag];
    expr[f37] = a37[tag];
    expr[f38] = a38[tag];
    expr[f39] = a39[tag];
    op io.out[int][v00];
    op io.out[str][","];
    op io.out[int][f00];
    op io.out[str][","];
    op io.out[int][v01];
    op io.out[str][","];
    op io.out[int][f01];
    op io.out[str][","];
    op io.out[int][v02];
    op io.out[str][","];
    op io.out[int][f02];
    op io.out[str][","];
    op io.out[int][v03];
    op io.out[str][","];
    op io.out[int][f03];
    op io.out[str][","];
    op io.out[int][v04];
    op io.out[str][","];
    op io.out[int][f04];
    op io.out[str][","];
    op io.out[int][v05];
    op io.out[str][","];
    op io.out[int][f05];
    op io.out[str][","];
    op io.out[int][v06];
    op io.out[str][","];
    op io.out[int][f06];
    op io.out[str][","];
    op io.out[int][v07];
    op io.out[str][","];
    op io.out[int][f07];
    op io.out[str][","];
    op io.out[int][v08];
    op io.out[str][","];
    op io.out[int][f08];
    op io.out[str][","];
    op io.out[int][v09];
    op io.out[str][","];
    op io.out[int][f09];
    op io.out[str][","];
    op io.out[int][v10];
    op io.out[str][","];
    op io.out[int][f10];
    op io.out[str][","];
    op io.out[int][v11];
    op io.out[str][","];
    op io.out[int][f11];
    op io.out[str][","];
    op io.out[int][v12];
    op io.out[str][","];
    op io.out[int][f12];
    op io.out[str][","];
    op io.out[int][v13];
    op io.out[str][","];
    op io.out[int][f13];
    op io.out[str][","];
    op io.out[int][v14];
    op io.out[str][","];
    op io.out[int][f14];
    op io.out[str][","];
    op io.out[int][v15];
    op io.out[str][","];
    op io.out[int][f15];
    op io.out[str][","];
    op io.out[int][v16];
    op io.out[str][","];
    op io.out[int][f16];
    op io.out[str][","];
    op io.out[int][v17];
    op io.out[str][","];
    op io.out[int][f17];
    op io.out[str][","];
    op io.out[int][v18];
    op io.out[str][","];
    op io.out[int][f18];
    op io.out[str][","];
    op io.out[int][v19];
    op io.out[str][","];
    op io.out[int][f19];
    op io.out[str][","];
    op io.out[int][v20];
    op io.out[str][","];
    op io.out[int][f20];
    op io.out[str][","];
    op io.out[int][v21];
    op io.out[str][","];
    op io.out[int][f21];
    op io.out[str][","];
    op io.out[int][v22];
    op io.out[str][","];
    op io.out[int][f22];
    op io.out[str][","];
    op io.out[int][v23];
    op io.out[str][","];
    op io.out[int][f23];
    op io.out[str][","];
    op io.out[int][v24];
    op io.out[str][","];
    op io.out[int][f24];
    op io.out[str][","];
    op io.out[int][v25];
    op io.out[str][","];
    op io.out[int][f25];
    op io.out[str][","];
    op io.out[int][v26];
    op io.out[str][","];
    op io.out[int][f26];
    op io.out[str][","];
    op io.out[int][v27];
    op io.out[str][","];
    op io.out[int][f27];
    op io.out[str][","];
    op io.out[int][v28];
    op io.out[str][","];
    op io.out[int][f28];
    op io.out[str][","];
    op io.out[int][v29];
    op io.out[str][","];
    op io.out[int][f29];
    op io.out[str][","];
    op io.out[int][v30];
    op io.out[str][","];
    op io.out[int][f30];
    op io.out[str][","];
    op io.out[int][v31];
    op io.out[str][","];
    op io.out[int][f31];
    op io.out[str][","];
    op io.out[int][v32];
    op io.out[str][","];
    op io.out[int][f32];
    op io.out[str][","];
    op io.out[int][v33];
    op io.out[str][","];
    op io.out[int][f33];
    op io.out[str][","];
    op io.out[int][v34];
    op io.out[str][","];
    op io.out[int][f34];
    op io.out[str][","];
    op io.out[int][v35];
    op io.out[str][","];
    op io.out[int][f35];
    op io.out[str][","];
    op io.out[int][v36];
    op io.out[str][","];
    op io.out[int][f36];
    op io.out[str][","];
    op io.out[int][v37];
    op io.out[str][","];
    op io.out[int][f37];
    op io.out[str][","];
    op io.out[int][v38];
    op io.out[str][","];
    op io.out[int][f38];
    op io.out[str][","];
    op io.out[int][v39];
    op io.out[str][","];
    op io.out[int][f39];
    op io.out[str][","];
    expr[s] = 0;
    expr[s] = s + v00 + f00;
    expr[s] = s + v01 + f01;
    expr[s] = s + v02 + f02;
    expr[s] = s + v03 + f03;
    expr[s] = s + v04 + f04;
    expr[s] = s + v05 + f05;
    expr[s] = s + v06 + f06;
    expr[s] = s + v07 + f07;
    expr[s] = s + v08 + f08;
    expr[s] = s + v09 + f09;
    expr[s] = s + v10 + f10;
    expr[s] = s + v11 + f11;
    expr[s] = s + v12 + f12;
    expr[s] = s + v13 + f13;
    expr[s] = s + v14 + f14;
    expr[s] = s + v15 + f15;
    expr[s] = s + v16 + f16;
    expr[s] = s + v17 + f17;
    expr[s] = s + v18 + f18;
    expr[s] = s + v19 + f19;
    expr[s] = s + v20 + f20;
    expr[s] = s + v21 + f21;
    expr[s] = s + v22 + f22;
    expr[s] = s + v23 + f23;
    expr[s] = s + v24 + f24;
    expr[s] = s + v25 + f25;
    expr[s] = s + v26 + f26;
    expr[s] = s + v27 + f27;
    expr[s] = s + v28 + f28;
    expr[s] = s + v29 + f29;
    expr[s] = s + v30 + f30;
    expr[s] = s + v31 + f31;
    expr[s] = s + v32 + f32;
    expr[s] = s + v33 + f33;
    expr[s] = s + v34 + f34;
    expr[s] = s + v35 + f35;
    expr[s] = s + v36 + f36;
    expr[s] = s + v37 + f37;
    expr[s] = s + v38 + f38;
    expr[s] = s + v39 + f39;
    op io.out[int][s];
    op io.out[str]["\n"];
}
