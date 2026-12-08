/*
 * Board baselines: the serial and double-buffered handoff between NVDLA and
 * SAT-Accel on the ESP SoC (Ariane, Linux), every phase timed with rdcycle.
 * The board counterpart of baselines/harness.c (P1), with the real
 * accelerators in place of the trace replay and the MiniSat stand-in.
 *
 * Per puzzle:
 *   nn      NVDLA classifies every given cell (rl_nvdla; --nn trace replays
 *           the int8 emulator's logits instead)               T_nn
 *   argmax  logits -> unit literals (rl_argmax_units, as P1)  T_conv
 *   image   base CNF + units -> SAT-Accel memory image        T_conv
 *   xfer    image -> the tile's DMA buffers (sa_dev_load)     T_xfer
 *   solve   start the tile, wait for its interrupt            T_sync + T_sat
 *           (T_sat = the tile's busy counter; T_sync = the rest of the wait)
 *
 * serial:  one buffer set; each phase waits for the previous one.
 * double:  two buffer sets in the tile's DMA memory: while the tile solves
 *          puzzle i from one set, the CPU runs NVDLA, the conversion and the
 *          transfer for puzzle i+1 into the other (proposal's double-buffered
 *          baseline). stall = time spent waiting for the tile.
 *
 * Every answer is checked: SAT/UNSAT and grid against the PySAT reference
 * (identical answers across runs are checked by the summary script), and
 * NVDLA's logits against the emulator's (nn_mismatch).
 *
 * --handoff reasonlink: the same, but the SAT-Accel tile's ReasonLink core turns
 * NVDLA's logits into literals and writes the delta (prepare_rl).
 * --handoff delta (ReasonLink mechanism iii as a CPU-only optimization, the
 * proposal's ablation): each buffer set holds the base formula's image,
 * loaded once outside the timed run; a puzzle's givens are written only as
 * level-0 fixed decisions (sa_dev_load_decisions), with no image build.
 * --resident (with delta or reasonlink; ReasonLink Milestone 2, bitstreams
 * built with sataccel_hw/patches/0002): every solve after the first starts
 * with the base formula resident on chip, so SAT-Accel copies in only the
 * clause states, literal metadata and answer stack (sa_dev_start_resident).
 * Both buffer sets hold the same base image, so this holds across them.
 *
 * Ablations (2026-12-07):
 * --sched cell (A1, with --handoff delta): the CPU delta on ReasonLink's
 * schedule and payload: each literal is stored into the answerStack right
 * after its cell is classified, and the commit writes the rest of the
 * answerStack and miscCounters[0..7] only (num_vars * 4 + 32 B, as the tile).
 * --window W (A5, with --handoff reasonlink): W rotating NVDLA output buffers;
 * the CPU pushes cell i once ReasonLink has converted cell i - W (the cell
 * that last used the buffer), so up to W cells are queued. Without --window:
 * one buffer, and each push waits until the tile has taken the request.
 * --nn trace with --handoff reasonlink (A4's fastest producer, needs --window):
 * the CPU writes the emulator's logits into NVDLA's output buffers (NVDLA's
 * layout) instead of running NVDLA, so the producer is no longer NVDLA.
 *
 * Usage: rl_board --mode serial|double [--clear full|lean] [--xfer allocated|used]
 *          [--handoff full|delta|reasonlink] [--resident] [--nn nvdla|trace] [--n N] [--first F] [--data DIR]
 *          [--loadable FILE] [--csv FILE] [--sched puzzle|cell] [--window W]
 */
#define _GNU_SOURCE
#include <getopt.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>

#include "cnf.h"
#include "rl_nvdla.h"
#include "rl_timer.h"
#include "sataccel_caps.h"
#include "sataccel_ioctl.h"
#include "sataccel_linux.h"
#include "trace.h"

#define IMG 784

typedef struct {
    uint32_t num_puzzles, num_images;
    uint8_t *images;        /* num_images x 784 */
    uint8_t *rec;           /* per puzzle: i16 idx[81], i8 ip2[81][10] */
} cells_t;

#define REC_BYTES (RL_CELLS * 2 + RL_CELLS * 10)

