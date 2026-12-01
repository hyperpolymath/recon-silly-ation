/* SPDX-License-Identifier: MPL-2.0 */
/* Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk> */
/*
 * recon_silly_ation.h: the C view of the ABI seam.
 *
 * One declaration per function that src/interface/ffi/src/main.zig exports,
 * and every one of them is bound by src/interface/Abi/Foreign.idr.
 * scripts/check-seam-symbols.sh checks that the three lists (this header, the
 * built library's symbol table, the Idris2 %foreign bindings) are the same
 * set; the Zig integration tests compile this header and call the library
 * through it.
 */
#ifndef RECON_SILLY_ATION_H
#define RECON_SILLY_ATION_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Result codes. Must match `Result` in main.zig and Abi/Types.idr. */
typedef enum {
  RECON_SILLY_ATION_OK = 0,
  RECON_SILLY_ATION_ERROR = 1,
  RECON_SILLY_ATION_INVALID_PARAM = 2,
  RECON_SILLY_ATION_OUT_OF_MEMORY = 3,
  RECON_SILLY_ATION_NULL_POINTER = 4
} recon_silly_ation_result;

/* Opaque library handle. */
typedef struct recon_silly_ation_handle recon_silly_ation_handle;

/* Lifecycle. init returns NULL on failure; free accepts NULL. */
recon_silly_ation_handle *recon_silly_ation_init(void);
void recon_silly_ation_free(recon_silly_ation_handle *handle);
/* 1 if the handle is initialised, else 0 (0 for NULL). */
uint32_t recon_silly_ation_is_initialized(recon_silly_ation_handle *handle);

/* Example operation (template). Returns a Result code. */
int recon_silly_ation_process(recon_silly_ation_handle *handle, uint32_t input);

/*
 * Reconcile v0 (report-only, ADR 0002). head and base are
 * reconcile-input/v0 JSON bundles of head_len and base_len bytes; base may
 * be NULL. Returns findings/v0 JSON, NUL-terminated, which the caller frees
 * with recon_silly_ation_free_string; NULL on error (see last_error).
 */
const char *recon_silly_ation_reconcile(const uint8_t *head, uint32_t head_len,
                                        const uint8_t *base, uint32_t base_len,
                                        int64_t pr);
/* Free a string the library returned for the caller to free. NULL is a no-op. */
void recon_silly_ation_free_string(const char *str);

/* The calling thread's last error, or NULL. Static storage: do not free. */
const char *recon_silly_ation_last_error(void);

/* Version and build strings. Static storage: do not free. */
const char *recon_silly_ation_version(void);
const char *recon_silly_ation_build_info(void);

#ifdef __cplusplus
}
#endif

#endif /* RECON_SILLY_ATION_H */
