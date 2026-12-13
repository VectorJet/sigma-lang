/* insnprof: an exact instruction-count profiler for single-threaded x86-64
 * guests under qemu-user. Self cost per translated block, inclusive cost
 * and call edges through a shadow call stack (calls detected by opcode,
 * the callee is the next block executed; ret pops).
 *
 *   bench/harness/insnprof/insnprof.sigs prof.txt ./prog args   (builds qemu and this plugin)
 *
 * Output lines: "B <tb vaddr> <insns executed>", "I <fn> <inclusive>",
 * "E <caller> <callee> <calls> <inclusive>". Symbolize with bench/harness/insnprof/insnprof_report.sigs.
 */
#include <glib.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <qemu-plugin.h>

QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;

typedef struct {
    uint64_t vaddr;
    uint64_t ninsns;
    uint64_t execs;
} TB;

typedef struct {
    uint64_t fn;
    uint64_t start;
    uint64_t caller;
} Frame;

typedef struct {
    uint64_t calls;
    uint64_t incl;
} Edge;

static GHashTable *tbs;       /* vaddr -> TB */
static GHashTable *incl;      /* fn -> uint64 inclusive */
static GHashTable *depth;     /* fn -> active frames */
static GHashTable *edges;     /* "caller:callee" -> Edge */
static Frame *stack;
static size_t nstack, capstack;
static uint64_t cost;
static int pending_call;
static const char *out_path = "insnprof.txt";

static uint64_t *u64_slot(GHashTable *h, uint64_t k)
{
    uint64_t *v = g_hash_table_lookup(h, GSIZE_TO_POINTER(k));
    if (!v) {
        v = g_new0(uint64_t, 1);
        g_hash_table_insert(h, GSIZE_TO_POINTER(k), v);
    }
    return v;
}

static void tb_exec(unsigned int vcpu, void *udata)
{
    TB *tb = udata;
    tb->execs++;
    cost += tb->ninsns;
    if (pending_call) {
        pending_call = 0;
        if (nstack == capstack) {
            capstack = capstack ? capstack * 2 : 1024;
            stack = realloc(stack, capstack * sizeof(Frame));
        }
        Frame *f = &stack[nstack++];
        f->fn = tb->vaddr;
        f->start = cost - tb->ninsns;
        f->caller = nstack > 1 ? stack[nstack - 2].fn : 0;
        (*u64_slot(depth, f->fn))++;
    }
}

static void on_call(unsigned int vcpu, void *udata)
{
    pending_call = 1;
}

static void on_ret(unsigned int vcpu, void *udata)
{
    if (nstack == 0) {
        return;
    }
    Frame *f = &stack[--nstack];
    uint64_t c = cost - f->start;
    uint64_t *d = u64_slot(depth, f->fn);
    (*d)--;
    if (*d == 0) {
        *u64_slot(incl, f->fn) += c;
    }
    char key[48];
    snprintf(key, sizeof key, "%" PRIx64 ":%" PRIx64, f->caller, f->fn);
    Edge *e = g_hash_table_lookup(edges, key);
    if (!e) {
        e = g_new0(Edge, 1);
        g_hash_table_insert(edges, g_strdup(key), e);
    }
    e->calls++;
    e->incl += c;
}

static void tb_trans(qemu_plugin_id_t id, struct qemu_plugin_tb *tb)
{
    uint64_t va = qemu_plugin_tb_vaddr(tb);
    TB *t = g_hash_table_lookup(tbs, GSIZE_TO_POINTER(va));
    if (!t) {
        t = g_new0(TB, 1);
        t->vaddr = va;
        g_hash_table_insert(tbs, GSIZE_TO_POINTER(va), t);
    }
    t->ninsns = qemu_plugin_tb_n_insns(tb);
    qemu_plugin_register_vcpu_tb_exec_cb(tb, tb_exec, QEMU_PLUGIN_CB_NO_REGS, t);
    for (size_t i = 0; i < qemu_plugin_tb_n_insns(tb); i++) {
        struct qemu_plugin_insn *insn = qemu_plugin_tb_get_insn(tb, i);
        uint8_t b[4] = {0};
        size_t n = qemu_plugin_insn_data(insn, b, sizeof b);
        size_t k = 0;
        while (k < n && (b[k] == 0x66 || (b[k] & 0xf0) == 0x40)) {
            k++;   /* operand-size / REX prefixes */
        }
        if (k >= n) {
            continue;
        }
        int is_call = b[k] == 0xe8 || (b[k] == 0xff && k + 1 < n && ((b[k + 1] >> 3) & 7) == 2);
        int is_ret = b[k] == 0xc3 || b[k] == 0xc2;
        if (is_call) {
            qemu_plugin_register_vcpu_insn_exec_cb(insn, on_call, QEMU_PLUGIN_CB_NO_REGS, NULL);
        } else if (is_ret) {
            qemu_plugin_register_vcpu_insn_exec_cb(insn, on_ret, QEMU_PLUGIN_CB_NO_REGS, NULL);
        }
    }
}

static void at_exit(qemu_plugin_id_t id, void *p)
{
    FILE *f = fopen(out_path, "w");
    if (!f) {
        return;
    }
    GHashTableIter it;
    gpointer k, v;
    g_hash_table_iter_init(&it, tbs);
    while (g_hash_table_iter_next(&it, &k, &v)) {
        TB *t = v;
        if (t->execs) {
            fprintf(f, "B %" PRIx64 " %" PRIu64 "\n", t->vaddr, t->execs * t->ninsns);
        }
    }
    /* frames still open at exit (main and its callers) */
    while (nstack > 0) {
        on_ret(0, NULL);
    }
    g_hash_table_iter_init(&it, incl);
    while (g_hash_table_iter_next(&it, &k, &v)) {
        fprintf(f, "I %" PRIx64 " %" PRIu64 "\n", (uint64_t)GPOINTER_TO_SIZE(k), *(uint64_t *)v);
    }
    g_hash_table_iter_init(&it, edges);
    while (g_hash_table_iter_next(&it, &k, &v)) {
        Edge *e = v;
        char *c = strchr((char *)k, ':');
        *c = ' ';
        fprintf(f, "E %s %" PRIu64 " %" PRIu64 "\n", (char *)k, e->calls, e->incl);
    }
    fprintf(f, "T %" PRIu64 "\n", cost);
    fclose(f);
}

QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info,
                                           int argc, char **argv)
{
    for (int i = 0; i < argc; i++) {
        if (g_str_has_prefix(argv[i], "out=")) {
            out_path = g_strdup(argv[i] + 4);
        }
    }
    tbs = g_hash_table_new(g_direct_hash, g_direct_equal);
    incl = g_hash_table_new(g_direct_hash, g_direct_equal);
    depth = g_hash_table_new(g_direct_hash, g_direct_equal);
    edges = g_hash_table_new(g_str_hash, g_str_equal);
    qemu_plugin_register_vcpu_tb_trans_cb(id, tb_trans);
    qemu_plugin_register_atexit_cb(id, at_exit, NULL);
    return 0;
}