static int cells_read(cells_t *c, const char *path)
{
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    uint8_t h[24];
    uint32_t v[5];
    if (fread(h, 1, 24, f) != 24 || memcmp(h, "RLBC", 4)) { fclose(f); return -1; }
    memcpy(v, h + 4, sizeof v);
    if (v[0] != 1 || v[3] != IMG || v[4] != 10) { fclose(f); return -1; }
    c->num_puzzles = v[1];
    c->num_images = v[2];
    c->images = malloc((size_t)c->num_images * IMG);
    c->rec = malloc((size_t)c->num_puzzles * REC_BYTES);
    int ok = c->images && c->rec &&
             fread(c->images, IMG, c->num_images, f) == c->num_images &&
             fread(c->rec, REC_BYTES, c->num_puzzles, f) == c->num_puzzles;
    fclose(f);
    return ok ? 0 : -1;
}

static int16_t cell_image(const cells_t *c, uint32_t p, int cell)
{
    int16_t v;
    memcpy(&v, c->rec + (size_t)p * REC_BYTES + 2 * cell, 2);
    return v;
}

static const int8_t *cell_ip2(const cells_t *c, uint32_t p, int cell)
{
    return (const int8_t *)(c->rec + (size_t)p * REC_BYTES + 2 * RL_CELLS + 10 * cell);
}

typedef struct {
    uint64_t nn, argmax, image, xfer, sync, stall, sat;
    uint64_t tile_busy, tile_active, tile_stall, tile_rd_beats;
    size_t xfer_bytes;
    uint32_t givens, nn_mismatch;
    int sat_flag;
    uint32_t decisions, conflicts;
    int8_t grid[RL_CELLS];
} rec_t;

/* One SAT-Accel buffer set and the puzzle currently in it */
typedef struct {
    sa_dev dev;
    sa_image img;
    rl_cnf inst;
    uint32_t puzzle;
    uint64_t t_start;
} slot_t;

static sa_linux S;
static rl_nvdla *NV;
static cells_t CELLS;
static rl_cnf BASE;
static rl_reference REF;
static int USE_TRACE, LEAN_XFER, DELTA, RL, RESIDENT, STARTED;
static rec_t *R;
static uint32_t RL_LOGIT_PA, RL_GROUP, RL_SURF;   /* NVDLA's output tensor, for ReasonLink */
static const volatile uint8_t *RL_OUT_VA;          /* the same buffer, CPU view (RL_DEBUG) */
static int RL_DEBUG;                               /* env RL_DEBUG: dump ReasonLink's inputs/outputs */
static int RL_TIMING;                              /* env RL_TIMING: per-puzzle ReasonLink timing only */
static int RL_WAIT_LIT;                            /* env RL_WAIT_LIT: wait for each literal, not the dequeue */
#define RL_MAX_WINDOW 81
static int WINDOW;                                 /* --window: rotating NVDLA output buffers (0: one, legacy credit) */
static uint32_t RL_PA[RL_MAX_WINDOW];              /* their device addresses */
static int SCHED_CELL;                             /* --sched cell: A1's matched CPU delta */

/* ReasonLink STATUS; stops the run if the tile flags an error or a wait
 * exceeds ~2 s (since: the wait's start), instead of spinning forever */
static uint32_t rl_status(uint32_t p, uint64_t since)
{
    uint32_t st = S.regs[(SA_RL_BASE + 0x24) / 4];
    if (st & 0x4u) { fprintf(stderr, "rl_board: ReasonLink error, status 0x%08x (puzzle %u)\n", st, p); exit(1); }
    if (rl_cycles() - since > 160000000ull) {
        fprintf(stderr, "rl_board: ReasonLink wait timeout, status 0x%08x (puzzle %u)\n", st, p);
        exit(1);
    }
    return st;
}
/* Literals ReasonLink has converted since sa_rl_begin (STATUS[15:8]) */
static uint32_t rl_converted(uint32_t p, uint64_t since) { return (rl_status(p, since) >> 8) & 0xFF; }

/* Order the CPU's stores to a logit buffer before the push's register write */
static inline void store_to_mmio_fence(void)
{
#if defined(__riscv)
    __asm__ volatile("fence w,o" ::: "memory");
#else
    __sync_synchronize();
#endif
}

/* Debug (RL_DEBUG): the digit P1's argmax picks (digits 1..9, lowest wins ties) */
static int cpu_digit(const int8_t *o)
{
    int d = 1;
    for (int k = 2; k <= 9; k++) if (o[k] > o[d]) d = k;
    return d;
}

