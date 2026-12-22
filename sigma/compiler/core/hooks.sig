/*
 * late-bound calls: the compiler's modules call down only (core first,
 * cli last); where a lower module needs a function of a higher one (the
 * checker of an expression calls back into a feature's checker, a lowering
 * into the statement generator) it calls the function of that name here,
 * which the higher module set at start (cli/hooks_init). Every name here is
 * the higher module's own function, same parameters, same result.
 */
use[err_cstr, fe_exit from rt];
use[sym_none, symbol from records];

func hook_unset[name: cstr] {
    err_cstr["sigc: internal error: the late-bound function "];
    err_cstr[name];
    err_cstr[" was not set (cli/hooks_init)\n"];
    fe_exit[70];
}

// ── zork::registry ──────────────────────────────────────────────────

func unset_zork_registry_load[] {
    hook_unset["zork_registry_load"];
}

mut H_zork_registry_load: func[] return[void] = unset_zork_registry_load;

public func zork_registry_load[] {
    H_zork_registry_load[];
}

public func hook_zork_registry_load[f: func[] return[void]] {
    set H_zork_registry_load = f;
}

// ── cli::main ──────────────────────────────────────────────────────────

func unset_add_icdecl[p: i64] {
    hook_unset["add_icdecl"];
}

mut H_add_icdecl: func[i64] return[void] = unset_add_icdecl;

public func add_icdecl[p: i64] {
    H_add_icdecl[p];
}

public func hook_add_icdecl[f: func[i64] return[void]] {
    set H_add_icdecl = f;
}

func unset_dir_of[path: i64] return[cstr] {
    hook_unset["dir_of"];
    return "";
}

mut H_dir_of: func[i64] return[cstr] = unset_dir_of;

public func dir_of[path: i64] return[cstr] {
    return H_dir_of[path];
}

public func hook_dir_of[f: func[i64] return[cstr]] {
    set H_dir_of = f;
}

func unset_main_internc_names[] return[i64] {
    hook_unset["main_internc_names"];
    return 0;
}

mut H_main_internc_names: func[] return[i64] = unset_main_internc_names;

public func main_internc_names[] return[i64] {
    return H_main_internc_names[];
}

public func hook_main_internc_names[f: func[] return[i64]] {
    set H_main_internc_names = f;
}

func unset_module_name_of[path: i64] return[i64] {
    hook_unset["module_name_of"];
    return 0;
}

mut H_module_name_of: func[i64] return[i64] = unset_module_name_of;

public func module_name_of[path: i64] return[i64] {
    return H_module_name_of[path];
}

public func hook_module_name_of[f: func[i64] return[i64]] {
    set H_module_name_of = f;
}

func unset_test_member_begin[] {
    hook_unset["test_member_begin"];
}

mut H_test_member_begin: func[] return[void] = unset_test_member_begin;

public func test_member_begin[] {
    H_test_member_begin[];
}

public func hook_test_member_begin[f: func[] return[void]] {
    set H_test_member_begin = f;
}

func unset_test_member_end[prog: i64, k: i64] {
    hook_unset["test_member_end"];
}

mut H_test_member_end: func[i64, i64] return[void] = unset_test_member_end;

public func test_member_end[prog: i64, k: i64] {
    H_test_member_end[prog, k];
}

public func hook_test_member_end[f: func[i64, i64] return[void]] {
    set H_test_member_end = f;
}

func unset_test_member_index[path: i64] return[i64] {
    hook_unset["test_member_index"];
    return 0;
}

mut H_test_member_index: func[i64] return[i64] = unset_test_member_index;

public func test_member_index[path: i64] return[i64] {
    return H_test_member_index[path];
}

public func hook_test_member_index[f: func[i64] return[i64]] {
    set H_test_member_index = f;
}

// ── driver::driver ─────────────────────────────────────────────────────

func unset_drv_ctx_query_int[tool: i64, name_text: cstr] return[i64] {
    hook_unset["drv_ctx_query_int"];
    return 0;
}

mut H_drv_ctx_query_int: func[i64, cstr] return[i64] = unset_drv_ctx_query_int;

public func drv_ctx_query_int[tool: i64, name_text: cstr] return[i64] {
    return H_drv_ctx_query_int[tool, name_text];
}

public func hook_drv_ctx_query_int[f: func[i64, cstr] return[i64]] {
    set H_drv_ctx_query_int = f;
}

func unset_drv_ctx_query_link[name_text: cstr, arg: i64] return[i64] {
    hook_unset["drv_ctx_query_link"];
    return 0;
}

mut H_drv_ctx_query_link: func[cstr, i64] return[i64] = unset_drv_ctx_query_link;

public func drv_ctx_query_link[name_text: cstr, arg: i64] return[i64] {
    return H_drv_ctx_query_link[name_text, arg];
}

public func hook_drv_ctx_query_link[f: func[cstr, i64] return[i64]] {
    set H_drv_ctx_query_link = f;
}

// ── driver::toml ───────────────────────────────────────────────────────

func unset_path_dir[p: i64] return[cstr] {
    hook_unset["path_dir"];
    return "";
}

mut H_path_dir: func[i64] return[cstr] = unset_path_dir;

public func path_dir[p: i64] return[cstr] {
    return H_path_dir[p];
}

public func hook_path_dir[f: func[i64] return[cstr]] {
    set H_path_dir = f;
}

func unset_proj_cwd[] return[cstr] {
    hook_unset["proj_cwd"];
    return "";
}

mut H_proj_cwd: func[] return[cstr] = unset_proj_cwd;

public func proj_cwd[] return[cstr] {
    return H_proj_cwd[];
}

public func hook_proj_cwd[f: func[] return[cstr]] {
    set H_proj_cwd = f;
}

// ── driver::unit ───────────────────────────────────────────────────────

func unset_unit_add_deplib[p: i64] {
    hook_unset["unit_add_deplib"];
}

mut H_unit_add_deplib: func[i64] return[void] = unset_unit_add_deplib;

public func unit_add_deplib[p: i64] {
    H_unit_add_deplib[p];
}

public func hook_unit_add_deplib[f: func[i64] return[void]] {
    set H_unit_add_deplib = f;
}

func unset_unit_lib_objs[v: i64] {
    hook_unset["unit_lib_objs"];
}

mut H_unit_lib_objs: func[i64] return[void] = unset_unit_lib_objs;

public func unit_lib_objs[v: i64] {
    H_unit_lib_objs[v];
}

public func hook_unit_lib_objs[f: func[i64] return[void]] {
    set H_unit_lib_objs = f;
}

func unset_unit_small[] return[i64] {
    hook_unset["unit_small"];
    return 0;
}

mut H_unit_small: func[] return[i64] = unset_unit_small;

public func unit_small[] return[i64] {
    return H_unit_small[];
}

public func hook_unit_small[f: func[] return[i64]] {
    set H_unit_small = f;
}

// ── features::asm::lower ────────────────────────────────────────────────

func unset_gget_G_dpfx[] return[cstr] {
    hook_unset["gget_G_dpfx"];
    return "";
}

mut H_gget_G_dpfx: func[] return[cstr] = unset_gget_G_dpfx;

public func gget_G_dpfx[] return[cstr] {
    return H_gget_G_dpfx[];
}

public func hook_gget_G_dpfx[f: func[] return[cstr]] {
    set H_gget_G_dpfx = f;
}

func unset_gget_G_target[] return[i64] {
    hook_unset["gget_G_target"];
    return 0;
}

mut H_gget_G_target: func[] return[i64] = unset_gget_G_target;

public func gget_G_target[] return[i64] {
    return H_gget_G_target[];
}

public func hook_gget_G_target[f: func[] return[i64]] {
    set H_gget_G_target = f;
}

// ── features::bindings::check ───────────────────────────────────────────

func unset_new_local[kind: i64, name_text: cstr, nlen: i64, t: i64, decl: i64, mutable: i64] return[ptr[symbol]] {
    hook_unset["new_local"];
    return sym_none[];
}

mut H_new_local: func[i64, cstr, i64, i64, i64, i64] return[ptr[symbol]] = unset_new_local;

public func new_local[kind: i64, name_text: cstr, nlen: i64, t: i64, decl: i64, mutable: i64] return[ptr[symbol]] {
    return H_new_local[kind, name_text, nlen, t, decl, mutable];
}

public func hook_new_local[f: func[i64, cstr, i64, i64, i64, i64] return[ptr[symbol]]] {
    set H_new_local = f;
}

// ── features::bindings::lower ───────────────────────────────────────────

func unset_declare_local[s: i64] {
    hook_unset["declare_local"];
}

mut H_declare_local: func[i64] return[void] = unset_declare_local;

public func declare_local[s: i64] {
    H_declare_local[s];
}

public func hook_declare_local[f: func[i64] return[void]] {
    set H_declare_local = f;
}

func unset_gen_copy[dst: i64, src: i64, t: i64] {
    hook_unset["gen_copy"];
}

mut H_gen_copy: func[i64, i64, i64] return[void] = unset_gen_copy;

public func gen_copy[dst: i64, src: i64, t: i64] {
    H_gen_copy[dst, src, t];
}

public func hook_gen_copy[f: func[i64, i64, i64] return[void]] {
    set H_gen_copy = f;
}

func unset_gen_set_target[t: i64] {
    hook_unset["gen_set_target"];
}

mut H_gen_set_target: func[i64] return[void] = unset_gen_set_target;

public func gen_set_target[t: i64] {
    H_gen_set_target[t];
}

public func hook_gen_set_target[f: func[i64] return[void]] {
    set H_gen_set_target = f;
}

// ── features::build::schedule ───────────────────────────────────────────

func unset_host_target[] return[cstr] {
    hook_unset["host_target"];
    return "";
}

mut H_host_target: func[] return[cstr] = unset_host_target;

public func host_target[] return[cstr] {
    return H_host_target[];
}

public func hook_host_target[f: func[] return[cstr]] {
    set H_host_target = f;
}

// ── features::closures::check ───────────────────────────────────────────

func unset_check_closure[n: i64] return[i64] {
    hook_unset["check_closure"];
    return 0;
}

mut H_check_closure: func[i64] return[i64] = unset_check_closure;

public func check_closure[n: i64] return[i64] {
    return H_check_closure[n];
}

public func hook_check_closure[f: func[i64] return[i64]] {
    set H_check_closure = f;
}

func unset_closure_outer_name[n: i64] return[i64] {
    hook_unset["closure_outer_name"];
    return 0;
}

mut H_closure_outer_name: func[i64] return[i64] = unset_closure_outer_name;

public func closure_outer_name[n: i64] return[i64] {
    return H_closure_outer_name[n];
}

public func hook_closure_outer_name[f: func[i64] return[i64]] {
    set H_closure_outer_name = f;
}

// ── features::closures::lower ───────────────────────────────────────────

func unset_capture_addr[s: ptr[symbol]] return[i64] {
    hook_unset["capture_addr"];
    return 0;
}

mut H_capture_addr: func[ptr[symbol]] return[i64] = unset_capture_addr;

public func capture_addr[s: ptr[symbol]] return[i64] {
    return H_capture_addr[s];
}

public func hook_capture_addr[f: func[ptr[symbol]] return[i64]] {
    set H_capture_addr = f;
}

func unset_gen_closure_value[n: i64] return[i64] {
    hook_unset["gen_closure_value"];
    return 0;
}

mut H_gen_closure_value: func[i64] return[i64] = unset_gen_closure_value;

public func gen_closure_value[n: i64] return[i64] {
    return H_gen_closure_value[n];
}

public func hook_gen_closure_value[f: func[i64] return[i64]] {
    set H_gen_closure_value = f;
}

func unset_ty_closure_any[] return[i64] {
    hook_unset["ty_closure_any"];
    return 0;
}

mut H_ty_closure_any: func[] return[i64] = unset_ty_closure_any;

public func ty_closure_any[] return[i64] {
    return H_ty_closure_any[];
}

public func hook_ty_closure_any[f: func[] return[i64]] {
    set H_ty_closure_any = f;
}

// ── features::closures::parse ───────────────────────────────────────────

func unset_parse_closure[] return[i64] {
    hook_unset["parse_closure"];
    return 0;
}

mut H_parse_closure: func[] return[i64] = unset_parse_closure;

public func parse_closure[] return[i64] {
    return H_parse_closure[];
}

public func hook_parse_closure[f: func[] return[i64]] {
    set H_parse_closure = f;
}

// ── features::comptime::check ───────────────────────────────────────────

func unset_eval_const[n: i64] return[i64] {
    hook_unset["eval_const"];
    return 0;
}

mut H_eval_const: func[i64] return[i64] = unset_eval_const;

public func eval_const[n: i64] return[i64] {
    return H_eval_const[n];
}

public func hook_eval_const[f: func[i64] return[i64]] {
    set H_eval_const = f;
}

func unset_gget_G_cv[] return[i64] {
    hook_unset["gget_G_cv"];
    return 0;
}

mut H_gget_G_cv: func[] return[i64] = unset_gget_G_cv;

public func gget_G_cv[] return[i64] {
    return H_gget_G_cv[];
}

public func hook_gget_G_cv[f: func[] return[i64]] {
    set H_gget_G_cv = f;
}

// ── features::comptime::eval ────────────────────────────────────────────

func unset_cte_const_now[n: i64, s: ptr[symbol]] return[i64] {
    hook_unset["cte_const_now"];
    return 0;
}

mut H_cte_const_now: func[i64, ptr[symbol]] return[i64] = unset_cte_const_now;

public func cte_const_now[n: i64, s: ptr[symbol]] return[i64] {
    return H_cte_const_now[n, s];
}

public func hook_cte_const_now[f: func[i64, ptr[symbol]] return[i64]] {
    set H_cte_const_now = f;
}

func unset_cte_defer[kind: i64, n: i64, s: ptr[symbol]] {
    hook_unset["cte_defer"];
}

mut H_cte_defer: func[i64, i64, ptr[symbol]] return[void] = unset_cte_defer;

