/*
 * a71boot.c - lecteur du format A71BOOT1.
 */
#include "a71boot.h"
#include "sha256.h"

/* Un seul buffer de 4 Kio, réutilisé après l'ouverture. Le chargeur est
 * mono-thread et l'en-tête est copié dans `struct a71boot` avant réutilisation. */
static uint8_t io_buf[A71BOOT_HEADER_SIZE];

static uint32_t le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint64_t le64(const uint8_t *p)
{
    return (uint64_t)le32(p) | ((uint64_t)le32(p + 4) << 32);
}

static void copy_bytes(void *dst, const void *src, size_t len)
{
    uint8_t *d = dst;
    const uint8_t *s = src;
    while (len--)
        *d++ = *s++;
}

static int name_valid(const char *name)
{
    size_t i;
    if (!name[0])
        return 0;
    if (name[0] == '/')
        return 0;
    for (i = 0; name[i]; i++) {
        char c = name[i];
        if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
              (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-' || c == '/'))
            return 0;
        if (c == '.' && i + 1 < A71BOOT_NAME_MAX && name[i + 1] == '.')
            return 0;
    }
    return 1;
}

int a71boot_open(a71boot_read_fn read, void *ctx, uint64_t device_size,
                 struct a71boot *out)
{
    static const uint8_t zeros[32] = { 0 };
    struct a71_sha256_ctx hash;
    uint8_t digest[32];
    uint32_t header_size, count, reserved;
    uint32_t i, j;

    if (!read || !out || device_size < A71BOOT_HEADER_SIZE)
        return A71BOOT_ERR_IO;
    if (read(ctx, 0, io_buf, A71BOOT_HEADER_SIZE) != 0)
        return A71BOOT_ERR_IO;

    for (i = 0; i < 8; i++) {
        if (io_buf[i] != (uint8_t)A71BOOT_MAGIC[i])
            return A71BOOT_ERR_MAGIC;
    }
    if (le32(io_buf + 8) != A71BOOT_VERSION)
        return A71BOOT_ERR_VERSION;
    header_size = le32(io_buf + 12);
    count = le32(io_buf + 16);
    reserved = le32(io_buf + 20);
    if (header_size != A71BOOT_HEADER_SIZE || count > A71BOOT_MAX_ENTRIES || reserved != 0)
        return A71BOOT_ERR_HEADER;

    a71_sha256_init(&hash);
    a71_sha256_update(&hash, io_buf, 24);
    a71_sha256_update(&hash, zeros, sizeof(zeros));
    a71_sha256_update(&hash, io_buf + 56, A71BOOT_HEADER_SIZE - 56);
    a71_sha256_final(&hash, digest);
    for (i = 0; i < sizeof(digest); i++) {
        if (digest[i] != io_buf[24 + i])
            return A71BOOT_ERR_HEADER;
    }

    out->version = A71BOOT_VERSION;
    out->count = count;
    out->device_size = device_size;

    for (i = 0; i < count; i++) {
        const uint8_t *raw = io_buf + 56 + i * 96;
        struct a71boot_entry *entry = &out->entries[i];
        size_t n;

        for (n = 0; n < A71BOOT_NAME_MAX; n++) {
            entry->name[n] = (char)raw[n];
            if (entry->name[n] == '\0')
                break;
        }
        if (n == A71BOOT_NAME_MAX)
            return A71BOOT_ERR_NAME;
        if (!name_valid(entry->name))
            return A71BOOT_ERR_NAME;

        entry->offset = le64(raw + 48);
        entry->size = le64(raw + 56);
        copy_bytes(entry->sha256, raw + 64, A71BOOT_SHA256_SIZE);

        if (entry->offset < A71BOOT_HEADER_SIZE ||
            (entry->offset % 4096) != 0 ||
            entry->size > device_size ||
            entry->offset > device_size - entry->size)
            return A71BOOT_ERR_BOUNDS;

        for (j = 0; j < i; j++) {
            const char *a = out->entries[j].name;
            const char *b = entry->name;
            size_t k = 0;
            while (a[k] && a[k] == b[k])
                k++;
            if (a[k] == b[k])
                return A71BOOT_ERR_ENTRY;
        }
    }
    return A71BOOT_OK;
}

const struct a71boot_entry *a71boot_find(const struct a71boot *image, const char *name)
{
    uint32_t i;
    if (!image || !name)
        return 0;
    for (i = 0; i < image->count; i++) {
        const char *a = image->entries[i].name;
        size_t k = 0;
        while (a[k] && a[k] == name[k] && k < A71BOOT_NAME_MAX)
            k++;
        if (a[k] == name[k] && k < A71BOOT_NAME_MAX)
            return &image->entries[i];
    }
    return 0;
}

int a71boot_verify_entry(a71boot_read_fn read, void *ctx,
                         const struct a71boot_entry *entry)
{
    struct a71_sha256_ctx hash;
    uint8_t digest[32];
    uint64_t offset, remaining;
    size_t chunk;
    size_t i;

    if (!read || !entry)
        return A71BOOT_ERR_IO;

    a71_sha256_init(&hash);
    offset = entry->offset;
    remaining = entry->size;
    while (remaining) {
        chunk = remaining > sizeof(io_buf) ? sizeof(io_buf) : (size_t)remaining;
        if (read(ctx, offset, io_buf, chunk) != 0)
            return A71BOOT_ERR_IO;
        a71_sha256_update(&hash, io_buf, chunk);
        offset += chunk;
        remaining -= chunk;
    }
    a71_sha256_final(&hash, digest);
    for (i = 0; i < sizeof(digest); i++) {
        if (digest[i] != entry->sha256[i])
            return A71BOOT_ERR_HASH;
    }
    return A71BOOT_OK;
}

const char *a71boot_strerror(int error)
{
    switch (error) {
    case A71BOOT_OK: return "ok";
    case A71BOOT_ERR_IO: return "erreur E/S";
    case A71BOOT_ERR_MAGIC: return "magie absente";
    case A71BOOT_ERR_VERSION: return "version non supportee";
    case A71BOOT_ERR_HEADER: return "en-tete invalide";
    case A71BOOT_ERR_ENTRY: return "entree invalide ou dupliquee";
    case A71BOOT_ERR_NAME: return "nom invalide";
    case A71BOOT_ERR_BOUNDS: return "entree hors image";
    case A71BOOT_ERR_NOT_FOUND: return "entree absente";
    case A71BOOT_ERR_HASH: return "SHA-256 invalide";
    default: return "erreur inconnue";
    }
}