static void dump_bytes(const char *tag, const volatile uint8_t *b, int n)
{
    fprintf(stderr, " %s", tag);
    for (int i = 0; i < n; i++) fprintf(stderr, "%s%02x", i % 8 ? "" : " ", b[i]);
}

/* ReasonLink (phase B): after each NVDLA classification the tile fetches the
 * logits, converts them to a literal and queues it; COMMIT writes the delta.
 * The CPU never sees logits or literals (it reads them here only to count
 * NVDLA mismatches). NVDLA reuses one output buffer, so each push waits for
 * the tile to take it (pending == 0) before the next submit: the credit. */
static void prepare_rl(slot_t *s, uint32_t p)
{
    rec_t *r = &R[p];
    int8_t out[16];
    uint64_t t0 = rl_cycles();
    if (sa_rl_setup(&s->dev, &s->img, RL_GROUP, RL_SURF)) {
        fprintf(stderr, "rl_board: no ReasonLink in this SAT-Accel tile, or NVDLA's output layout "
                        "(group %u, surface stride %u) is not one it can read\n", RL_GROUP, RL_SURF);
        exit(1);
    }
    sa_rl_begin(&s->dev);
    uint64_t t_setup = rl_cycles() - t0, sum_cls = 0, sum_wait = 0;
    int32_t expect[RL_CELLS];
    uint32_t nexp = 0;
    if (RL_DEBUG)
        fprintf(stderr, "RLDBG puzzle %u layout_reg=0x%08x logit_pa=0x%08x\n", p,
                S.regs[(SA_RL_BASE + 0x14) / 4], RL_LOGIT_PA);
    for (int cell = 0; cell < RL_CELLS; cell++) {
        int16_t im = cell_image(&CELLS, p, cell);
        if (im < 0) continue;
        uint32_t i = r->givens++;                       /* push index in this puzzle */
        unsigned b = WINDOW ? i % (unsigned)WINDOW : 0; /* output buffer for this cell */
        uint64_t ta = rl_cycles();
        if (WINDOW && i >= (uint32_t)WINDOW)            /* buffer b still holds cell i - W until converted */
            while (rl_converted(p, ta) < i - (uint32_t)WINDOW + 1) rl_cpu_relax();
        uint64_t tw = rl_cycles();
        if (USE_TRACE) {                                /* A4: replayed logits, no NVDLA */
            rl_nvdla_put_logits(NV, b, cell_ip2(&CELLS, p, cell));
            memcpy(out, cell_ip2(&CELLS, p, cell), 10);
        } else if (rl_nvdla_classify_to(NV, b, CELLS.images + (size_t)im * IMG, out)) {
            fprintf(stderr, "rl_board: NVDLA submit failed (puzzle %u)\n", p);
            exit(1);
        }
        uint64_t tb = rl_cycles();
        if (!USE_TRACE && memcmp(out, cell_ip2(&CELLS, p, cell), 10)) r->nn_mismatch++;
        uint64_t tc = rl_cycles();
        if (WINDOW) {
            store_to_mmio_fence();
            sa_rl_push(&s->dev, RL_PA[b], (uint32_t)cell);
        } else {
            sa_rl_push(&s->dev, RL_LOGIT_PA, (uint32_t)cell);
            if (RL_WAIT_LIT)   /* until the tile has converted this cell: its read of NVDLA's buffer is done */
                while (rl_converted(p, tc) != r->givens) rl_cpu_relax();
            else               /* until the tile has taken the request */
                while ((rl_status(p, tc) >> 16) & 0x7F) rl_cpu_relax();
        }
        uint64_t td = rl_cycles();
        sum_cls += tb - tw;
        sum_wait += (tw - ta) + (td - tc);
        if (RL_DEBUG) {   /* printed after the timed part */
            int d = cpu_digit(out);
            expect[nexp++] = 9 * cell + d;
            fprintf(stderr, "RLDBG p%u cell %2d d=%d emu_d=%d cls_cyc=%llu wait_cyc=%llu logits", p, cell, d,
                    cpu_digit(cell_ip2(&CELLS, p, cell)), (unsigned long long)(tb - ta), (unsigned long long)(td - tc));
            for (int c = 0; c < 10; c++) fprintf(stderr, " %4d", out[c]);
            dump_bytes("raw@0", RL_OUT_VA, 16);
            if (RL_GROUP == 8) dump_bytes("raw@surf", RL_OUT_VA + RL_SURF, 8);
            fprintf(stderr, "\n");
        }
    }
    uint64_t t1 = rl_cycles();
    if (RL_DEBUG || RL_TIMING)
        fprintf(stderr, "RLDBG p%u timing: setup_cyc=%llu classify_cyc=%llu push_wait_cyc=%llu loop_cyc=%llu "
                        "tile CYC_CONV=%u\n", p, (unsigned long long)t_setup, (unsigned long long)sum_cls,
                (unsigned long long)sum_wait, (unsigned long long)(t1 - t0), S.regs[(SA_RL_BASE + 0x28) / 4]);
    if (sa_rl_commit(&s->dev)) {
        fprintf(stderr, "rl_board: ReasonLink commit failed (puzzle %u)\n", p);
        exit(1);
    }
    uint64_t t2 = rl_cycles();
    if (RL_DEBUG) {
        /* what the tile wrote: answerStack literals and miscCounters[0..7] */
        const int32_t *ans = (const int32_t *)(s->dev.mem_virt + s->dev.buf_off[SA_BUF_ANSWER_STACK]);
        const int32_t *misc = (const int32_t *)(s->dev.mem_virt + s->dev.buf_off[SA_BUF_MISC]);
        uint32_t st = S.regs[(SA_RL_BASE + 0x24) / 4], bad = 0;
        fprintf(stderr, "RLDBG p%u status=0x%08x nlit=%u expected=%u commit_cyc=%llu tile CYC_COMMIT=%u "
                        "misc=[%d %d %d %d %d %d %d %d]\n", p, st, (st >> 8) & 0xFF, nexp,
                (unsigned long long)(t2 - t1), S.regs[(SA_RL_BASE + 0x2C) / 4],
                misc[0], misc[1], misc[2], misc[3], misc[4], misc[5], misc[6], misc[7]);
        for (uint32_t i = 0; i < nexp + 2; i++) {
            int32_t want = i < nexp ? expect[i] : 0;
            if (ans[i] != want) {
                bad++;
                fprintf(stderr, "RLDBG p%u lit[%u] tile=%d (cell %d d=%d) cpu=%d (cell %d d=%d)\n", p, i, ans[i],
                        (ans[i] - 1) / 9, (ans[i] - 1) % 9 + 1, want, (want - 1) / 9, (want - 1) % 9 + 1);
            }
        }
        fprintf(stderr, "RLDBG p%u literal mismatches: %u\n", p, bad);
    }
    r->nn = t1 - t0;               /* NVDLA, with the tile's conversion overlapped */
    r->argmax = 0;
    r->image = 0;
    r->xfer = t2 - t1;             /* the tile writes the delta */
    r->xfer_bytes = (size_t)s->img.num_vars * 4 + 32;
    s->puzzle = p;
}