public func cte_defer[kind: i64, n: i64, s: ptr[symbol]] {
    H_cte_defer[kind, n, s];
}

public func hook_cte_defer[f: func[i64, i64, ptr[symbol]] return[void]] {
    set H_cte_defer = f;
}

func unset_cte_eval_now[n: i64] return[i64] {
    hook_unset["cte_eval_now"];
    return 0;
}

mut H_cte_eval_now: func[i64] return[i64] = unset_cte_eval_now;

public func cte_eval_now[n: i64] return[i64] {
    return H_cte_eval_now[n];
}

public func hook_cte_eval_now[f: func[i64] return[i64]] {
    set H_cte_eval_now = f;
}

func unset_cte_generate[fn: i64, vargs: i64, prov: i64, site: i64] return[i64] {
    hook_unset["cte_generate"];
    return 0;
}

mut H_cte_generate: func[i64, i64, i64, i64] return[i64] = unset_cte_generate;

public func cte_generate[fn: i64, vargs: i64, prov: i64, site: i64] return[i64] {
    return H_cte_generate[fn, vargs, prov, site];
}

public func hook_cte_generate[f: func[i64, i64, i64, i64] return[i64]] {
    set H_cte_generate = f;
}

func unset_cte_literal[v: i64, t: i64, like: i64] return[i64] {
    hook_unset["cte_literal"];
    return 0;
}

mut H_cte_literal: func[i64, i64, i64] return[i64] = unset_cte_literal;

public func cte_literal[v: i64, t: i64, like: i64] return[i64] {
    return H_cte_literal[v, t, like];
}

public func hook_cte_literal[f: func[i64, i64, i64] return[i64]] {
    set H_cte_literal = f;
}

func unset_cte_needs[n: i64] return[i64] {
    hook_unset["cte_needs"];
    return 0;
}

mut H_cte_needs: func[i64] return[i64] = unset_cte_needs;

public func cte_needs[n: i64] return[i64] {
    return H_cte_needs[n];
}

public func hook_cte_needs[f: func[i64] return[i64]] {
    set H_cte_needs = f;
}

func unset_cte_result[] return[i64] {
    hook_unset["cte_result"];
    return 0;
}

mut H_cte_result: func[] return[i64] = unset_cte_result;

public func cte_result[] return[i64] {
    return H_cte_result[];
}

public func hook_cte_result[f: func[] return[i64]] {
    set H_cte_result = f;
}

func unset_cte_run_pending[] {
    hook_unset["cte_run_pending"];
}

mut H_cte_run_pending: func[] return[void] = unset_cte_run_pending;

public func cte_run_pending[] {
    H_cte_run_pending[];
}

public func hook_cte_run_pending[f: func[] return[void]] {
    set H_cte_run_pending = f;
}

func unset_cte_try_bool[n: i64] return[i64] {
    hook_unset["cte_try_bool"];
    return 0;
}

mut H_cte_try_bool: func[i64] return[i64] = unset_cte_try_bool;

public func cte_try_bool[n: i64] return[i64] {
    return H_cte_try_bool[n];
}

public func hook_cte_try_bool[f: func[i64] return[i64]] {
    set H_cte_try_bool = f;
}

func unset_cte_value[] return[i64] {
    hook_unset["cte_value"];
    return 0;
}

mut H_cte_value: func[] return[i64] = unset_cte_value;

public func cte_value[] return[i64] {
    return H_cte_value[];
}

public func hook_cte_value[f: func[] return[i64]] {
    set H_cte_value = f;
}

func unset_cte_value_big[] return[i64] {
    hook_unset["cte_value_big"];
    return 0;
}

mut H_cte_value_big: func[] return[i64] = unset_cte_value_big;

public func cte_value_big[] return[i64] {
    return H_cte_value_big[];
}

public func hook_cte_value_big[f: func[] return[i64]] {
    set H_cte_value_big = f;
}

func unset_cv_code_cat[v: i64] return[i64] {
    hook_unset["cv_code_cat"];
    return 0;
}

mut H_cv_code_cat: func[i64] return[i64] = unset_cv_code_cat;

public func cv_code_cat[v: i64] return[i64] {
    return H_cv_code_cat[v];
}

public func hook_cv_code_cat[f: func[i64] return[i64]] {
    set H_cv_code_cat = f;
}

func unset_cv_code_node[v: i64] return[i64] {
    hook_unset["cv_code_node"];
    return 0;
}

mut H_cv_code_node: func[i64] return[i64] = unset_cv_code_node;

public func cv_code_node[v: i64] return[i64] {
    return H_cv_code_node[v];
}

public func hook_cv_code_node[f: func[i64] return[i64]] {
    set H_cv_code_node = f;
}

// ── features::comptime::events ──────────────────────────────────────────

func unset_check_decls_value[n: i64] return[i64] {
    hook_unset["check_decls_value"];
    return 0;
}

mut H_check_decls_value: func[i64] return[i64] = unset_check_decls_value;

public func check_decls_value[n: i64] return[i64] {
    return H_check_decls_value[n];
}

public func hook_check_decls_value[f: func[i64] return[i64]] {
    set H_check_decls_value = f;
}

// ── features::comptime::generate ────────────────────────────────────────

func unset_gen_call_code[g: i64, call: i64, targs: i64, vargs: i64] return[i64] {
    hook_unset["gen_call_code"];
    return 0;
}

mut H_gen_call_code: func[i64, i64, i64, i64] return[i64] = unset_gen_call_code;

public func gen_call_code[g: i64, call: i64, targs: i64, vargs: i64] return[i64] {
    return H_gen_call_code[g, call, targs, vargs];
}

public func hook_gen_call_code[f: func[i64, i64, i64, i64] return[i64]] {
    set H_gen_call_code = f;
}

func unset_gen_callee_is_foreign[call: i64] return[i64] {
    hook_unset["gen_callee_is_foreign"];
    return 0;
}

mut H_gen_callee_is_foreign: func[i64] return[i64] = unset_gen_callee_is_foreign;

public func gen_callee_is_foreign[call: i64] return[i64] {
    return H_gen_callee_is_foreign[call];
}

public func hook_gen_callee_is_foreign[f: func[i64] return[i64]] {
    set H_gen_callee_is_foreign = f;
}

func unset_gen_callee_len[c: i64] return[i64] {
    hook_unset["gen_callee_len"];
    return 0;
}

mut H_gen_callee_len: func[i64] return[i64] = unset_gen_callee_len;

public func gen_callee_len[c: i64] return[i64] {
    return H_gen_callee_len[c];
}

public func hook_gen_callee_len[f: func[i64] return[i64]] {
    set H_gen_callee_len = f;
}

func unset_gen_callee_text[c: i64] return[i64] {
    hook_unset["gen_callee_text"];
    return 0;
}

mut H_gen_callee_text: func[i64] return[i64] = unset_gen_callee_text;

public func gen_callee_text[c: i64] return[i64] {
    return H_gen_callee_text[c];
}

public func hook_gen_callee_text[f: func[i64] return[i64]] {
    set H_gen_callee_text = f;
}

func unset_gen_catch_up[items: i64, n: i64] {
    hook_unset["gen_catch_up"];
}

mut H_gen_catch_up: func[i64, i64] return[void] = unset_gen_catch_up;

public func gen_catch_up[items: i64, n: i64] {
    H_gen_catch_up[items, n];
}

public func hook_gen_catch_up[f: func[i64, i64] return[void]] {
    set H_gen_catch_up = f;
}

func unset_gen_checking[] return[i64] {
    hook_unset["gen_checking"];
    return 0;
}

mut H_gen_checking: func[] return[i64] = unset_gen_checking;

public func gen_checking[] return[i64] {
    return H_gen_checking[];
}

public func hook_gen_checking[f: func[] return[i64]] {
    set H_gen_checking = f;
}

func unset_gen_is_generator[g: i64] return[i64] {
    hook_unset["gen_is_generator"];
    return 0;
}

mut H_gen_is_generator: func[i64] return[i64] = unset_gen_is_generator;

public func gen_is_generator[g: i64] return[i64] {
    return H_gen_is_generator[g];
}

public func hook_gen_is_generator[f: func[i64] return[i64]] {
    set H_gen_is_generator = f;
}

func unset_gen_nest[d: i64] {
    hook_unset["gen_nest"];
}

mut H_gen_nest: func[i64] return[void] = unset_gen_nest;

public func gen_nest[d: i64] {
    H_gen_nest[d];
}

public func hook_gen_nest[f: func[i64] return[void]] {
    set H_gen_nest = f;
}

func unset_gen_resolve[callee: i64] return[i64] {
    hook_unset["gen_resolve"];
    return 0;
}

mut H_gen_resolve: func[i64] return[i64] = unset_gen_resolve;

public func gen_resolve[callee: i64] return[i64] {
    return H_gen_resolve[callee];
}

public func hook_gen_resolve[f: func[i64] return[i64]] {
    set H_gen_resolve = f;
}

func unset_gget_G_gen_cat[] return[i64] {
    hook_unset["gget_G_gen_cat"];
    return 0;
}

mut H_gget_G_gen_cat: func[] return[i64] = unset_gget_G_gen_cat;

public func gget_G_gen_cat[] return[i64] {
    return H_gget_G_gen_cat[];
}

public func hook_gget_G_gen_cat[f: func[] return[i64]] {
    set H_gget_G_gen_cat = f;
}

func unset_gset_G_gen_derive[v: i64] {
    hook_unset["gset_G_gen_derive"];
}

mut H_gset_G_gen_derive: func[i64] return[void] = unset_gset_G_gen_derive;

public func gset_G_gen_derive[v: i64] {
    H_gset_G_gen_derive[v];
}

public func hook_gset_G_gen_derive[f: func[i64] return[void]] {
    set H_gset_G_gen_derive = f;
}

func unset_old_make_name[c: i64] {
    hook_unset["old_make_name"];
}

mut H_old_make_name: func[i64] return[void] = unset_old_make_name;

public func old_make_name[c: i64] {
    H_old_make_name[c];
}

public func hook_old_make_name[f: func[i64] return[void]] {
    set H_old_make_name = f;
}

// ── features::comptime::parse ───────────────────────────────────────────

func unset_ext_find[t: i64, cat: i64] return[i64] {
    hook_unset["ext_find"];
    return 0;
}

mut H_ext_find: func[i64, i64] return[i64] = unset_ext_find;

public func ext_find[t: i64, cat: i64] return[i64] {
    return H_ext_find[t, cat];
}

public func hook_ext_find[f: func[i64, i64] return[i64]] {
    set H_ext_find = f;
}

func unset_parse_ext_use[x: i64] return[cstr] {
    hook_unset["parse_ext_use"];
    return "";
}

mut H_parse_ext_use: func[i64] return[cstr] = unset_parse_ext_use;

public func parse_ext_use[x: i64] return[cstr] {
    return H_parse_ext_use[x];
}

public func hook_parse_ext_use[f: func[i64] return[cstr]] {
    set H_parse_ext_use = f;
}

func unset_quote_items[blk: i64] return[cstr] {
    hook_unset["quote_items"];
    return "";
}

mut H_quote_items: func[i64] return[cstr] = unset_quote_items;

public func quote_items[blk: i64] return[cstr] {
    return H_quote_items[blk];
}

public func hook_quote_items[f: func[i64] return[cstr]] {
    set H_quote_items = f;
}

// ── features::contracts::check ──────────────────────────────────────────

func unset_mk_node[kind: i64, like: i64] return[i64] {
    hook_unset["mk_node"];
    return 0;
}

mut H_mk_node: func[i64, i64] return[i64] = unset_mk_node;

public func mk_node[kind: i64, like: i64] return[i64] {
    return H_mk_node[kind, like];
}

public func hook_mk_node[f: func[i64, i64] return[i64]] {
    set H_mk_node = f;
}

// ── features::contracts::parse ──────────────────────────────────────────

func unset_on_new_line[] return[i64] {
    hook_unset["on_new_line"];
    return 0;
}

mut H_on_new_line: func[] return[i64] = unset_on_new_line;

public func on_new_line[] return[i64] {
    return H_on_new_line[];
}

public func hook_on_new_line[f: func[] return[i64]] {
    set H_on_new_line = f;
}

func unset_on_new_line_at[i: i64] return[i64] {
    hook_unset["on_new_line_at"];
    return 0;
}

mut H_on_new_line_at: func[i64] return[i64] = unset_on_new_line_at;

public func on_new_line_at[i: i64] return[i64] {
    return H_on_new_line_at[i];
}

public func hook_on_new_line_at[f: func[i64] return[i64]] {
    set H_on_new_line_at = f;
}

// ── features::controlflow::parse ────────────────────────────────────────

func unset_parse_block[] return[i64] {
    hook_unset["parse_block"];
    return 0;
}

mut H_parse_block: func[] return[i64] = unset_parse_block;

public func parse_block[] return[i64] {
    return H_parse_block[];
}

public func hook_parse_block[f: func[] return[i64]] {
    set H_parse_block = f;
}

func unset_parse_if[] return[i64] {
    hook_unset["parse_if"];
    return 0;
}

mut H_parse_if: func[] return[i64] = unset_parse_if;

public func parse_if[] return[i64] {
    return H_parse_if[];
}

public func hook_parse_if[f: func[] return[i64]] {
    set H_parse_if = f;
}

// ── features::declarations::layout ──────────────────────────────────────

func unset_member_find[st: i64, name: i64, nlen: i64] return[i64] {
    hook_unset["member_find"];
    return 0;
}

mut H_member_find: func[i64, i64, i64] return[i64] = unset_member_find;

public func member_find[st: i64, name: i64, nlen: i64] return[i64] {
    return H_member_find[st, name, nlen];
}

public func hook_member_find[f: func[i64, i64, i64] return[i64]] {
    set H_member_find = f;
}

// ── features::declarations::lower ───────────────────────────────────────

