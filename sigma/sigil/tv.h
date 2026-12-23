/* tv.h: sigil's translation validation (tv.c), and its evaluator
 * (tveval.c) */

enum { NSlot = 4096, NRun = 16, NStep = 60000, NMem = 1 << 15, NArg = 64 };

typedef struct Out Out;
struct Out {
	int none;     /* no verdict for this run, and why */
	int fault;    /* ... because the run did something undefined */
	char *why;
	int trap;     /* stopped at a trap (division by zero) */
	uint64_t h;   /* hash of the whole trace */
	uint nev;
	uint steps;   /* how long the run was */
	char *last;   /* name of the last event kind, for reports */
	uint64_t callpoi[4096]; /* (call, pointer, offset) keys the original
	                         * read as undefined through a stack pointer,
	                         * an open-addressed set (0: empty) */
	uchar retpoi[4096]; /* bytes of a returned aggregate left undefined */
};

/* the evaluator's state (tveval.c) */
typedef struct MEnt MEnt;
struct MEnt {
	uint64_t a;
	uint epoch;
	uint64_t seed;  /* of the run: what memory nobody wrote holds */
	uint sesc;   /* stack bytes: the escapes before the write */
	uchar v, used;
};

typedef struct St St;
struct St {
	Fn *fn;
	uint64_t *val;
	uchar *poi;
	MEnt *mem;
	uint *used;  /* the slots of mem in use */
	uint nmem;
	uint epoch;
	uint64_t seed;  /* of the run: what memory nobody wrote holds */
	uint sesc;   /* stack pointers given to calls outside any slot */
	uint64_t stk;
	uint64_t *abase, *asize;  /* the stack slots, by address (NSlot) */
	uint nalloc;
	uint64_t argv[NArg];
	uchar argp[NArg];
	uint argsz[NArg];  /* an aggregate passed by value (argc): its size */
	uint narg;
	int sel, selp;
	uint64_t *in;
	uint npar;
	uint maxstep, steps;
	int zcalls;  /* opaque calls return 0 (the paths that check them) */
	int depth;   /* frames of interpreted callees below the function */
	Out *o, *orig0;
	int bail;
	uchar (*vec)[16];  /* a vector temp's lanes (isv set) */
	uchar *isv;
};

/* where things are, in the evaluator's memory: 32-bit targets (arm32)
 * compute pointers at w, so there all of it fits in 32 bits */
typedef struct TvSpace TvSpace;
struct TvSpace {
	uint64_t stk0, stkn;  /* the stack */
	uint64_t sym;         /* data objects, a 64 KiB window each */
	uint64_t symmask;     /* window numbers */
	uint64_t parc, agg;   /* aggregate parameters, aggregate call results */
	int ptr;              /* pointer bytes */
};
extern TvSpace tv_sp;
#define STK0 tv_sp.stk0
#define STKN tv_sp.stkn
void tv_space(void);

/* tveval.c */
uint64_t tv_ref(St *, Ref, int *);
uint64_t tv_mload(St *, uint64_t, int, int *);
void tv_mstore(St *, uint64_t, uint64_t, int);
void tv_bail(St *, char *);
uint64_t tv_norm(int, uint64_t);
/* tvsimd.c: a 128-bit op; 0 to go on, 1 when the run stops */
int tv_qop(St *, Ins *);
int tv_qcopy(St *, Ref to, Ref from);
uint64_t tv_mix(uint64_t, uint64_t);
void tv_run(Fn *, uint64_t *, Out *, Out *, uint, int, uint);
void tv_inputs(Fn *, int, uint64_t *);
extern Fn *(*tv_callee)(Fn *, Ref);
void tv_smt(char *, Fn *, Fn *, int); /* tvsmt.c */
/* tvdata.c */
uint64_t tv_symaddr(uint32_t, int);
void tv_data(Dat *);
int tv_databyte(uint64_t);
/* tvstruct.c */
char *tv_struct(Fn *, Fn *);
char *tv_struct_rot(Fn *, Fn *);
/* tveval.c, for tvstack.c */
extern int tv_debug;
int tv_isstk(uint64_t);
/* tvstack.c */
uint64_t tv_aggh(St *, uint64_t, uint, uint64_t *, uint *);
uint64_t tv_callreads(St *, uint64_t *, uint);
void tv_callwrites(St *, uint64_t, uint64_t *, uint);
