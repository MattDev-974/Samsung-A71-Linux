/*
 * sha256.h - SHA-256 minimal, sans dépendance libc (utilisable en bare-metal).
 */
#ifndef A71_SHA256_H
#define A71_SHA256_H

#include <stddef.h>
#include <stdint.h>

#define A71_SHA256_DIGEST_SIZE 32
#define A71_SHA256_BLOCK_SIZE 64

struct a71_sha256_ctx {
    uint32_t state[8];
    uint64_t total;
    uint8_t buffer[A71_SHA256_BLOCK_SIZE];
    size_t used;
};

void a71_sha256_init(struct a71_sha256_ctx *ctx);
void a71_sha256_update(struct a71_sha256_ctx *ctx, const void *data, size_t len);
void a71_sha256_final(struct a71_sha256_ctx *ctx, uint8_t out[A71_SHA256_DIGEST_SIZE]);

#endif