func unset_bf_get_addr[at: i64, t: i64, f: ptr[symbol]] return[i64] {
    hook_unset["bf_get_addr"];
    return 0;
}

mut H_bf_get_addr: func[i64, i64, ptr[symbol]] return[i64] = unset_bf_get_addr;

public func bf_get_addr[at: i64, t: i64, f: ptr[symbol]] return[i64] {
    return H_bf_get_addr[at, t, f];
}

public func hook_bf_get_addr[f: func[i64, i64, ptr[symbol]] return[i64]] {
    set H_bf_get_addr = f;
}

func unset_bf_set_addr[at: i64, t: i64, f: ptr[symbol], v: i64] {
    hook_unset["bf_set_addr"];
}

mut H_bf_set_addr: func[i64, i64, ptr[symbol], i64] return[void] = unset_bf_set_addr;

public func bf_set_addr[at: i64, t: i64, f: ptr[symbol], v: i64] {
    H_bf_set_addr[at, t, f, v];
}

public func hook_bf_set_addr[f: func[i64, i64, ptr[symbol], i64] return[void]] {
    set H_bf_set_addr = f;
}

func unset_gen_bitfield_field[n: i64] return[i64] {
    hook_unset["gen_bitfield_field"];
    return 0;
}

mut H_gen_bitfield_field: func[i64] return[i64] = unset_gen_bitfield_field;

public func gen_bitfield_field[n: i64] return[i64] {
    return H_gen_bitfield_field[n];
}

public func hook_gen_bitfield_field[f: func[i64] return[i64]] {
    set H_gen_bitfield_field = f;
}

func unset_global_sym[s: ptr[symbol]] return[i64] {
    hook_unset["global_sym"];
    return 0;
}

mut H_global_sym: func[ptr[symbol]] return[i64] = unset_global_sym;

public func global_sym[s: ptr[symbol]] return[i64] {
    return H_global_sym[s];
}

public func hook_global_sym[f: func[ptr[symbol]] return[i64]] {
    set H_global_sym = f;
}

// ── features::declarations::parse ───────────────────────────────────────

func unset_parse_const[] return[i64] {
    hook_unset["parse_const"];
    return 0;
}

mut H_parse_const: func[] return[i64] = unset_parse_const;

public func parse_const[] return[i64] {
    return H_parse_const[];
}

public func hook_parse_const[f: func[] return[i64]] {
    set H_parse_const = f;
}

func unset_parse_store[] return[i64] {
    hook_unset["parse_store"];
    return 0;
}

mut H_parse_store: func[] return[i64] = unset_parse_store;

public func parse_store[] return[i64] {
    return H_parse_store[];
}

public func hook_parse_store[f: func[] return[i64]] {
    set H_parse_store = f;
}

func unset_parse_typedef[] return[i64] {
    hook_unset["parse_typedef"];
    return 0;
}

mut H_parse_typedef: func[] return[i64] = unset_parse_typedef;

public func parse_typedef[] return[i64] {
    return H_parse_typedef[];
}

public func hook_parse_typedef[f: func[] return[i64]] {
    set H_parse_typedef = f;
}

// ── features::declarations::resolve ─────────────────────────────────────

func unset_module_member[ns: i64, name: i64, nlen: i64, at: i64] return[i64] {
    hook_unset["module_member"];
    return 0;
}

mut H_module_member: func[i64, i64, i64, i64] return[i64] = unset_module_member;

public func module_member[ns: i64, name: i64, nlen: i64, at: i64] return[i64] {
    return H_module_member[ns, name, nlen, at];
}

public func hook_module_member[f: func[i64, i64, i64, i64] return[i64]] {
    set H_module_member = f;
}

func unset_sem_collect[n: i64] {
    hook_unset["sem_collect"];
}

mut H_sem_collect: func[i64] return[void] = unset_sem_collect;

public func sem_collect[n: i64] {
    H_sem_collect[n];
}

public func hook_sem_collect[f: func[i64] return[void]] {
    set H_sem_collect = f;
}

func unset_sem_resolve[n: i64] {
    hook_unset["sem_resolve"];
}

mut H_sem_resolve: func[i64] return[void] = unset_sem_resolve;

public func sem_resolve[n: i64] {
    H_sem_resolve[n];
}

public func hook_sem_resolve[f: func[i64] return[void]] {
    set H_sem_resolve = f;
}

// ── features::enums::model ──────────────────────────────────────────────

func unset_enum_backing_type[t: i64] return[i64] {
    hook_unset["enum_backing_type"];
    return 0;
}

mut H_enum_backing_type: func[i64] return[i64] = unset_enum_backing_type;

public func enum_backing_type[t: i64] return[i64] {
    return H_enum_backing_type[t];
}

public func hook_enum_backing_type[f: func[i64] return[i64]] {
    set H_enum_backing_type = f;
}

func unset_enum_scalar_type[t: i64] return[i64] {
    hook_unset["enum_scalar_type"];
    return 0;
}

mut H_enum_scalar_type: func[i64] return[i64] = unset_enum_scalar_type;

public func enum_scalar_type[t: i64] return[i64] {
    return H_enum_scalar_type[t];
}

public func hook_enum_scalar_type[f: func[i64] return[i64]] {
    set H_enum_scalar_type = f;
}

// ── features::errors::check ─────────────────────────────────────────────

func unset_check_catch[n: i64, want: i64] return[i64] {
    hook_unset["check_catch"];
    return 0;
}

mut H_check_catch: func[i64, i64] return[i64] = unset_check_catch;

public func check_catch[n: i64, want: i64] return[i64] {
    return H_check_catch[n, want];
}

public func hook_check_catch[f: func[i64, i64] return[i64]] {
    set H_check_catch = f;
}

func unset_check_try[n: i64] return[i64] {
    hook_unset["check_try"];
    return 0;
}

mut H_check_try: func[i64] return[i64] = unset_check_try;

public func check_try[n: i64] return[i64] {
    return H_check_try[n];
}

public func hook_check_try[f: func[i64] return[i64]] {
    set H_check_try = f;
}

func unset_result_infer_set[t: i64] return[i64] {
    hook_unset["result_infer_set"];
    return 0;
}

mut H_result_infer_set: func[i64] return[i64] = unset_result_infer_set;

public func result_infer_set[t: i64] return[i64] {
    return H_result_infer_set[t];
}

public func hook_result_infer_set[f: func[i64] return[i64]] {
    set H_result_infer_set = f;
}

func unset_union_only_int[u: i64] return[i64] {
    hook_unset["union_only_int"];
    return 0;
}

mut H_union_only_int: func[i64] return[i64] = unset_union_only_int;

public func union_only_int[u: i64] return[i64] {
    return H_union_only_int[u];
}

public func hook_union_only_int[f: func[i64] return[i64]] {
    set H_union_only_int = f;
}

// ── features::errors::lower ─────────────────────────────────────────────

func unset_gen_catch[n: i64] return[i64] {
    hook_unset["gen_catch"];
    return 0;
}

mut H_gen_catch: func[i64] return[i64] = unset_gen_catch;

public func gen_catch[n: i64] return[i64] {
    return H_gen_catch[n];
}

public func hook_gen_catch[f: func[i64] return[i64]] {
    set H_gen_catch = f;
}

func unset_gen_try[n: i64] return[i64] {
    hook_unset["gen_try"];
    return 0;
}

mut H_gen_try: func[i64] return[i64] = unset_gen_try;

public func gen_try[n: i64] return[i64] {
    return H_gen_try[n];
}

public func hook_gen_try[f: func[i64] return[i64]] {
    set H_gen_try = f;
}

func unset_is_err_return[v: i64] return[i64] {
    hook_unset["is_err_return"];
    return 0;
}

mut H_is_err_return: func[i64] return[i64] = unset_is_err_return;

public func is_err_return[v: i64] return[i64] {
    return H_is_err_return[v];
}

public func hook_is_err_return[f: func[i64] return[i64]] {
    set H_is_err_return = f;
}

// ── features::expressions::check ────────────────────────────────────────

func unset_bool_int[b: bool] return[i64] {
    hook_unset["bool_int"];
    return 0;
}

mut H_bool_int: func[bool] return[i64] = unset_bool_int;

public func bool_int[b: bool] return[i64] {
    return H_bool_int[b];
}

public func hook_bool_int[f: func[bool] return[i64]] {
    set H_bool_int = f;
}

func unset_char_lit_value[n: i64] return[i64] {
    hook_unset["char_lit_value"];
    return 0;
}

mut H_char_lit_value: func[i64] return[i64] = unset_char_lit_value;

public func char_lit_value[n: i64] return[i64] {
    return H_char_lit_value[n];
}

public func hook_char_lit_value[f: func[i64] return[i64]] {
    set H_char_lit_value = f;
}

func unset_check_expr[n: i64, want: i64] return[i64] {
    hook_unset["check_expr"];
    return 0;
}

mut H_check_expr: func[i64, i64] return[i64] = unset_check_expr;

public func check_expr[n: i64, want: i64] return[i64] {
    return H_check_expr[n, want];
}

public func hook_check_expr[f: func[i64, i64] return[i64]] {
    set H_check_expr = f;
}

func unset_check_private_member[m: i64, at: i64] {
    hook_unset["check_private_member"];
}

mut H_check_private_member: func[i64, i64] return[void] = unset_check_private_member;

public func check_private_member[m: i64, at: i64] {
    H_check_private_member[m, at];
}

public func hook_check_private_member[f: func[i64, i64] return[void]] {
    set H_check_private_member = f;
}

func unset_check_value[n: i64, want: i64] return[i64] {
    hook_unset["check_value"];
    return 0;
}

mut H_check_value: func[i64, i64] return[i64] = unset_check_value;

public func check_value[n: i64, want: i64] return[i64] {
    return H_check_value[n, want];
}

public func hook_check_value[f: func[i64, i64] return[i64]] {
    set H_check_value = f;
}

func unset_concretize[n: i64, t: i64] {
    hook_unset["concretize"];
}

mut H_concretize: func[i64, i64] return[void] = unset_concretize;

public func concretize[n: i64, t: i64] {
    H_concretize[n, t];
}

public func hook_concretize[f: func[i64, i64] return[void]] {
    set H_concretize = f;
}

func unset_fold_int_text[n: i64, text_text: cstr, neg: i64] {
    hook_unset["fold_int_text"];
}

mut H_fold_int_text: func[i64, cstr, i64] return[void] = unset_fold_int_text;

public func fold_int_text[n: i64, text_text: cstr, neg: i64] {
    H_fold_int_text[n, text_text, neg];
}

public func hook_fold_int_text[f: func[i64, cstr, i64] return[void]] {
    set H_fold_int_text = f;
}

func unset_gget_G_fn_mark[] return[i64] {
    hook_unset["gget_G_fn_mark"];
    return 0;
}

mut H_gget_G_fn_mark: func[] return[i64] = unset_gget_G_fn_mark;

public func gget_G_fn_mark[] return[i64] {
    return H_gget_G_fn_mark[];
}

public func hook_gget_G_fn_mark[f: func[] return[i64]] {
    set H_gget_G_fn_mark = f;
}

func unset_gset_G_fn_mark[v: i64] {
    hook_unset["gset_G_fn_mark"];
}

mut H_gset_G_fn_mark: func[i64] return[void] = unset_gset_G_fn_mark;

public func gset_G_fn_mark[v: i64] {
    H_gset_G_fn_mark[v];
}

public func hook_gset_G_fn_mark[f: func[i64] return[void]] {
    set H_gset_G_fn_mark = f;
}

func unset_has_gparam_compare[c: i64] return[i64] {
    hook_unset["has_gparam_compare"];
    return 0;
}

mut H_has_gparam_compare: func[i64] return[i64] = unset_has_gparam_compare;

public func has_gparam_compare[c: i64] return[i64] {
    return H_has_gparam_compare[c];
}

public func hook_has_gparam_compare[f: func[i64] return[i64]] {
    set H_has_gparam_compare = f;
}

func unset_is_bit_op[o: i64] return[i64] {
    hook_unset["is_bit_op"];
    return 0;
}

mut H_is_bit_op: func[i64] return[i64] = unset_is_bit_op;

public func is_bit_op[o: i64] return[i64] {
    return H_is_bit_op[o];
}

public func hook_is_bit_op[f: func[i64] return[i64]] {
    set H_is_bit_op = f;
}

func unset_is_compare_op[o: i64] return[i64] {
    hook_unset["is_compare_op"];
    return 0;
}

mut H_is_compare_op: func[i64] return[i64] = unset_is_compare_op;

public func is_compare_op[o: i64] return[i64] {
    return H_is_compare_op[o];
}

public func hook_is_compare_op[f: func[i64] return[i64]] {
    set H_is_compare_op = f;
}

func unset_is_literal_tree[n: i64] return[i64] {
    hook_unset["is_literal_tree"];
    return 0;
}

mut H_is_literal_tree: func[i64] return[i64] = unset_is_literal_tree;

public func is_literal_tree[n: i64] return[i64] {
    return H_is_literal_tree[n];
}

public func hook_is_literal_tree[f: func[i64] return[i64]] {
    set H_is_literal_tree = f;
}

func unset_is_type_expr[n: i64] return[i64] {
    hook_unset["is_type_expr"];
    return 0;
}

mut H_is_type_expr: func[i64] return[i64] = unset_is_type_expr;

public func is_type_expr[n: i64] return[i64] {
    return H_is_type_expr[n];
}

public func hook_is_type_expr[f: func[i64] return[i64]] {
    set H_is_type_expr = f;
}

func unset_lit_fits_u64[p: i64, n: i64] return[i64] {
    hook_unset["lit_fits_u64"];
    return 0;
}

mut H_lit_fits_u64: func[i64, i64] return[i64] = unset_lit_fits_u64;

public func lit_fits_u64[p: i64, n: i64] return[i64] {
    return H_lit_fits_u64[p, n];
}

