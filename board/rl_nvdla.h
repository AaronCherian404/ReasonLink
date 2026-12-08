/*
 * NVDLA classification of one Sudoku cell on the board: a C interface to
 * NVDLA's user-mode runtime (libnvdla_runtime, ESP's NV_NVDLA/sw), used by
 * the board baselines. Loads a loadable once, then each call fills the input
 * tensor the way nvdla_runtime does for a PGM (p -> round(p*127/255), int8,
 * at the tensor's own layout and strides), submits, and reads the int8
 * output (the ip2 logits with rl_lenet_ip2.nvdla).
 */
#ifndef RL_NVDLA_H
#define RL_NVDLA_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rl_nvdla rl_nvdla;

/* NULL on failure (message on stderr). instance: NVDLA device index. */
rl_nvdla *rl_nvdla_open(const char *loadable_path, int instance);

/* Classify a 28x28 u8 image (white on black). out[10] = int8 outputs.
 * 0 on success. */
int rl_nvdla_classify(rl_nvdla *n, const uint8_t *pixels, int8_t *out);

void rl_nvdla_close(rl_nvdla *n);

/* For ReasonLink: the CPU address of channel 0 in the output tensor buffer
 * (NVDLA writes every classification there), and the tensor's layout:
 * channel group (8 or 32) and surface stride in bytes. */
void *rl_nvdla_output(rl_nvdla *n, uint32_t *group, uint32_t *surf_stride);

/* Rotating output buffers (ablations A4/A5, 2026-12-07): use k output tensor
 * buffers (1 <= k <= 128; buffer 0 is the one bound at open). 0 on success.
 * rl_nvdla_classify_to binds buffer b before the submit (the runtime fills the
 * task's address list from the bound buffers on every submit), so NVDLA can
 * write the next cell while ReasonLink still has to read an earlier one. */
int rl_nvdla_set_outputs(rl_nvdla *n, unsigned k);
int rl_nvdla_classify_to(rl_nvdla *n, unsigned b, const uint8_t *pixels, int8_t *out);
void *rl_nvdla_output_buf(rl_nvdla *n, unsigned b);   /* channel 0 of buffer b */

/* Logit replay (A4's fastest producer): the CPU writes logits[10] into output
 * buffer b at NVDLA's layout, as NVDLA would, without running NVDLA. */
void rl_nvdla_put_logits(rl_nvdla *n, unsigned b, const int8_t *logits);

/* Debug: print the output tensor's descriptor (dims, strides, format) to stderr. */
void rl_nvdla_describe(rl_nvdla *n);

#ifdef __cplusplus
}
#endif
#endif
