/*
 * a71boot.h - lecteur du format brut A71BOOT1 (prototype chargeur de disque).
 *
 * Ce module est volontairement indépendant de tout matériel : il ne fait que
 * lire des octets via un callback. Le futur pilote MMC fournira ce callback ;
 * les tests hôte utilisent un fichier.
 *
 * Contraintes bare-metal :
 *   - aucune allocation dynamique ;
 *   - aucun appel libc ;
 *   - buffers statiques, pile faible (uniLoader : 4 Kio).
 */
#ifndef A71_A71BOOT_H
#define A71_A71BOOT_H

#include <stddef.h>
#include <stdint.h>

#define A71BOOT_MAGIC "A71BOOT1"
#define A71BOOT_VERSION 1u
#define A71BOOT_HEADER_SIZE 4096u
#define A71BOOT_MAX_ENTRIES 32u
#define A71BOOT_NAME_MAX 48u
#define A71BOOT_SHA256_SIZE 32u

enum a71boot_error {
    A71BOOT_OK = 0,
    A71BOOT_ERR_IO = -1,
    A71BOOT_ERR_MAGIC = -2,
    A71BOOT_ERR_VERSION = -3,
    A71BOOT_ERR_HEADER = -4,
    A71BOOT_ERR_ENTRY = -5,
    A71BOOT_ERR_NAME = -6,
    A71BOOT_ERR_BOUNDS = -7,
    A71BOOT_ERR_NOT_FOUND = -8,
    A71BOOT_ERR_HASH = -9,
};

struct a71boot_entry {
    char name[A71BOOT_NAME_MAX];
    uint64_t offset;
    uint64_t size;
    uint8_t sha256[A71BOOT_SHA256_SIZE];
};

struct a71boot {
    uint32_t version;
    uint32_t count;
    uint64_t device_size;
    struct a71boot_entry entries[A71BOOT_MAX_ENTRIES];
};

/* Lit `len` octets à `offset`. Retourne 0 en cas de succès, non nul sinon. */
typedef int (*a71boot_read_fn)(void *ctx, uint64_t offset, void *buf, size_t len);

int a71boot_open(a71boot_read_fn read, void *ctx, uint64_t device_size,
                 struct a71boot *out);
const struct a71boot_entry *a71boot_find(const struct a71boot *image, const char *name);
int a71boot_verify_entry(a71boot_read_fn read, void *ctx,
                         const struct a71boot_entry *entry);
const char *a71boot_strerror(int error);

#endif