public func hook_lit_fits_u64[f: func[i64, i64] return[i64]] {
    set H_lit_fits_u64 = f;
}

func unset_lit_int_value[p: i64, n: i64] return[i64] {
    hook_unset["lit_int_value"];
    return 0;
}

mut H_lit_int_value: func[i64, i64] return[i64] = unset_lit_int_value;

public func lit_int_value[p: i64, n: i64] return[i64] {
    return H_lit_int_value[p, n];
}

public func hook_lit_int_value[f: func[i64, i64] return[i64]] {
    set H_lit_int_value = f;
}

func unset_lit_is_wide[p: i64, n: i64] return[i64] {
    hook_unset["lit_is_wide"];
    return 0;
}

mut H_lit_is_wide: func[i64, i64] return[i64] = unset_lit_is_wide;

public func lit_is_wide[p: i64, n: i64] return[i64] {
    return H_lit_is_wide[p, n];
}

public func hook_lit_is_wide[f: func[i64, i64] return[i64]] {
    set H_lit_is_wide = f;
}

func unset_path_namespace[c: i64] return[i64] {
    hook_unset["path_namespace"];
    return 0;
}

mut H_path_namespace: func[i64] return[i64] = unset_path_namespace;

public func path_namespace[c: i64] return[i64] {
    return H_path_namespace[c];
}

public func hook_path_namespace[f: func[i64] return[i64]] {
    set H_path_namespace = f;
}

func unset_path_text[c: i64] return[cstr] {
    hook_unset["path_text"];
    return "";
}

mut H_path_text: func[i64] return[cstr] = unset_path_text;

public func path_text[c: i64] return[cstr] {
    return H_path_text[c];
}

public func hook_path_text[f: func[i64] return[cstr]] {
    set H_path_text = f;
}

func unset_set_ty[n: i64, t: i64] return[i64] {
    hook_unset["set_ty"];
    return 0;
}

mut H_set_ty: func[i64, i64] return[i64] = unset_set_ty;

public func set_ty[n: i64, t: i64] return[i64] {
    return H_set_ty[n, t];
}

public func hook_set_ty[f: func[i64, i64] return[i64]] {
    set H_set_ty = f;
}

// ── features::expressions::lower ────────────────────────────────────────

func unset_coerce[h: i64, src_t: i64, dst_t: i64] return[i64] {
    hook_unset["coerce"];
    return 0;
}

mut H_coerce: func[i64, i64, i64] return[i64] = unset_coerce;

public func coerce[h: i64, src_t: i64, dst_t: i64] return[i64] {
    return H_coerce[h, src_t, dst_t];
}

public func hook_coerce[f: func[i64, i64, i64] return[i64]] {
    set H_coerce = f;
}

func unset_decode_string[n: i64, out: i64] {
    hook_unset["decode_string"];
}

mut H_decode_string: func[i64, i64] return[void] = unset_decode_string;

public func decode_string[n: i64, out: i64] {
    H_decode_string[n, out];
}

public func hook_decode_string[f: func[i64, i64] return[void]] {
    set H_decode_string = f;
}

func unset_gen_addr[n: i64] return[i64] {
    hook_unset["gen_addr"];
    return 0;
}

mut H_gen_addr: func[i64] return[i64] = unset_gen_addr;

public func gen_addr[n: i64] return[i64] {
    return H_gen_addr[n];
}

public func hook_gen_addr[f: func[i64] return[i64]] {
    set H_gen_addr = f;
}

func unset_gen_arith[o: i64, t: i64, a: i64, b: i64] return[i64] {
    hook_unset["gen_arith"];
    return 0;
}

mut H_gen_arith: func[i64, i64, i64, i64] return[i64] = unset_gen_arith;

public func gen_arith[o: i64, t: i64, a: i64, b: i64] return[i64] {
    return H_gen_arith[o, t, a, b];
}

public func hook_gen_arith[f: func[i64, i64, i64, i64] return[i64]] {
    set H_gen_arith = f;
}

func unset_gen_expr[n: i64] return[i64] {
    hook_unset["gen_expr"];
    return 0;
}

mut H_gen_expr: func[i64] return[i64] = unset_gen_expr;

public func gen_expr[n: i64] return[i64] {
    return H_gen_expr[n];
}

public func hook_gen_expr[f: func[i64] return[i64]] {
    set H_gen_expr = f;
}

func unset_gen_field_base[n: i64] return[i64] {
    hook_unset["gen_field_base"];
    return 0;
}

mut H_gen_field_base: func[i64] return[i64] = unset_gen_field_base;

public func gen_field_base[n: i64] return[i64] {
    return H_gen_field_base[n];
}

public func hook_gen_field_base[f: func[i64] return[i64]] {
    set H_gen_field_base = f;
}

func unset_gen_memcpy[dst: i64, src: i64, n: i64] {
    hook_unset["gen_memcpy"];
}

mut H_gen_memcpy: func[i64, i64, i64] return[void] = unset_gen_memcpy;

public func gen_memcpy[dst: i64, src: i64, n: i64] {
    H_gen_memcpy[dst, src, n];
}

public func hook_gen_memcpy[f: func[i64, i64, i64] return[void]] {
    set H_gen_memcpy = f;
}

func unset_gen_value_as[n: i64, t: i64] return[i64] {
    hook_unset["gen_value_as"];
    return 0;
}

mut H_gen_value_as: func[i64, i64] return[i64] = unset_gen_value_as;

public func gen_value_as[n: i64, t: i64] return[i64] {
    return H_gen_value_as[n, t];
}

public func hook_gen_value_as[f: func[i64, i64] return[i64]] {
    set H_gen_value_as = f;
}

func unset_ielem[t: i64, a: i64, idx: i64] return[i64] {
    hook_unset["ielem"];
    return 0;
}

mut H_ielem: func[i64, i64, i64] return[i64] = unset_ielem;

public func ielem[t: i64, a: i64, idx: i64] return[i64] {
    return H_ielem[t, a, idx];
}

public func hook_ielem[f: func[i64, i64, i64] return[i64]] {
    set H_ielem = f;
}

// ── features::functions::check ──────────────────────────────────────────

func unset_check_apply[n: i64, want: i64] return[i64] {
    hook_unset["check_apply"];
    return 0;
}

mut H_check_apply: func[i64, i64] return[i64] = unset_check_apply;

public func check_apply[n: i64, want: i64] return[i64] {
    return H_check_apply[n, want];
}

public func hook_check_apply[f: func[i64, i64] return[i64]] {
    set H_check_apply = f;
}

func unset_check_function[fn: i64, owner: i64] {
    hook_unset["check_function"];
}

mut H_check_function: func[i64, i64] return[void] = unset_check_function;

public func check_function[fn: i64, owner: i64] {
    H_check_function[fn, owner];
}

public func hook_check_function[f: func[i64, i64] return[void]] {
    set H_check_function = f;
}

func unset_count_args[a: i64] return[i64] {
    hook_unset["count_args"];
    return 0;
}

mut H_count_args: func[i64] return[i64] = unset_count_args;

public func count_args[a: i64] return[i64] {
    return H_count_args[a];
}

public func hook_count_args[f: func[i64] return[i64]] {
    set H_count_args = f;
}

func unset_deduce_return[v: i64] {
    hook_unset["deduce_return"];
}

mut H_deduce_return: func[i64] return[void] = unset_deduce_return;

public func deduce_return[v: i64] {
    H_deduce_return[v];
}

public func hook_deduce_return[f: func[i64] return[void]] {
    set H_deduce_return = f;
}

func unset_func_signature[n: i64, owner: i64] return[i64] {
    hook_unset["func_signature"];
    return 0;
}

mut H_func_signature: func[i64, i64] return[i64] = unset_func_signature;

public func func_signature[n: i64, owner: i64] return[i64] {
    return H_func_signature[n, owner];
}

public func hook_func_signature[f: func[i64, i64] return[i64]] {
    set H_func_signature = f;
}

func unset_gget_G_fn[] return[i64] {
    hook_unset["gget_G_fn"];
    return 0;
}

mut H_gget_G_fn: func[] return[i64] = unset_gget_G_fn;

public func gget_G_fn[] return[i64] {
    return H_gget_G_fn[];
}

public func hook_gget_G_fn[f: func[] return[i64]] {
    set H_gget_G_fn = f;
}

func unset_gget_G_main[] return[i64] {
    hook_unset["gget_G_main"];
    return 0;
}

mut H_gget_G_main: func[] return[i64] = unset_gget_G_main;

public func gget_G_main[] return[i64] {
    return H_gget_G_main[];
}

public func hook_gget_G_main[f: func[] return[i64]] {
    set H_gget_G_main = f;
}

func unset_gget_G_zork[] return[i64] {
    hook_unset["gget_G_zork"];
    return 0;
}

mut H_gget_G_zork: func[] return[i64] = unset_gget_G_zork;

public func gget_G_zork[] return[i64] {
    return H_gget_G_zork[];
}

public func hook_gget_G_zork[f: func[] return[i64]] {
    set H_gget_G_zork = f;
}

func unset_gset_G_fn[v: i64] {
    hook_unset["gset_G_fn"];
}

mut H_gset_G_fn: func[i64] return[void] = unset_gset_G_fn;

public func gset_G_fn[v: i64] {
    H_gset_G_fn[v];
}

public func hook_gset_G_fn[f: func[i64] return[void]] {
    set H_gset_G_fn = f;
}

func unset_gset_G_main[v: i64] {
    hook_unset["gset_G_main"];
}

mut H_gset_G_main: func[i64] return[void] = unset_gset_G_main;

public func gset_G_main[v: i64] {
    H_gset_G_main[v];
}

public func hook_gset_G_main[f: func[i64] return[void]] {
    set H_gset_G_main = f;
}

func unset_named_result[fn: i64] return[i64] {
    hook_unset["named_result"];
    return 0;
}

mut H_named_result: func[i64] return[i64] = unset_named_result;

public func named_result[fn: i64] return[i64] {
    return H_named_result[fn];
}

public func hook_named_result[f: func[i64] return[i64]] {
    set H_named_result = f;
}

func unset_sema_fn_mark[] return[i64] {
    hook_unset["sema_fn_mark"];
    return 0;
}

mut H_sema_fn_mark: func[] return[i64] = unset_sema_fn_mark;

public func sema_fn_mark[] return[i64] {
    return H_sema_fn_mark[];
}

public func hook_sema_fn_mark[f: func[] return[i64]] {
    set H_sema_fn_mark = f;
}

func unset_sema_main_decl[] return[i64] {
    hook_unset["sema_main_decl"];
    return 0;
}

mut H_sema_main_decl: func[] return[i64] = unset_sema_main_decl;

public func sema_main_decl[] return[i64] {
    return H_sema_main_decl[];
}

public func hook_sema_main_decl[f: func[] return[i64]] {
    set H_sema_main_decl = f;
}

func unset_sema_zork_entry[] return[i64] {
    hook_unset["sema_zork_entry"];
    return 0;
}

mut H_sema_zork_entry: func[] return[i64] = unset_sema_zork_entry;

public func sema_zork_entry[] return[i64] {
    return H_sema_zork_entry[];
}

public func hook_sema_zork_entry[f: func[] return[i64]] {
    set H_sema_zork_entry = f;
}

func unset_zork_arg_context[] {
    hook_unset["zork_arg_context"];
}

mut H_zork_arg_context: func[] return[void] = unset_zork_arg_context;

public func zork_arg_context[] {
    H_zork_arg_context[];
}

public func hook_zork_arg_context[f: func[] return[void]] {
    set H_zork_arg_context = f;
}

// ── features::functions::lower ──────────────────────────────────────────

func unset_func_sym[fn: i64, owner: i64] return[i64] {
    hook_unset["func_sym"];
    return 0;
}

mut H_func_sym: func[i64, i64] return[i64] = unset_func_sym;

public func func_sym[fn: i64, owner: i64] return[i64] {
    return H_func_sym[fn, owner];
}

public func hook_func_sym[f: func[i64, i64] return[i64]] {
    set H_func_sym = f;
}

func unset_gen_apply[n: i64] return[i64] {
    hook_unset["gen_apply"];
    return 0;
}

mut H_gen_apply: func[i64] return[i64] = unset_gen_apply;

public func gen_apply[n: i64] return[i64] {
    return H_gen_apply[n];
}

public func hook_gen_apply[f: func[i64] return[i64]] {
    set H_gen_apply = f;
}

func unset_gen_return_value[v: i64] {
    hook_unset["gen_return_value"];
}

mut H_gen_return_value: func[i64] return[void] = unset_gen_return_value;

public func gen_return_value[v: i64] {
    H_gen_return_value[v];
}

public func hook_gen_return_value[f: func[i64] return[void]] {
    set H_gen_return_value = f;
}

func unset_gget_G_ab[] return[i64] {
    hook_unset["gget_G_ab"];
    return 0;
}

mut H_gget_G_ab: func[] return[i64] = unset_gget_G_ab;

public func gget_G_ab[] return[i64] {
    return H_gget_G_ab[];
}

public func hook_gget_G_ab[f: func[] return[i64]] {
    set H_gget_G_ab = f;
}

func unset_gget_G_curfn[] return[i64] {
    hook_unset["gget_G_curfn"];
    return 0;
}

mut H_gget_G_curfn: func[] return[i64] = unset_gget_G_curfn;

public func gget_G_curfn[] return[i64] {
    return H_gget_G_curfn[];
}

public func hook_gget_G_curfn[f: func[] return[i64]] {
    set H_gget_G_curfn = f;
}

func unset_gget_G_funcs_gen[] return[i64] {
    hook_unset["gget_G_funcs_gen"];
    return 0;
}

mut H_gget_G_funcs_gen: func[] return[i64] = unset_gget_G_funcs_gen;

public func gget_G_funcs_gen[] return[i64] {
    return H_gget_G_funcs_gen[];
}

public func hook_gget_G_funcs_gen[f: func[] return[i64]] {
    set H_gget_G_funcs_gen = f;
}