/* A1, matched CPU delta (--handoff delta --sched cell): ReasonLink's schedule
 * and payload on the CPU. Each literal goes into the answerStack as soon as its
 * cell is classified (the argmax ReasonLink and rl_argmax_units use); the
 * commit then writes what the tile's COMMIT writes. Timed like prepare_rl:
 * nn = the classify loop with the per-cell encoding inside, xfer = the commit. */
static void prepare_cell(slot_t *s, uint32_t p)
{
    rec_t *r = &R[p];
    int8_t out[16];
    int32_t *ans = sa_dev_answer_stack(&s->dev);
    if (!ans) { fprintf(stderr, "rl_board: no CPU mapping of the answerStack\n"); exit(1); }
    uint32_t k = 0;
    uint64_t t0 = rl_cycles();
    for (int cell = 0; cell < RL_CELLS; cell++) {
        int16_t im = cell_image(&CELLS, p, cell);
        if (im < 0) continue;
        r->givens++;
        if (USE_TRACE) {
            memcpy(out, cell_ip2(&CELLS, p, cell), 10);
        } else {
            if (rl_nvdla_classify(NV, CELLS.images + (size_t)im * IMG, out)) {
                fprintf(stderr, "rl_board: NVDLA submit failed (puzzle %u)\n", p);
                exit(1);
            }
            if (memcmp(out, cell_ip2(&CELLS, p, cell), 10)) r->nn_mismatch++;
        }
        ans[k++] = 9 * cell + cpu_digit(out);
    }
    uint64_t t1 = rl_cycles();
    size_t bytes = sa_dev_finish_decisions(&s->dev, &s->img, k);
    uint64_t t2 = rl_cycles();
    if (bytes == (size_t)-1) {
        fprintf(stderr, "rl_board: matched delta failed (puzzle %u)\n", p);
        exit(1);
    }
    r->nn = t1 - t0;
    r->argmax = 0;
    r->image = 0;
    r->xfer = t2 - t1;
    r->xfer_bytes = bytes;
    s->puzzle = p;
}

