/*
 * sigma/sig/sig.h — the C side of `sig`, the single-binary toolchain
 * (tools/sig/link.sh). sigil and sigcc are linked into sig's image, each as one
 * relocatable object whose only global is its renamed main.
 */
#ifndef SIG_H
#define SIG_H

/* sigil's and sigcc's main, renamed when sig is linked (tools/sig/link.sh) */
int sigil_main(int argc, char **argv);
int sigcc_main(int argc, char **argv);

/* this executable's absolute path (/proc/self/exe, else AT_EXECFN) */
const char *sig_self(void);

/*
 * The tree sig's paths start from: a checkout's when sig is
 * <checkout>/build/sig, else the tree packed into sig, unpacked once into
 * $SIGMA_HOME/<id>/ (default ~/.cache/sigma/<id>/). At start:
 * sig_root_find() names it, 1 when it still has to be unpacked: the caller
 * unpacks sig_tree_packed (sig_tree_packed_len bytes of zstd, sig_tree_raw_len
 * unpacked) and hands the result to sig_root_unpack (0, or -1 on failure).
 * sig_root_path() is the tree, with its '/'.
 */
long sig_root_find(void);
const unsigned char *sig_tree_packed(void);
long sig_tree_packed_len(void);
long sig_tree_raw_len(void);
long sig_root_unpack(const unsigned char *raw, long n);
const char *sig_root_path(void);

/*
 * sig started as a tool: argv[0] named sigil or sigcc (a symlink, or a
 * forked child below), or `sig sigil ...` / `sig cc ...` / `sig sigcc ...`.
 * Runs it and returns its status; -1 when argv is not a tool's.
 */
long sig_tool_main(long argc, char **argv);

/*
 * In a forked child about to exec argv: when argv[0] is a tool in sig's
 * image (DIR/sigil or DIR/sigcc, DIR being sig's own directory), run it in
 * place of the exec and exit with its status; env ("NAME=value", or 0) is
 * added to the environment first. Returns when argv is not one of them.
 */
void sig_tool_child(char **argv, const char *env);

/*
 * sigld is Sigma, compiled into sig itself (sigma/sigld/link.sig), so sig's
 * Sigma side runs it. sig_sigld_args: at start, how many leading arguments
 * to drop to get sigld's argv when sig was started as sigld (0: named sigld;
 * 1: `sig ld ...` / `sig sigld ...`; -1: not sigld). argv[0] of the result
 * becomes DIR/sigld. sig_is_sigld: in a forked child, is argv sigld's?
 */
long sig_sigld_args(long argc, char **argv);

/*
 * std's tool drivers are in sig too: started as <root>/build/tools/NAME.runner
 * (no such file; sig_tool_child execs the image under that name), sig runs
 * the driver. sig_runner: 0 build, 1 test, 2 fmt, 3 nit, 4 doc, -1 none.
 */
long sig_runner(char **argv);
long sig_is_sigld(char **argv);

#endif