func unset_gget_G_gmain[] return[i64] {
    hook_unset["gget_G_gmain"];
    return 0;
}

mut H_gget_G_gmain: func[] return[i64] = unset_gget_G_gmain;

public func gget_G_gmain[] return[i64] {
    return H_gget_G_gmain[];
}

public func hook_gget_G_gmain[f: func[] return[i64]] {
    set H_gget_G_gmain = f;
}

func unset_gget_G_gret[] return[i64] {
    hook_unset["gget_G_gret"];
    return 0;
}

mut H_gget_G_gret: func[] return[i64] = unset_gget_G_gret;

public func gget_G_gret[] return[i64] {
    return H_gget_G_gret[];
}

public func hook_gget_G_gret[f: func[] return[i64]] {
    set H_gget_G_gret = f;
}

func unset_gget_G_tmp[] return[i64] {
    hook_unset["gget_G_tmp"];
    return 0;
}

mut H_gget_G_tmp: func[] return[i64] = unset_gget_G_tmp;

public func gget_G_tmp[] return[i64] {
    return H_gget_G_tmp[];
}

public func hook_gget_G_tmp[f: func[] return[i64]] {
    set H_gget_G_tmp = f;
}

func unset_gset_G_ab[v: i64] {
    hook_unset["gset_G_ab"];
}

mut H_gset_G_ab: func[i64] return[void] = unset_gset_G_ab;

public func gset_G_ab[v: i64] {
    H_gset_G_ab[v];
}

public func hook_gset_G_ab[f: func[i64] return[void]] {
    set H_gset_G_ab = f;
}

func unset_gset_G_curfn[v: i64] {
    hook_unset["gset_G_curfn"];
}

mut H_gset_G_curfn: func[i64] return[void] = unset_gset_G_curfn;

public func gset_G_curfn[v: i64] {
    H_gset_G_curfn[v];
}

public func hook_gset_G_curfn[f: func[i64] return[void]] {
    set H_gset_G_curfn = f;
}

func unset_gset_G_gmain[v: i64] {
    hook_unset["gset_G_gmain"];
}

mut H_gset_G_gmain: func[i64] return[void] = unset_gset_G_gmain;

public func gset_G_gmain[v: i64] {
    H_gset_G_gmain[v];
}

public func hook_gset_G_gmain[f: func[i64] return[void]] {
    set H_gset_G_gmain = f;
}

func unset_gset_G_gret[v: i64] {
    hook_unset["gset_G_gret"];
}

mut H_gset_G_gret: func[i64] return[void] = unset_gset_G_gret;

public func gset_G_gret[v: i64] {
    H_gset_G_gret[v];
}

public func hook_gset_G_gret[f: func[i64] return[void]] {
    set H_gset_G_gret = f;
}

func unset_gset_G_tmp[v: i64] {
    hook_unset["gset_G_tmp"];
}

mut H_gset_G_tmp: func[i64] return[void] = unset_gset_G_tmp;

public func gset_G_tmp[v: i64] {
    H_gset_G_tmp[v];
}

public func hook_gset_G_tmp[f: func[i64] return[void]] {
    set H_gset_G_tmp = f;
}

func unset_itab_sym[sd: i64] return[i64] {
    hook_unset["itab_sym"];
    return 0;
}

mut H_itab_sym: func[i64] return[i64] = unset_itab_sym;

public func itab_sym[sd: i64] return[i64] {
    return H_itab_sym[sd];
}

public func hook_itab_sym[f: func[i64] return[i64]] {
    set H_itab_sym = f;
}

func unset_param_sig[t: i64] return[cstr] {
    hook_unset["param_sig"];
    return "";
}

mut H_param_sig: func[i64] return[cstr] = unset_param_sig;

public func param_sig[t: i64] return[cstr] {
    return H_param_sig[t];
}

public func hook_param_sig[f: func[i64] return[cstr]] {
    set H_param_sig = f;
}

func unset_sym_slot[s: ptr[symbol]] return[i64] {
    hook_unset["sym_slot"];
    return 0;
}

mut H_sym_slot: func[ptr[symbol]] return[i64] = unset_sym_slot;

public func sym_slot[s: ptr[symbol]] return[i64] {
    return H_sym_slot[s];
}

public func hook_sym_slot[f: func[ptr[symbol]] return[i64]] {
    set H_sym_slot = f;
}

// ── features::functions::parse ──────────────────────────────────────────

func unset_parse_params[] return[i64] {
    hook_unset["parse_params"];
    return 0;
}

mut H_parse_params: func[] return[i64] = unset_parse_params;

public func parse_params[] return[i64] {
    return H_parse_params[];
}

public func hook_parse_params[f: func[] return[i64]] {
    set H_parse_params = f;
}

// ── features::generics::check ───────────────────────────────────────────

func unset_gbind_find[p: i64, n: i64] return[i64] {
    hook_unset["gbind_find"];
    return 0;
}

mut H_gbind_find: func[i64, i64] return[i64] = unset_gbind_find;

public func gbind_find[p: i64, n: i64] return[i64] {
    return H_gbind_find[p, n];
}

public func hook_gbind_find[f: func[i64, i64] return[i64]] {
    set H_gbind_find = f;
}

func unset_generic_store_of[c: i64] return[i64] {
    hook_unset["generic_store_of"];
    return 0;
}

mut H_generic_store_of: func[i64] return[i64] = unset_generic_store_of;

public func generic_store_of[c: i64] return[i64] {
    return H_generic_store_of[c];
}

public func hook_generic_store_of[f: func[i64] return[i64]] {
    set H_generic_store_of = f;
}

func unset_gget_G_gbinds[] return[i64] {
    hook_unset["gget_G_gbinds"];
    return 0;
}

mut H_gget_G_gbinds: func[] return[i64] = unset_gget_G_gbinds;

public func gget_G_gbinds[] return[i64] {
    return H_gget_G_gbinds[];
}

public func hook_gget_G_gbinds[f: func[] return[i64]] {
    set H_gget_G_gbinds = f;
}

func unset_gset_G_gbinds[v: i64] {
    hook_unset["gset_G_gbinds"];
}

mut H_gset_G_gbinds: func[i64] return[void] = unset_gset_G_gbinds;

public func gset_G_gbinds[v: i64] {
    H_gset_G_gbinds[v];
}

public func hook_gset_G_gbinds[f: func[i64] return[void]] {
    set H_gset_G_gbinds = f;
}

func unset_hasop_atoms[c: i64] return[i64] {
    hook_unset["hasop_atoms"];
    return 0;
}

mut H_hasop_atoms: func[i64] return[i64] = unset_hasop_atoms;

public func hasop_atoms[c: i64] return[i64] {
    return H_hasop_atoms[c];
}

public func hook_hasop_atoms[f: func[i64] return[i64]] {
    set H_hasop_atoms = f;
}

func unset_hasop_fold[c: i64] return[i64] {
    hook_unset["hasop_fold"];
    return 0;
}

mut H_hasop_fold: func[i64] return[i64] = unset_hasop_fold;

public func hasop_fold[c: i64] return[i64] {
    return H_hasop_fold[c];
}

public func hook_hasop_fold[f: func[i64] return[i64]] {
    set H_hasop_fold = f;
}

func unset_hasop_params[c: i64] return[i64] {
    hook_unset["hasop_params"];
    return 0;
}

mut H_hasop_params: func[i64] return[i64] = unset_hasop_params;

public func hasop_params[c: i64] return[i64] {
    return H_hasop_params[c];
}

public func hook_hasop_params[f: func[i64] return[i64]] {
    set H_hasop_params = f;
}

func unset_hasop_pop_all[l: i64] {
    hook_unset["hasop_pop_all"];
}

mut H_hasop_pop_all: func[i64] return[void] = unset_hasop_pop_all;

public func hasop_pop_all[l: i64] {
    H_hasop_pop_all[l];
}

public func hook_hasop_pop_all[f: func[i64] return[void]] {
    set H_hasop_pop_all = f;
}

func unset_hasop_push_all[l: i64] {
    hook_unset["hasop_push_all"];
}

mut H_hasop_push_all: func[i64] return[void] = unset_hasop_push_all;

public func hasop_push_all[l: i64] {
    H_hasop_push_all[l];
}

public func hook_hasop_push_all[f: func[i64] return[void]] {
    set H_hasop_push_all = f;
}

func unset_hasop_true_params[l: i64] return[i64] {
    hook_unset["hasop_true_params"];
    return 0;
}

mut H_hasop_true_params: func[i64] return[i64] = unset_hasop_true_params;

public func hasop_true_params[l: i64] return[i64] {
    return H_hasop_true_params[l];
}

public func hook_hasop_true_params[f: func[i64] return[i64]] {
    set H_hasop_true_params = f;
}

func unset_instantiate_store[gs: i64, tyargs: i64, at: i64] return[i64] {
    hook_unset["instantiate_store"];
    return 0;
}

mut H_instantiate_store: func[i64, i64, i64] return[i64] = unset_instantiate_store;

public func instantiate_store[gs: i64, tyargs: i64, at: i64] return[i64] {
    return H_instantiate_store[gs, tyargs, at];
}

public func hook_instantiate_store[f: func[i64, i64, i64] return[i64]] {
    set H_instantiate_store = f;
}

func unset_is_generic_decl[it: i64] return[i64] {
    hook_unset["is_generic_decl"];
    return 0;
}

mut H_is_generic_decl: func[i64] return[i64] = unset_is_generic_decl;

public func is_generic_decl[it: i64] return[i64] {
    return H_is_generic_decl[it];
}

public func hook_is_generic_decl[f: func[i64] return[i64]] {
    set H_is_generic_decl = f;
}

func unset_store_iface_of[sd: i64] return[i64] {
    hook_unset["store_iface_of"];
    return 0;
}

mut H_store_iface_of: func[i64] return[i64] = unset_store_iface_of;

public func store_iface_of[sd: i64] return[i64] {
    return H_store_iface_of[sd];
}

public func hook_store_iface_of[f: func[i64] return[i64]] {
    set H_store_iface_of = f;
}

func unset_type_args[a: i64] return[i64] {
    hook_unset["type_args"];
    return 0;
}

mut H_type_args: func[i64] return[i64] = unset_type_args;

public func type_args[a: i64] return[i64] {
    return H_type_args[a];
}

public func hook_type_args[f: func[i64] return[i64]] {
    set H_type_args = f;
}

// ── features::match::check ──────────────────────────────────────────────

func unset_check_match[s: i64, want: i64, is_value: i64] return[i64] {
    hook_unset["check_match"];
    return 0;
}

mut H_check_match: func[i64, i64, i64] return[i64] = unset_check_match;

public func check_match[s: i64, want: i64, is_value: i64] return[i64] {
    return H_check_match[s, want, is_value];
}

public func hook_check_match[f: func[i64, i64, i64] return[i64]] {
    set H_check_match = f;
}

func unset_pattern_variant[st: i64, pat: i64] return[i64] {
    hook_unset["pattern_variant"];
    return 0;
}

mut H_pattern_variant: func[i64, i64] return[i64] = unset_pattern_variant;

public func pattern_variant[st: i64, pat: i64] return[i64] {
    return H_pattern_variant[st, pat];
}

public func hook_pattern_variant[f: func[i64, i64] return[i64]] {
    set H_pattern_variant = f;
}

// ── features::match::lower ──────────────────────────────────────────────

func unset_gen_match[s: i64, want: i64] return[i64] {
    hook_unset["gen_match"];
    return 0;
}

mut H_gen_match: func[i64, i64] return[i64] = unset_gen_match;

public func gen_match[s: i64, want: i64] return[i64] {
    return H_gen_match[s, want];
}

public func hook_gen_match[f: func[i64, i64] return[i64]] {
    set H_gen_match = f;
}

func unset_tuple_member_type[st: i64, i: i64] return[i64] {
    hook_unset["tuple_member_type"];
    return 0;
}

mut H_tuple_member_type: func[i64, i64] return[i64] = unset_tuple_member_type;

public func tuple_member_type[st: i64, i: i64] return[i64] {
    return H_tuple_member_type[st, i];
}

public func hook_tuple_member_type[f: func[i64, i64] return[i64]] {
    set H_tuple_member_type = f;
}

// ── features::match::parse ──────────────────────────────────────────────

func unset_parse_arm_body[] return[i64] {
    hook_unset["parse_arm_body"];
    return 0;
}

mut H_parse_arm_body: func[] return[i64] = unset_parse_arm_body;

public func parse_arm_body[] return[i64] {
    return H_parse_arm_body[];
}

public func hook_parse_arm_body[f: func[] return[i64]] {
    set H_parse_arm_body = f;
}

func unset_parse_match[] return[i64] {
    hook_unset["parse_match"];
    return 0;
}

mut H_parse_match: func[] return[i64] = unset_parse_match;

public func parse_match[] return[i64] {
    return H_parse_match[];
}

public func hook_parse_match[f: func[] return[i64]] {
    set H_parse_match = f;
}

// ── features::simd::check ───────────────────────────────────────────────

func unset_check_simd_binary[n: i64, o: i64, lt: i64, rt: i64] return[i64] {
    hook_unset["check_simd_binary"];
    return 0;
}

mut H_check_simd_binary: func[i64, i64, i64, i64] return[i64] = unset_check_simd_binary;

public func check_simd_binary[n: i64, o: i64, lt: i64, rt: i64] return[i64] {
    return H_check_simd_binary[n, o, lt, rt];
}

public func hook_check_simd_binary[f: func[i64, i64, i64, i64] return[i64]] {
    set H_check_simd_binary = f;
}

func unset_resolve_simd_type[n: i64, callee: i64, a1: i64] return[i64] {
    hook_unset["resolve_simd_type"];
    return 0;
}

mut H_resolve_simd_type: func[i64, i64, i64] return[i64] = unset_resolve_simd_type;

public func resolve_simd_type[n: i64, callee: i64, a1: i64] return[i64] {
    return H_resolve_simd_type[n, callee, a1];
}