/* nn + conv + xfer for puzzle p into slot s */
static void prepare(slot_t *s, uint32_t p)
{
    if (RL) {
        prepare_rl(s, p);
        return;
    }
    if (SCHED_CELL) {
        prepare_cell(s, p);
        return;
    }
    rec_t *r = &R[p];
    uint8_t buf[RL_CELLS + RL_CELLS * 16];
    rl_trace tr = {.num_puzzles = 1, .cells = RL_CELLS, .classes = 10, .stride = 16, .ip2_scale = 0, .data = buf};
    memset(buf, 0, sizeof buf);

    uint64_t t0 = rl_cycles();
    for (int cell = 0; cell < RL_CELLS; cell++) {
        int16_t im = cell_image(&CELLS, p, cell);
        if (im < 0) continue;
        int8_t *out = (int8_t *)buf + RL_CELLS + 16 * cell;
        buf[cell] = 1;
        r->givens++;
        if (USE_TRACE) {
            memcpy(out, cell_ip2(&CELLS, p, cell), 10);
        } else {
            if (rl_nvdla_classify(NV, CELLS.images + (size_t)im * IMG, out)) {
                fprintf(stderr, "rl_board: NVDLA submit failed (puzzle %u)\n", p);
                exit(1);
            }
            if (memcmp(out, cell_ip2(&CELLS, p, cell), 10)) r->nn_mismatch++;
        }
    }
    uint64_t t1 = rl_cycles();
    int32_t units[RL_CELLS];
    uint32_t k = rl_argmax_units(&tr, 0, units);
    uint64_t t2 = rl_cycles();
    size_t bytes;
    uint64_t t3;
    if (DELTA) {
        /* s->img is the base formula's image, already in this slot's buffers:
         * the givens go in as fixed decisions (no image build) */
        t3 = rl_cycles();
        bytes = sa_dev_load_decisions(&s->dev, &s->img, units, k);
    } else {
        if (rl_cnf_with_units(&s->inst, &BASE, units, k) ||
            sa_build_image(&s->img, s->inst.num_vars, s->inst.num_clauses, s->inst.offsets, s->inst.lits)) {
            fprintf(stderr, "rl_board: image build failed (puzzle %u)\n", p);
            exit(1);
        }
        t3 = rl_cycles();
        bytes = sa_dev_load(&s->dev, &s->img, LEAN_XFER);
    }
    uint64_t t4 = rl_cycles();
    if (bytes == (size_t)-1) {
        fprintf(stderr, "rl_board: over the hardware's variable limit\n");
        exit(1);
    }
    r->nn = t1 - t0;
    r->argmax = t2 - t1;
    r->image = t3 - t2;
    r->xfer = t4 - t3;
    r->xfer_bytes = bytes;
    s->puzzle = p;
}

static void start(slot_t *s)
{
    S.regs[(SA_SHELL_BASE + SA_SHELL_CTRL) / 4] = 1;   /* clear tile counters */
    ioctl(S.fd, SATACCEL_IOC_ARM);
    s->t_start = rl_cycles();
    /* Milestone 2: after the first solve the base formula is on chip */
    sa_dev_start_resident(&s->dev, &s->img, RESIDENT && STARTED);
    STARTED = 1;
}

