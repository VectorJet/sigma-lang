/*
 * features/enums/lower — enum ABI lowering, separate from general sum types.
 *
 * Payloadless enums use their declared/inferred integer backing type. Enums
 * with payloads retain the tagged union record layout.
 */

use[buf_cstr from rt];
use[ty_sig from sigma::compiler::infrastructure::types::database];
use[enum_abi_profile, enum_decl_for_type, enum_scalar_type from sigma::compiler::features::enums::model];
use[gget_G_types from sigma::compiler::core::hooks];
use[gen_union_type_record from sigma::compiler::core::hooks];

export func gen_enum_type[t: i64] {
    expr decl = enum_decl_for_type[t];
    if[enum_abi_profile[decl] == 1] {
        gen_enum_scalar_type[t];
    } else {
        gen_enum_tagged_type[t];
    };
}

export func gen_enum_scalar_type[t: i64] {
    expr repr = enum_scalar_type[t];
    buf_cstr[gget_G_types[], "type "];
    buf_cstr[gget_G_types[], ty_sig[t]];
    buf_cstr[gget_G_types[], " = "];
    buf_cstr[gget_G_types[], ty_sig[repr]];
    buf_cstr[gget_G_types[], ";\n"];
}

export func gen_enum_tagged_type[t: i64] {
    gen_union_type_record[t];
}