public func hook_resolve_simd_type[f: func[i64, i64, i64] return[i64]] {
    set H_resolve_simd_type = f;
}

// ── features::simd::lower ───────────────────────────────────────────────

func unset_gen_simd_binary[n: i64] return[i64] {
    hook_unset["gen_simd_binary"];
    return 0;
}

mut H_gen_simd_binary: func[i64] return[i64] = unset_gen_simd_binary;

public func gen_simd_binary[n: i64] return[i64] {
    return H_gen_simd_binary[n];
}

public func hook_gen_simd_binary[f: func[i64] return[i64]] {
    set H_gen_simd_binary = f;
}

func unset_gen_simd_builtin[n: i64] return[i64] {
    hook_unset["gen_simd_builtin"];
    return 0;
}

mut H_gen_simd_builtin: func[i64] return[i64] = unset_gen_simd_builtin;

public func gen_simd_builtin[n: i64] return[i64] {
    return H_gen_simd_builtin[n];
}

public func hook_gen_simd_builtin[f: func[i64] return[i64]] {
    set H_gen_simd_builtin = f;
}

func unset_gen_simd_unary[n: i64] return[i64] {
    hook_unset["gen_simd_unary"];
    return 0;
}

mut H_gen_simd_unary: func[i64] return[i64] = unset_gen_simd_unary;

public func gen_simd_unary[n: i64] return[i64] {
    return H_gen_simd_unary[n];
}

public func hook_gen_simd_unary[f: func[i64] return[i64]] {
    set H_gen_simd_unary = f;
}

// ── features::timeline::check ───────────────────────────────────────────

func unset_is_top_stmt[n: i64] return[i64] {
    hook_unset["is_top_stmt"];
    return 0;
}

mut H_is_top_stmt: func[i64] return[i64] = unset_is_top_stmt;

public func is_top_stmt[n: i64] return[i64] {
    return H_is_top_stmt[n];
}

public func hook_is_top_stmt[f: func[i64] return[i64]] {
    set H_is_top_stmt = f;
}

// ── features::timeline::lower ───────────────────────────────────────────

func unset_gen_hooks[tg: i64, kind: i64] {
    hook_unset["gen_hooks"];
}

mut H_gen_hooks: func[i64, i64] return[void] = unset_gen_hooks;

public func gen_hooks[tg: i64, kind: i64] {
    H_gen_hooks[tg, kind];
}

public func hook_gen_hooks[f: func[i64, i64] return[void]] {
    set H_gen_hooks = f;
}

func unset_gen_module_inits[] {
    hook_unset["gen_module_inits"];
}

mut H_gen_module_inits: func[] return[void] = unset_gen_module_inits;

public func gen_module_inits[] {
    H_gen_module_inits[];
}

public func hook_gen_module_inits[f: func[] return[void]] {
    set H_gen_module_inits = f;
}

// ── features::types::check ──────────────────────────────────────────────

func unset_list_append_ty[hp: i64, t: i64] {
    hook_unset["list_append_ty"];
}

mut H_list_append_ty: func[i64, i64] return[void] = unset_list_append_ty;

public func list_append_ty[hp: i64, t: i64] {
    H_list_append_ty[hp, t];
}

public func hook_list_append_ty[f: func[i64, i64] return[void]] {
    set H_list_append_ty = f;
}

func unset_resolve_type[n: i64] return[i64] {
    hook_unset["resolve_type"];
    return 0;
}

mut H_resolve_type: func[i64] return[i64] = unset_resolve_type;

public func resolve_type[n: i64] return[i64] {
    return H_resolve_type[n];
}

public func hook_resolve_type[f: func[i64] return[i64]] {
    set H_resolve_type = f;
}

// ── features::types::parse ──────────────────────────────────────────────

func unset_is_type_keyword[k: i64] return[i64] {
    hook_unset["is_type_keyword"];
    return 0;
}

mut H_is_type_keyword: func[i64] return[i64] = unset_is_type_keyword;

public func is_type_keyword[k: i64] return[i64] {
    return H_is_type_keyword[k];
}

public func hook_is_type_keyword[f: func[i64] return[i64]] {
    set H_is_type_keyword = f;
}

func unset_parse_func_type[] return[i64] {
    hook_unset["parse_func_type"];
    return 0;
}

mut H_parse_func_type: func[] return[i64] = unset_parse_func_type;

public func parse_func_type[] return[i64] {
    return H_parse_func_type[];
}

public func hook_parse_func_type[f: func[] return[i64]] {
    set H_parse_func_type = f;
}

func unset_parse_type[unions: i64] return[i64] {
    hook_unset["parse_type"];
    return 0;
}

mut H_parse_type: func[i64] return[i64] = unset_parse_type;

public func parse_type[unions: i64] return[i64] {
    return H_parse_type[unions];
}

public func hook_parse_type[f: func[i64] return[i64]] {
    set H_parse_type = f;
}

func unset_parse_type_atom[] return[i64] {
    hook_unset["parse_type_atom"];
    return 0;
}

mut H_parse_type_atom: func[] return[i64] = unset_parse_type_atom;

public func parse_type_atom[] return[i64] {
    return H_parse_type_atom[];
}

public func hook_parse_type_atom[f: func[] return[i64]] {
    set H_parse_type_atom = f;
}

// ── features::unions::lower ─────────────────────────────────────────────

func unset_gen_union_type_record[t: i64] {
    hook_unset["gen_union_type_record"];
}

mut H_gen_union_type_record: func[i64] return[void] = unset_gen_union_type_record;

public func gen_union_type_record[t: i64] {
    H_gen_union_type_record[t];
}

public func hook_gen_union_type_record[f: func[i64] return[void]] {
    set H_gen_union_type_record = f;
}

// ── features::use::lower ────────────────────────────────────────────────

func unset_iface_use[b: i64, u: i64] {
    hook_unset["iface_use"];
}

mut H_iface_use: func[i64, i64] return[void] = unset_iface_use;

public func iface_use[b: i64, u: i64] {
    H_iface_use[b, u];
}

public func hook_iface_use[f: func[i64, i64] return[void]] {
    set H_iface_use = f;
}

// ── features::use::resolve ──────────────────────────────────────────────

func unset_scc_of[n: i64, adj: i64] return[i64] {
    hook_unset["scc_of"];
    return 0;
}

mut H_scc_of: func[i64, i64] return[i64] = unset_scc_of;

public func scc_of[n: i64, adj: i64] return[i64] {
    return H_scc_of[n, adj];
}

public func hook_scc_of[f: func[i64, i64] return[i64]] {
    set H_scc_of = f;
}

func unset_use_import_graph[] return[i64] {
    hook_unset["use_import_graph"];
    return 0;
}

mut H_use_import_graph: func[] return[i64] = unset_use_import_graph;

public func use_import_graph[] return[i64] {
    return H_use_import_graph[];
}

public func hook_use_import_graph[f: func[] return[i64]] {
    set H_use_import_graph = f;
}

func unset_effect_iface_value[sd: i64] {
    hook_unset["effect_iface_value"];
}

mut H_effect_iface_value: func[i64] return[void] = unset_effect_iface_value;

public func effect_iface_value[sd: i64] {
    H_effect_iface_value[sd];
}

public func hook_effect_iface_value[f: func[i64] return[void]] {
    set H_effect_iface_value = f;
}

func unset_use_candidates[u: i64, ppath: i64] return[i64] {
    hook_unset["use_candidates"];
    return 0;
}

mut H_use_candidates: func[i64, i64] return[i64] = unset_use_candidates;

public func use_candidates[u: i64, ppath: i64] return[i64] {
    return H_use_candidates[u, ppath];
}

public func hook_use_candidates[f: func[i64, i64] return[i64]] {
    set H_use_candidates = f;
}

func unset_use_classify_header[u: i64] {
    hook_unset["use_classify_header"];
}

mut H_use_classify_header: func[i64] return[void] = unset_use_classify_header;

public func use_classify_header[u: i64] {
    H_use_classify_header[u];
}

public func hook_use_classify_header[f: func[i64] return[void]] {
    set H_use_classify_header = f;
}

func unset_use_libdirs[] return[i64] {
    hook_unset["use_libdirs"];
    return 0;
}

mut H_use_libdirs: func[] return[i64] = unset_use_libdirs;

public func use_libdirs[] return[i64] {
    return H_use_libdirs[];
}

public func hook_use_libdirs[f: func[] return[i64]] {
    set H_use_libdirs = f;
}

func unset_use_mod_count[] return[i64] {
    hook_unset["use_mod_count"];
    return 0;
}

mut H_use_mod_count: func[] return[i64] = unset_use_mod_count;

public func use_mod_count[] return[i64] {
    return H_use_mod_count[];
}

public func hook_use_mod_count[f: func[] return[i64]] {
    set H_use_mod_count = f;
}

func unset_use_mod_is_header[m: i64] return[i64] {
    hook_unset["use_mod_is_header"];
    return 0;
}

mut H_use_mod_is_header: func[i64] return[i64] = unset_use_mod_is_header;

public func use_mod_is_header[m: i64] return[i64] {
    return H_use_mod_is_header[m];
}

public func hook_use_mod_is_header[f: func[i64] return[i64]] {
    set H_use_mod_is_header = f;
}

func unset_use_mod_path[m: i64] return[cstr] {
    hook_unset["use_mod_path"];
    return "";
}

mut H_use_mod_path: func[i64] return[cstr] = unset_use_mod_path;

public func use_mod_path[m: i64] return[cstr] {
    return H_use_mod_path[m];
}

public func hook_use_mod_path[f: func[i64] return[cstr]] {
    set H_use_mod_path = f;
}

func unset_use_nlib[] return[i64] {
    hook_unset["use_nlib"];
    return 0;
}

mut H_use_nlib: func[] return[i64] = unset_use_nlib;

public func use_nlib[] return[i64] {
    return H_use_nlib[];
}

public func hook_use_nlib[f: func[] return[i64]] {
    set H_use_nlib = f;
}

func unset_use_ntopo[] return[i64] {
    hook_unset["use_ntopo"];
    return 0;
}

mut H_use_ntopo: func[] return[i64] = unset_use_ntopo;

public func use_ntopo[] return[i64] {
    return H_use_ntopo[];
}

public func hook_use_ntopo[f: func[] return[i64]] {
    set H_use_ntopo = f;
}

func unset_use_topo_at[i: i64] return[i64] {
    hook_unset["use_topo_at"];
    return 0;
}

mut H_use_topo_at: func[i64] return[i64] = unset_use_topo_at;

public func use_topo_at[i: i64] return[i64] {
    return H_use_topo_at[i];
}

public func hook_use_topo_at[f: func[i64] return[i64]] {
    set H_use_topo_at = f;
}

// ── features::zork::check ───────────────────────────────────────────────

func unset_zork_lang_decl_row[code: i64] {
    hook_unset["zork_lang_decl_row"];
}

mut H_zork_lang_decl_row: func[i64] return[void] = unset_zork_lang_decl_row;

public func zork_lang_decl_row[code: i64] {
    H_zork_lang_decl_row[code];
}

public func hook_zork_lang_decl_row[f: func[i64] return[void]] {
    set H_zork_lang_decl_row = f;
}

// ── infrastructure::context::ctx ────────────────────────────────────────

func unset_ctx_target_is[tgt: i64] return[i64] {
    hook_unset["ctx_target_is"];
    return 0;
}

mut H_ctx_target_is: func[i64] return[i64] = unset_ctx_target_is;

public func ctx_target_is[tgt: i64] return[i64] {
    return H_ctx_target_is[tgt];
}

public func hook_ctx_target_is[f: func[i64] return[i64]] {
    set H_ctx_target_is = f;
}

// ── infrastructure::lexer::comments ─────────────────────────────────────

func unset_lex_block_comment[p: i64, se: i64] return[i64] {
    hook_unset["lex_block_comment"];
    return 0;
}

mut H_lex_block_comment: func[i64, i64] return[i64] = unset_lex_block_comment;

public func lex_block_comment[p: i64, se: i64] return[i64] {
    return H_lex_block_comment[p, se];
}

public func hook_lex_block_comment[f: func[i64, i64] return[i64]] {
    set H_lex_block_comment = f;
}

func unset_lex_line_comment[p: i64, se: i64] return[i64] {
    hook_unset["lex_line_comment"];
    return 0;
}

mut H_lex_line_comment: func[i64, i64] return[i64] = unset_lex_line_comment;

public func lex_line_comment[p: i64, se: i64] return[i64] {
    return H_lex_line_comment[p, se];
}

public func hook_lex_line_comment[f: func[i64, i64] return[i64]] {
    set H_lex_line_comment = f;
}

// ── infrastructure::lexer::idents ───────────────────────────────────────

func unset_lex_ident[p: i64, se: i64] return[i64] {
    hook_unset["lex_ident"];
    return 0;
}

mut H_lex_ident: func[i64, i64] return[i64] = unset_lex_ident;

public func lex_ident[p: i64, se: i64] return[i64] {
    return H_lex_ident[p, se];
}

public func hook_lex_ident[f: func[i64, i64] return[i64]] {
    set H_lex_ident = f;
}

func unset_lex_ident_start_at[p: i64, se: i64] return[i64] {
    hook_unset["lex_ident_start_at"];
    return 0;
}

mut H_lex_ident_start_at: func[i64, i64] return[i64] = unset_lex_ident_start_at;

public func lex_ident_start_at[p: i64, se: i64] return[i64] {
    return H_lex_ident_start_at[p, se];
}

public func hook_lex_ident_start_at[f: func[i64, i64] return[i64]] {
    set H_lex_ident_start_at = f;
}

func unset_lex_ident_unicode[q0: i64, se: i64] return[i64] {
    hook_unset["lex_ident_unicode"];
    return 0;
}

mut H_lex_ident_unicode: func[i64, i64] return[i64] = unset_lex_ident_unicode;