/* Wait for the tile, then read and check the result */
static void finish(slot_t *s)
{
    rec_t *r = &R[s->puzzle];
    uint64_t t0 = rl_cycles();
    if (sa_dev_wait(&s->dev)) {
        fprintf(stderr, "rl_board: tile timeout (puzzle %u)\n", s->puzzle);
        exit(1);
    }
    uint64_t t1 = rl_cycles();
    r->tile_busy = sa_dev_counter(&s->dev, SA_SHELL_BUSY);
    r->tile_active = sa_dev_counter(&s->dev, SA_SHELL_MEM_ACTIVE);
    r->tile_stall = sa_dev_counter(&s->dev, SA_SHELL_MEM_STALL);
    r->tile_rd_beats = sa_dev_counter(&s->dev, SA_SHELL_RD_BEATS);   /* 8 B each */
    r->sat = r->tile_busy;
    r->stall = t1 - t0;                                      /* CPU blocked on the tile */
    uint64_t span = t1 - s->t_start;
    r->sync = span > r->sat ? span - r->sat : 0;             /* start + completion detection */

    int8_t *model = calloc(s->img.num_vars, 1);
    sa_dev_result res;
    r->sat_flag = sa_dev_result_read(&s->dev, model, &res);
    r->decisions = res.decisions;
    r->conflicts = res.backtracks;
    memset(r->grid, 0, RL_CELLS);
    if (r->sat_flag == 1)
        for (uint32_t v = 0; v < 729; v++)
            if (model[v] > 0) r->grid[v / 9] = (int8_t)(v % 9 + 1);
    free(model);
}

static void die(const char *m)
{
    fprintf(stderr, "rl_board: %s\n", m);
    exit(2);
}