public func lex_ident_unicode[q0: i64, se: i64] return[i64] {
    return H_lex_ident_unicode[q0, se];
}

public func hook_lex_ident_unicode[f: func[i64, i64] return[i64]] {
    set H_lex_ident_unicode = f;
}

func unset_lex_non_ascii[p: i64, se: i64] return[i64] {
    hook_unset["lex_non_ascii"];
    return 0;
}

mut H_lex_non_ascii: func[i64, i64] return[i64] = unset_lex_non_ascii;

public func lex_non_ascii[p: i64, se: i64] return[i64] {
    return H_lex_non_ascii[p, se];
}

public func hook_lex_non_ascii[f: func[i64, i64] return[i64]] {
    set H_lex_non_ascii = f;
}

// ── infrastructure::lexer::numbers ──────────────────────────────────────

func unset_lex_number[p: i64, se: i64] return[i64] {
    hook_unset["lex_number"];
    return 0;
}

mut H_lex_number: func[i64, i64] return[i64] = unset_lex_number;

public func lex_number[p: i64, se: i64] return[i64] {
    return H_lex_number[p, se];
}

public func hook_lex_number[f: func[i64, i64] return[i64]] {
    set H_lex_number = f;
}

func unset_lex_number_is_float[] return[i64] {
    hook_unset["lex_number_is_float"];
    return 0;
}

mut H_lex_number_is_float: func[] return[i64] = unset_lex_number_is_float;

public func lex_number_is_float[] return[i64] {
    return H_lex_number_is_float[];
}

public func hook_lex_number_is_float[f: func[] return[i64]] {
    set H_lex_number_is_float = f;
}

// ── infrastructure::lexer::quoted ───────────────────────────────────────

func unset_lex_char[p: i64, se: i64, is_byte: i64] return[i64] {
    hook_unset["lex_char"];
    return 0;
}

mut H_lex_char: func[i64, i64, i64] return[i64] = unset_lex_char;

public func lex_char[p: i64, se: i64, is_byte: i64] return[i64] {
    return H_lex_char[p, se, is_byte];
}

public func hook_lex_char[f: func[i64, i64, i64] return[i64]] {
    set H_lex_char = f;
}

func unset_lex_string[p: i64, se: i64, escapes: i64] return[i64] {
    hook_unset["lex_string"];
    return 0;
}

mut H_lex_string: func[i64, i64, i64] return[i64] = unset_lex_string;

public func lex_string[p: i64, se: i64, escapes: i64] return[i64] {
    return H_lex_string[p, se, escapes];
}

public func hook_lex_string[f: func[i64, i64, i64] return[i64]] {
    set H_lex_string = f;
}

// ── infrastructure::lexer::scanner ──────────────────────────────────────

func unset_hex_val[c: i64] return[i64] {
    hook_unset["hex_val"];
    return 0;
}

mut H_hex_val: func[i64] return[i64] = unset_hex_val;

public func hex_val[c: i64] return[i64] {
    return H_hex_val[c];
}

public func hook_hex_val[f: func[i64] return[i64]] {
    set H_hex_val = f;
}

func unset_lex_kw_find[p: i64, n: i64] return[i64] {
    hook_unset["lex_kw_find"];
    return 0;
}

mut H_lex_kw_find: func[i64, i64] return[i64] = unset_lex_kw_find;

public func lex_kw_find[p: i64, n: i64] return[i64] {
    return H_lex_kw_find[p, n];
}

public func hook_lex_kw_find[f: func[i64, i64] return[i64]] {
    set H_lex_kw_find = f;
}

func unset_lex_kw_put[p_text: cstr, n: i64, kind: i64] {
    hook_unset["lex_kw_put"];
}

mut H_lex_kw_put: func[cstr, i64, i64] return[void] = unset_lex_kw_put;

public func lex_kw_put[p_text: cstr, n: i64, kind: i64] {
    H_lex_kw_put[p_text, n, kind];
}

public func hook_lex_kw_put[f: func[cstr, i64, i64] return[void]] {
    set H_lex_kw_put = f;
}

// ── infrastructure::lexer::source ───────────────────────────────────────

func unset_lex_check_source[data: i64, n: i64] return[i64] {
    hook_unset["lex_check_source"];
    return 0;
}

mut H_lex_check_source: func[i64, i64] return[i64] = unset_lex_check_source;

public func lex_check_source[data: i64, n: i64] return[i64] {
    return H_lex_check_source[data, n];
}

public func hook_lex_check_source[f: func[i64, i64] return[i64]] {
    set H_lex_check_source = f;
}

// ── infrastructure::parser::program ─────────────────────────────────────

func unset_gget_G_attr_flags[] return[i64] {
    hook_unset["gget_G_attr_flags"];
    return 0;
}

mut H_gget_G_attr_flags: func[] return[i64] = unset_gget_G_attr_flags;

public func gget_G_attr_flags[] return[i64] {
    return H_gget_G_attr_flags[];
}

public func hook_gget_G_attr_flags[f: func[] return[i64]] {
    set H_gget_G_attr_flags = f;
}

func unset_gget_G_frag[] return[i64] {
    hook_unset["gget_G_frag"];
    return 0;
}

mut H_gget_G_frag: func[] return[i64] = unset_gget_G_frag;

public func gget_G_frag[] return[i64] {
    return H_gget_G_frag[];
}

public func hook_gget_G_frag[f: func[] return[i64]] {
    set H_gget_G_frag = f;
}

func unset_gget_G_last_err[] return[i64] {
    hook_unset["gget_G_last_err"];
    return 0;
}

mut H_gget_G_last_err: func[] return[i64] = unset_gget_G_last_err;

public func gget_G_last_err[] return[i64] {
    return H_gget_G_last_err[];
}

public func hook_gget_G_last_err[f: func[] return[i64]] {
    set H_gget_G_last_err = f;
}

func unset_gset_G_attr_flags[v: i64] {
    hook_unset["gset_G_attr_flags"];
}

mut H_gset_G_attr_flags: func[i64] return[void] = unset_gset_G_attr_flags;

public func gset_G_attr_flags[v: i64] {
    H_gset_G_attr_flags[v];
}

public func hook_gset_G_attr_flags[f: func[i64] return[void]] {
    set H_gset_G_attr_flags = f;
}

func unset_gset_G_frag[v: i64] {
    hook_unset["gset_G_frag"];
}

mut H_gset_G_frag: func[i64] return[void] = unset_gset_G_frag;

public func gset_G_frag[v: i64] {
    H_gset_G_frag[v];
}

public func hook_gset_G_frag[f: func[i64] return[void]] {
    set H_gset_G_frag = f;
}

func unset_gset_G_last_err[v: i64] {
    hook_unset["gset_G_last_err"];
}

mut H_gset_G_last_err: func[i64] return[void] = unset_gset_G_last_err;

public func gset_G_last_err[v: i64] {
    H_gset_G_last_err[v];
}

public func hook_gset_G_last_err[f: func[i64] return[void]] {
    set H_gset_G_last_err = f;
}

func unset_is_decl_kw[k: i64] return[i64] {
    hook_unset["is_decl_kw"];
    return 0;
}

mut H_is_decl_kw: func[i64] return[i64] = unset_is_decl_kw;

public func is_decl_kw[k: i64] return[i64] {
    return H_is_decl_kw[k];
}

public func hook_is_decl_kw[f: func[i64] return[i64]] {
    set H_is_decl_kw = f;
}

func unset_looks_like_decl[] return[i64] {
    hook_unset["looks_like_decl"];
    return 0;
}

mut H_looks_like_decl: func[] return[i64] = unset_looks_like_decl;

public func looks_like_decl[] return[i64] {
    return H_looks_like_decl[];
}

public func hook_looks_like_decl[f: func[] return[i64]] {
    set H_looks_like_decl = f;
}

func unset_op_call_removed[] {
    hook_unset["op_call_removed"];
}

mut H_op_call_removed: func[] return[void] = unset_op_call_removed;

public func op_call_removed[] {
    H_op_call_removed[];
}

public func hook_op_call_removed[f: func[] return[void]] {
    set H_op_call_removed = f;
}

func unset_parse_item[] return[i64] {
    hook_unset["parse_item"];
    return 0;
}

mut H_parse_item: func[] return[i64] = unset_parse_item;

public func parse_item[] return[i64] {
    return H_parse_item[];
}

public func hook_parse_item[f: func[] return[i64]] {
    set H_parse_item = f;
}

func unset_parse_modifiers[] return[i64] {
    hook_unset["parse_modifiers"];
    return 0;
}

mut H_parse_modifiers: func[] return[i64] = unset_parse_modifiers;

public func parse_modifiers[] return[i64] {
    return H_parse_modifiers[];
}

public func hook_parse_modifiers[f: func[] return[i64]] {
    set H_parse_modifiers = f;
}

func unset_parse_opaque[] return[i64] {
    hook_unset["parse_opaque"];
    return 0;
}

mut H_parse_opaque: func[] return[i64] = unset_parse_opaque;

public func parse_opaque[] return[i64] {
    return H_parse_opaque[];
}

public func hook_parse_opaque[f: func[] return[i64]] {
    set H_parse_opaque = f;
}

func unset_parse_program[toks: i64, ntoks: i64, src: i64, fragment: i64] return[i64] {
    hook_unset["parse_program"];
    return 0;
}

mut H_parse_program: func[i64, i64, i64, i64] return[i64] = unset_parse_program;

public func parse_program[toks: i64, ntoks: i64, src: i64, fragment: i64] return[i64] {
    return H_parse_program[toks, ntoks, src, fragment];
}

public func hook_parse_program[f: func[i64, i64, i64, i64] return[i64]] {
    set H_parse_program = f;
}

func unset_parse_raw_body[kind: i64, p: i64, n: i64] return[i64] {
    hook_unset["parse_raw_body"];
    return 0;
}

mut H_parse_raw_body: func[i64, i64, i64] return[i64] = unset_parse_raw_body;

public func parse_raw_body[kind: i64, p: i64, n: i64] return[i64] {
    return H_parse_raw_body[kind, p, n];
}

public func hook_parse_raw_body[f: func[i64, i64, i64] return[i64]] {
    set H_parse_raw_body = f;
}

func unset_parse_stmt[] return[i64] {
    hook_unset["parse_stmt"];
    return 0;
}

mut H_parse_stmt: func[] return[i64] = unset_parse_stmt;

public func parse_stmt[] return[i64] {
    return H_parse_stmt[];
}

public func hook_parse_stmt[f: func[] return[i64]] {
    set H_parse_stmt = f;
}

// ── infrastructure::sema::driver ────────────────────────────────────────

func unset_gget_G_in_post[] return[i64] {
    hook_unset["gget_G_in_post"];
    return 0;
}

mut H_gget_G_in_post: func[] return[i64] = unset_gget_G_in_post;

public func gget_G_in_post[] return[i64] {
    return H_gget_G_in_post[];
}

public func hook_gget_G_in_post[f: func[] return[i64]] {
    set H_gget_G_in_post = f;
}

func unset_gget_G_modprog[] return[i64] {
    hook_unset["gget_G_modprog"];
    return 0;
}

mut H_gget_G_modprog: func[] return[i64] = unset_gget_G_modprog;

public func gget_G_modprog[] return[i64] {
    return H_gget_G_modprog[];
}

public func hook_gget_G_modprog[f: func[] return[i64]] {
    set H_gget_G_modprog = f;
}

func unset_gget_G_nslot[] return[i64] {
    hook_unset["gget_G_nslot"];
    return 0;
}

mut H_gget_G_nslot: func[] return[i64] = unset_gget_G_nslot;

public func gget_G_nslot[] return[i64] {
    return H_gget_G_nslot[];
}

public func hook_gget_G_nslot[f: func[] return[i64]] {
    set H_gget_G_nslot = f;
}

func unset_gset_G_in_post[v: i64] {
    hook_unset["gset_G_in_post"];
}

mut H_gset_G_in_post: func[i64] return[void] = unset_gset_G_in_post;

public func gset_G_in_post[v: i64] {
    H_gset_G_in_post[v];
}

public func hook_gset_G_in_post[f: func[i64] return[void]] {
    set H_gset_G_in_post = f;
}

func unset_gset_G_modprog[v: i64] {
    hook_unset["gset_G_modprog"];
}

mut H_gset_G_modprog: func[i64] return[void] = unset_gset_G_modprog;

public func gset_G_modprog[v: i64] {
    H_gset_G_modprog[v];
}

public func hook_gset_G_modprog[f: func[i64] return[void]] {
    set H_gset_G_modprog = f;
}

func unset_gset_G_nslot[v: i64] {
    hook_unset["gset_G_nslot"];
}

mut H_gset_G_nslot: func[i64] return[void] = unset_gset_G_nslot;

public func gset_G_nslot[v: i64] {
    H_gset_G_nslot[v];
}

public func hook_gset_G_nslot[f: func[i64] return[void]] {
    set H_gset_G_nslot = f;
}

func unset_sema_ensure_checked[fn: i64] {
    hook_unset["sema_ensure_checked"];
}

mut H_sema_ensure_checked: func[i64] return[void] = unset_sema_ensure_checked;

public func sema_ensure_checked[fn: i64] {
    H_sema_ensure_checked[fn];
}

public func hook_sema_ensure_checked[f: func[i64] return[void]] {
    set H_sema_ensure_checked = f;
}

func unset_sema_pass_item[it: i64, which: i64, module: i64] {
    hook_unset["sema_pass_item"];
}

mut H_sema_pass_item: func[i64, i64, i64] return[void] = unset_sema_pass_item;

public func sema_pass_item[it: i64, which: i64, module: i64] {
    H_sema_pass_item[it, which, module];
}

public func hook_sema_pass_item[f: func[i64, i64, i64] return[void]] {
    set H_sema_pass_item = f;
}

// ── infrastructure::sema::statements ────────────────────────────────────

func unset_check_block[b: i64] {
    hook_unset["check_block"];
}