int main(int argc, char **argv)
{
    const char *data = "/root/CU_SATACCEL/rl/data", *loadable = "/root/CU_SATACCEL/rl/rl_lenet_ip2.nvdla", *csv = NULL;
    int dbl = 0, lean_clear = 0;
    uint32_t n_req = 0, first = 0;
    static struct option opts[] = {
        {"mode", 1, 0, 'm'}, {"clear", 1, 0, 'c'}, {"xfer", 1, 0, 'x'}, {"nn", 1, 0, 'k'}, {"n", 1, 0, 'n'},
        {"data", 1, 0, 'd'}, {"loadable", 1, 0, 'l'}, {"csv", 1, 0, 'o'}, {"handoff", 1, 0, 'h'},
        {"resident", 0, 0, 'r'}, {"first", 1, 0, 'f'}, {"sched", 1, 0, 's'}, {"window", 1, 0, 'w'},
        {0, 0, 0, 0}};
    int o;
    while ((o = getopt_long(argc, argv, "", opts, NULL)) != -1) {
        switch (o) {
        case 'm': dbl = !strcmp(optarg, "double"); break;
        case 'c': lean_clear = !strcmp(optarg, "lean"); break;
        case 'x': LEAN_XFER = !strcmp(optarg, "used"); break;
        case 'k': USE_TRACE = !strcmp(optarg, "trace"); break;
        case 'n': n_req = (uint32_t)atoi(optarg); break;
        case 'f': first = (uint32_t)atoi(optarg); break;
        case 'd': data = optarg; break;
        case 'l': loadable = optarg; break;
        case 'o': csv = optarg; break;
        case 'r': RESIDENT = 1; break;
        case 's':
            if (strcmp(optarg, "cell") && strcmp(optarg, "puzzle")) die("--sched puzzle|cell");
            SCHED_CELL = !strcmp(optarg, "cell");
            break;
        case 'w': WINDOW = atoi(optarg); break;
        case 'h':
            RL = !strcmp(optarg, "reasonlink");
            DELTA = RL || !strcmp(optarg, "delta");
            break;
        default: die("bad option (see the header comment)");
        }
    }
    char p[4096];
    snprintf(p, sizeof p, "%s/cells.bin", data);
    if (cells_read(&CELLS, p)) die("cannot read cells.bin");
    snprintf(p, sizeof p, "%s/base.cnf", data);
    if (rl_cnf_read_dimacs(&BASE, p)) die("cannot read base.cnf");
    snprintf(p, sizeof p, "%s/reference.bin", data);
    if (rl_reference_read(&REF, p)) die("cannot read reference.bin");
    /* puzzles first .. first+n-1 (e.g. --first 100 --n 100: the held-out set) */
    if (first >= CELLS.num_puzzles) die("--first is past the last puzzle");
    uint32_t avail = CELLS.num_puzzles - first;
    uint32_t n = n_req && n_req < avail ? n_req : avail;
    R = calloc(first + n, sizeof(rec_t));   /* indexed by puzzle number */

    if (RL && USE_TRACE && !WINDOW) die("--handoff reasonlink --nn trace (logit replay) needs --window W");
    if (WINDOW && !RL) die("--window is for --handoff reasonlink");
    if (WINDOW < 0 || WINDOW > RL_MAX_WINDOW) die("--window must be 1..81");
    if (SCHED_CELL && (!DELTA || RL)) die("--sched cell is the CPU delta's matched path (--handoff delta)");
    if (RESIDENT && !DELTA) die("--resident needs --handoff delta or reasonlink (one base image for all puzzles)");
    /* ReasonLink with replayed logits still needs NVDLA's output buffers */
    if ((!USE_TRACE || RL) && !(NV = rl_nvdla_open(loadable, 0))) die("NVDLA setup failed");

    sa_caps caps;
    sa_config cfg;
    sa_hw_caps(&caps);
    sa_default_config(&cfg);
    if (sa_linux_open(&S, &caps)) die("cannot open /dev/sataccel (insmod sataccel.ko?)");
    if (RL) {
        void *va = rl_nvdla_output(NV, &RL_GROUP, &RL_SURF);
        struct sataccel_va2pa x = {.va = (uint64_t)(uintptr_t)va, .pa = 0};
        if (ioctl(S.fd, SATACCEL_IOC_VA2PA, &x) || (x.pa >> 32)) die("cannot translate NVDLA's output address");
        if (x.pa & 7) die("NVDLA's output buffer is not 8-byte aligned");
        RL_LOGIT_PA = (uint32_t)x.pa;
        RL_OUT_VA = (const volatile uint8_t *)va;
        if (WINDOW) {
            if (rl_nvdla_set_outputs(NV, (unsigned)WINDOW)) die("cannot allocate NVDLA output buffers for --window");
            for (int b = 0; b < WINDOW; b++) {
                struct sataccel_va2pa y = {.va = (uint64_t)(uintptr_t)rl_nvdla_output_buf(NV, (unsigned)b), .pa = 0};
                if (ioctl(S.fd, SATACCEL_IOC_VA2PA, &y) || (y.pa >> 32)) die("cannot translate an NVDLA output address");
                if (y.pa & 7) die("an NVDLA output buffer is not 8-byte aligned");
                RL_PA[b] = (uint32_t)y.pa;
            }
        }
        RL_DEBUG = getenv("RL_DEBUG") != NULL;
        RL_TIMING = getenv("RL_TIMING") != NULL;
        RL_WAIT_LIT = getenv("RL_WAIT_LIT") != NULL;
        if (RL_DEBUG) {
            fprintf(stderr, "RLDBG group=%u surf_stride=%u logit_va=%p logit_pa=0x%08x\n", RL_GROUP, RL_SURF, va,
                    RL_LOGIT_PA);
            rl_nvdla_describe(NV);
        }
    }
    slot_t slot[2];
    memset(slot, 0, sizeof slot);
    size_t need = sa_dev_mem_required(&caps);
    for (int i = 0; i < (dbl ? 2 : 1); i++) {
        if (sa_image_init(&slot[i].img, &caps, &cfg)) die("out of memory");
        slot[i].img.lean_clear = lean_clear;
        if (i == 0) {
            slot[0].dev = S.dev;
        } else {
            if (S.mem_size < 2 * need) die("DMA buffer too small for two buffer sets (sataccel.ko mem_size)");
            memset(S.mem + need, 0, need);
            if (sa_dev_init(&slot[1].dev, &S.dev.hw, S.mem_phys + need, S.mem + need, need, &caps))
                die("second buffer set");
        }
    }
    /* Delta handoff: each buffer set holds the base formula's image (loaded
     * once, outside the timed run); puzzles only write their decisions */
    uint64_t base_load = 0;
    if (DELTA)
        for (int i = 0; i < (dbl ? 2 : 1); i++) {
            uint64_t t0 = rl_cycles();
            if (sa_build_image(&slot[i].img, BASE.num_vars, BASE.num_clauses, BASE.offsets, BASE.lits) ||
                sa_dev_load(&slot[i].dev, &slot[i].img, LEAN_XFER) == (size_t)-1 || slot[i].img.decision_count)
                die("base image");
            base_load += rl_cycles() - t0;
        }
    double cpu = rl_cycles_per_us();

    uint64_t t_begin = rl_cycles();
    if (!dbl) {
        for (uint32_t k = 0; k < n; k++) {
            prepare(&slot[0], first + k);
            start(&slot[0]);
            finish(&slot[0]);
        }
    } else {
        prepare(&slot[0], first);
        start(&slot[0]);
        for (uint32_t k = 1; k < n; k++) {
            slot_t *s = &slot[k % 2], *prev = &slot[(k - 1) % 2];
            prepare(s, first + k);   /* overlaps the tile solving the previous puzzle */
            finish(prev);
            start(s);
        }
        finish(&slot[(n - 1) % 2]);
    }
    uint64_t wall = rl_cycles() - t_begin;

    const char *mode = dbl ? "double" : "serial";
    const char *clear = lean_clear ? "lean" : "full";
    const char *xfer = LEAN_XFER ? "used" : "allocated";
    uint32_t correct = 0, mism = 0;
    FILE *f = csv ? fopen(csv, "w") : NULL;
    if (csv && !f) die("cannot write csv");
    if (f) {
        fprintf(f, "# mode=%s clear=%s xfer=%s solver=sataccel nn=%s handoff=%s timer=%s cycles_per_us=%.3f "
                   "wall_cycles=%llu puzzles=%u warmup=0 poll_us=0 base_load_cycles=%llu resident=%d first=%u "
                   "sched=%s window=%d\n",
                mode, clear, xfer, USE_TRACE ? "trace" : "nvdla", RL ? "reasonlink" : DELTA ? "delta" : "full", RL_TIMER_NAME, cpu,
                (unsigned long long)wall, n, (unsigned long long)base_load, RESIDENT, first,
                SCHED_CELL ? "cell" : "puzzle", WINDOW);
        fprintf(f, "puzzle,givens,nn_cyc,argmax_cyc,image_cyc,xfer_cyc,xfer_bytes,sync_cyc,stall_cyc,sat_cyc,sat,"
                   "decisions,propagations,conflicts,grid,tile_busy,tile_mem_active,tile_mem_stall,nn_mismatch,"
                   "tile_rd_beats\n");
    }
    for (uint32_t k = first; k < first + n; k++) {
        rec_t *r = &R[k];
        int ok = r->sat_flag == rl_reference_sat(&REF, k) &&
                 (r->sat_flag != 1 || !memcmp(r->grid, rl_reference_solved(&REF, k), RL_CELLS));
        correct += ok;
        mism += r->nn_mismatch;
        if (f) {
            char g[RL_CELLS + 1];
            for (int i = 0; i < RL_CELLS; i++) g[i] = (char)('0' + r->grid[i]);
            g[RL_CELLS] = 0;
            fprintf(f, "%u,%u,%llu,%llu,%llu,%llu,%zu,%llu,%llu,%llu,%d,%u,0,%u,%s,%llu,%llu,%llu,%u,%llu\n", k, r->givens,
                    (unsigned long long)r->nn, (unsigned long long)r->argmax, (unsigned long long)r->image,
                    (unsigned long long)r->xfer, r->xfer_bytes, (unsigned long long)r->sync,
                    (unsigned long long)r->stall, (unsigned long long)r->sat, r->sat_flag, r->decisions,
                    r->conflicts, g, (unsigned long long)r->tile_busy, (unsigned long long)r->tile_active,
                    (unsigned long long)r->tile_stall, r->nn_mismatch, (unsigned long long)r->tile_rd_beats);
        }
    }
    if (f) fclose(f);
    printf("%-6s clear=%-4s xfer=%-9s nn=%-5s handoff=%-5s%s%s window=%d puzzles=%u  wall %.1f ms (%.1f us/puzzle)  "
           "matches reference %u/%u  NVDLA cells != emulator: %u\n",
           mode, clear, xfer, USE_TRACE ? "trace" : "nvdla", RL ? "reasonlink" : DELTA ? "delta" : "full",
           RESIDENT ? "+resident" : "", SCHED_CELL ? "+cell" : "", WINDOW, n, wall / cpu / 1e3,
           wall / cpu / n, correct, n, mism);
    if (NV) rl_nvdla_close(NV);
    sa_linux_close(&S);
    return 0;
}