mut H_check_block: func[i64] return[void] = unset_check_block;

public func check_block[b: i64] {
    H_check_block[b];
}

public func hook_check_block[f: func[i64] return[void]] {
    set H_check_block = f;
}

func unset_check_block_stmts[first: i64, top: i64] {
    hook_unset["check_block_stmts"];
}

mut H_check_block_stmts: func[i64, i64] return[void] = unset_check_block_stmts;

public func check_block_stmts[first: i64, top: i64] {
    H_check_block_stmts[first, top];
}

public func hook_check_block_stmts[f: func[i64, i64] return[void]] {
    set H_check_block_stmts = f;
}

func unset_check_stmt[s: i64] {
    hook_unset["check_stmt"];
}

mut H_check_stmt: func[i64] return[void] = unset_check_stmt;

public func check_stmt[s: i64] {
    H_check_stmt[s];
}

public func hook_check_stmt[f: func[i64] return[void]] {
    set H_check_stmt = f;
}

func unset_gget_G_fn_ret[] return[i64] {
    hook_unset["gget_G_fn_ret"];
    return 0;
}

mut H_gget_G_fn_ret: func[] return[i64] = unset_gget_G_fn_ret;

public func gget_G_fn_ret[] return[i64] {
    return H_gget_G_fn_ret[];
}

public func hook_gget_G_fn_ret[f: func[] return[i64]] {
    set H_gget_G_fn_ret = f;
}

func unset_gget_G_loop[] return[i64] {
    hook_unset["gget_G_loop"];
    return 0;
}

mut H_gget_G_loop: func[] return[i64] = unset_gget_G_loop;

public func gget_G_loop[] return[i64] {
    return H_gget_G_loop[];
}

public func hook_gget_G_loop[f: func[] return[i64]] {
    set H_gget_G_loop = f;
}

func unset_gget_G_unsafe_depth[] return[i64] {
    hook_unset["gget_G_unsafe_depth"];
    return 0;
}

mut H_gget_G_unsafe_depth: func[] return[i64] = unset_gget_G_unsafe_depth;

public func gget_G_unsafe_depth[] return[i64] {
    return H_gget_G_unsafe_depth[];
}

public func hook_gget_G_unsafe_depth[f: func[] return[i64]] {
    set H_gget_G_unsafe_depth = f;
}

func unset_gset_G_fn_ret[v: i64] {
    hook_unset["gset_G_fn_ret"];
}

mut H_gset_G_fn_ret: func[i64] return[void] = unset_gset_G_fn_ret;

public func gset_G_fn_ret[v: i64] {
    H_gset_G_fn_ret[v];
}

public func hook_gset_G_fn_ret[f: func[i64] return[void]] {
    set H_gset_G_fn_ret = f;
}

func unset_gset_G_loop[v: i64] {
    hook_unset["gset_G_loop"];
}

mut H_gset_G_loop: func[i64] return[void] = unset_gset_G_loop;

public func gset_G_loop[v: i64] {
    H_gset_G_loop[v];
}

public func hook_gset_G_loop[f: func[i64] return[void]] {
    set H_gset_G_loop = f;
}

func unset_unsafe_block_used[] {
    hook_unset["unsafe_block_used"];
}

mut H_unsafe_block_used: func[] return[void] = unset_unsafe_block_used;

public func unsafe_block_used[] {
    H_unsafe_block_used[];
}

public func hook_unsafe_block_used[f: func[] return[void]] {
    set H_unsafe_block_used = f;
}

// ── infrastructure::sigil::program ──────────────────────────────────────

func unset_gget_G_data[] return[i64] {
    hook_unset["gget_G_data"];
    return 0;
}

mut H_gget_G_data: func[] return[i64] = unset_gget_G_data;

public func gget_G_data[] return[i64] {
    return H_gget_G_data[];
}

public func hook_gget_G_data[f: func[] return[i64]] {
    set H_gget_G_data = f;
}

func unset_gget_G_ginst[] return[i64] {
    hook_unset["gget_G_ginst"];
    return 0;
}

mut H_gget_G_ginst: func[] return[i64] = unset_gget_G_ginst;

public func gget_G_ginst[] return[i64] {
    return H_gget_G_ginst[];
}

public func hook_gget_G_ginst[f: func[] return[i64]] {
    set H_gget_G_ginst = f;
}

func unset_gget_G_types[] return[i64] {
    hook_unset["gget_G_types"];
    return 0;
}

mut H_gget_G_types: func[] return[i64] = unset_gget_G_types;

public func gget_G_types[] return[i64] {
    return H_gget_G_types[];
}

public func hook_gget_G_types[f: func[] return[i64]] {
    set H_gget_G_types = f;
}

func unset_gset_G_uses_c[v: i64] {
    hook_unset["gset_G_uses_c"];
}

mut H_gset_G_uses_c: func[i64] return[void] = unset_gset_G_uses_c;

public func gset_G_uses_c[v: i64] {
    H_gset_G_uses_c[v];
}

public func hook_gset_G_uses_c[f: func[i64] return[void]] {
    set H_gset_G_uses_c = f;
}

// ── infrastructure::sigil::statements ───────────────────────────────────

func unset_gen_block[b: i64] {
    hook_unset["gen_block"];
}

mut H_gen_block: func[i64] return[void] = unset_gen_block;

public func gen_block[b: i64] {
    H_gen_block[b];
}

public func hook_gen_block[f: func[i64] return[void]] {
    set H_gen_block = f;
}

func unset_gen_stmt[s: i64] {
    hook_unset["gen_stmt"];
}

mut H_gen_stmt: func[i64] return[void] = unset_gen_stmt;

public func gen_stmt[s: i64] {
    H_gen_stmt[s];
}

public func hook_gen_stmt[f: func[i64] return[void]] {
    set H_gen_stmt = f;
}

func unset_gget_G_depth[] return[i64] {
    hook_unset["gget_G_depth"];
    return 0;
}

mut H_gget_G_depth: func[] return[i64] = unset_gget_G_depth;

public func gget_G_depth[] return[i64] {
    return H_gget_G_depth[];
}

public func hook_gget_G_depth[f: func[] return[i64]] {
    set H_gget_G_depth = f;
}

// ── infrastructure::types::database ─────────────────────────────────────

func unset_assignable[src: i64, dst: i64] return[i64] {
    hook_unset["assignable"];
    return 0;
}

mut H_assignable: func[i64, i64] return[i64] = unset_assignable;

public func assignable[src: i64, dst: i64] return[i64] {
    return H_assignable[src, dst];
}

public func hook_assignable[f: func[i64, i64] return[i64]] {
    set H_assignable = f;
}

func unset_gget_G_lhash[] return[i64] {
    hook_unset["gget_G_lhash"];
    return 0;
}

mut H_gget_G_lhash: func[] return[i64] = unset_gget_G_lhash;

public func gget_G_lhash[] return[i64] {
    return H_gget_G_lhash[];
}

public func hook_gget_G_lhash[f: func[] return[i64]] {
    set H_gget_G_lhash = f;
}

func unset_ty_bool[] return[i64] {
    hook_unset["ty_bool"];
    return 0;
}

mut H_ty_bool: func[] return[i64] = unset_ty_bool;

public func ty_bool[] return[i64] {
    return H_ty_bool[];
}

public func hook_ty_bool[f: func[] return[i64]] {
    set H_ty_bool = f;
}

func unset_ty_cons[item: i64, rest: i64] return[i64] {
    hook_unset["ty_cons"];
    return 0;
}

mut H_ty_cons: func[i64, i64] return[i64] = unset_ty_cons;

public func ty_cons[item: i64, rest: i64] return[i64] {
    return H_ty_cons[item, rest];
}

public func hook_ty_cons[f: func[i64, i64] return[i64]] {
    set H_ty_cons = f;
}

func unset_ty_i64[] return[i64] {
    hook_unset["ty_i64"];
    return 0;
}

mut H_ty_i64: func[] return[i64] = unset_ty_i64;

public func ty_i64[] return[i64] {
    return H_ty_i64[];
}

public func hook_ty_i64[f: func[] return[i64]] {
    set H_ty_i64 = f;
}

func unset_ty_name[t: i64] return[cstr] {
    hook_unset["ty_name"];
    return "";
}

mut H_ty_name: func[i64] return[cstr] = unset_ty_name;

public func ty_name[t: i64] return[cstr] {
    return H_ty_name[t];
}

public func hook_ty_name[f: func[i64] return[cstr]] {
    set H_ty_name = f;
}

func unset_ty_sig[t: i64] return[cstr] {
    hook_unset["ty_sig"];
    return "";
}

mut H_ty_sig: func[i64] return[cstr] = unset_ty_sig;

public func ty_sig[t: i64] return[cstr] {
    return H_ty_sig[t];
}

public func hook_ty_sig[f: func[i64] return[cstr]] {
    set H_ty_sig = f;
}

func unset_ty_size[t: i64] return[i64] {
    hook_unset["ty_size"];
    return 0;
}

mut H_ty_size: func[i64] return[i64] = unset_ty_size;

public func ty_size[t: i64] return[i64] {
    return H_ty_size[t];
}

public func hook_ty_size[f: func[i64] return[i64]] {
    set H_ty_size = f;
}

// ── infrastructure::types::unions ───────────────────────────────────────

func unset_infer_set_add[iset: i64, e: i64] {
    hook_unset["infer_set_add"];
}

mut H_infer_set_add: func[i64, i64] return[void] = unset_infer_set_add;

public func infer_set_add[iset: i64, e: i64] {
    H_infer_set_add[iset, e];
}

public func hook_infer_set_add[f: func[i64, i64] return[void]] {
    set H_infer_set_add = f;
}

func unset_is_infer_set[t: i64] return[i64] {
    hook_unset["is_infer_set"];
    return 0;
}

mut H_is_infer_set: func[i64] return[i64] = unset_is_infer_set;

public func is_infer_set[t: i64] return[i64] {
    return H_is_infer_set[t];
}

public func hook_is_infer_set[f: func[i64] return[i64]] {
    set H_is_infer_set = f;
}

func unset_is_tag_union[t: i64] return[i64] {
    hook_unset["is_tag_union"];
    return 0;
}

mut H_is_tag_union: func[i64] return[i64] = unset_is_tag_union;

public func is_tag_union[t: i64] return[i64] {
    return H_is_tag_union[t];
}

public func hook_is_tag_union[f: func[i64] return[i64]] {
    set H_is_tag_union = f;
}

func unset_tuple_align[t: i64] return[i64] {
    hook_unset["tuple_align"];
    return 0;
}

mut H_tuple_align: func[i64] return[i64] = unset_tuple_align;

public func tuple_align[t: i64] return[i64] {
    return H_tuple_align[t];
}

public func hook_tuple_align[f: func[i64] return[i64]] {
    set H_tuple_align = f;
}

func unset_tuple_size[t: i64] return[i64] {
    hook_unset["tuple_size"];
    return 0;
}

mut H_tuple_size: func[i64] return[i64] = unset_tuple_size;

public func tuple_size[t: i64] return[i64] {
    return H_tuple_size[t];
}

public func hook_tuple_size[f: func[i64] return[i64]] {
    set H_tuple_size = f;
}

func unset_union_find_type[t: i64, pt: i64] return[i64] {
    hook_unset["union_find_type"];
    return 0;
}

mut H_union_find_type: func[i64, i64] return[i64] = unset_union_find_type;

public func union_find_type[t: i64, pt: i64] return[i64] {
    return H_union_find_type[t, pt];
}

public func hook_union_find_type[f: func[i64, i64] return[i64]] {
    set H_union_find_type = f;
}

func unset_union_niche[t: i64] return[i64] {
    hook_unset["union_niche"];
    return 0;
}

mut H_union_niche: func[i64] return[i64] = unset_union_niche;

public func union_niche[t: i64] return[i64] {
    return H_union_niche[t];
}

public func hook_union_niche[f: func[i64] return[i64]] {
    set H_union_niche = f;
}

func unset_union_payload_align[t: i64] return[i64] {
    hook_unset["union_payload_align"];
    return 0;
}

mut H_union_payload_align: func[i64] return[i64] = unset_union_payload_align;

public func union_payload_align[t: i64] return[i64] {
    return H_union_payload_align[t];
}

public func hook_union_payload_align[f: func[i64] return[i64]] {
    set H_union_payload_align = f;
}

func unset_union_payload_off[t: i64] return[i64] {
    hook_unset["union_payload_off"];
    return 0;
}

mut H_union_payload_off: func[i64] return[i64] = unset_union_payload_off;

public func union_payload_off[t: i64] return[i64] {
    return H_union_payload_off[t];
}

public func hook_union_payload_off[f: func[i64] return[i64]] {
    set H_union_payload_off = f;
}

func unset_union_payload_size[t: i64] return[i64] {
    hook_unset["union_payload_size"];
    return 0;
}

mut H_union_payload_size: func[i64] return[i64] = unset_union_payload_size;

public func union_payload_size[t: i64] return[i64] {
    return H_union_payload_size[t];
}

public func hook_union_payload_size[f: func[i64] return[i64]] {
    set H_union_payload_size = f;
}

func unset_union_subset[a: i64, b: i64] return[i64] {
    hook_unset["union_subset"];
    return 0;
}

mut H_union_subset: func[i64, i64] return[i64] = unset_union_subset;

public func union_subset[a: i64, b: i64] return[i64] {
    return H_union_subset[a, b];
}

public func hook_union_subset[f: func[i64, i64] return[i64]] {
    set H_union_subset = f;
}

func unset_union_tag_size[t: i64] return[i64] {
    hook_unset["union_tag_size"];
    return 0;
}

mut H_union_tag_size: func[i64] return[i64] = unset_union_tag_size;

public func union_tag_size[t: i64] return[i64] {
    return H_union_tag_size[t];
}

public func hook_union_tag_size[f: func[i64] return[i64]] {
    set H_union_tag_size = f;
}
