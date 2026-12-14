/*
 * main.c - test hôte du lecteur A71BOOT (pas de matériel requis).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "a71boot.h"
#include "sha256.h"

static int file_read(void *ctx, uint64_t offset, void *buf, size_t len)
{
    FILE *f = ctx;
    if (fseek(f, (long)offset, SEEK_SET) != 0)
        return -1;
    return fread(buf, 1, len, f) == len ? 0 : -1;
}

static int file_size(FILE *f, uint64_t *size)
{
    long end;
    if (fseek(f, 0, SEEK_END) != 0)
        return -1;
    end = ftell(f);
    if (end < 0)
        return -1;
    *size = (uint64_t)end;
    return 0;
}

static void to_hex(const uint8_t *data, size_t len, char *out)
{
    static const char hex[] = "0123456789abcdef";
    size_t i;
    for (i = 0; i < len; i++) {
        out[i * 2] = hex[data[i] >> 4];
        out[i * 2 + 1] = hex[data[i] & 15];
    }
    out[len * 2] = '\0';
}

static int sha_selftest(void)
{
    static const struct {
        const char *input;
        const char *expected;
    } tests[] = {
        { "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
        { "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" },
        { "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
          "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1" },
    };
    size_t i;
    for (i = 0; i < sizeof(tests) / sizeof(tests[0]); i++) {
        struct a71_sha256_ctx ctx;
        uint8_t digest[32];
        char hex[65];
        a71_sha256_init(&ctx);
        a71_sha256_update(&ctx, tests[i].input, strlen(tests[i].input));
        a71_sha256_final(&ctx, digest);
        to_hex(digest, sizeof(digest), hex);
        if (strcmp(hex, tests[i].expected) != 0) {
            fprintf(stderr, "SHA-256 test %zu : %s != %s\n", i, hex, tests[i].expected);
            return 1;
        }
    }
    printf("SHA-256 : 3 vecteurs OK\n");
    return 0;
}

static int verify_file(const char *path)
{
    FILE *f = fopen(path, "rb");
    struct a71boot image;
    uint64_t size;
    uint32_t i;
    int rc;

    if (!f) {
        fprintf(stderr, "fichier absent : %s\n", path);
        return 1;
    }
    if (file_size(f, &size) != 0) {
        fclose(f);
        return 1;
    }
    rc = a71boot_open(file_read, f, size, &image);
    if (rc != A71BOOT_OK) {
        fprintf(stderr, "ouverture : %s\n", a71boot_strerror(rc));
        fclose(f);
        return 1;
    }
    printf("A71BOOT v%u : %u entree(s), %llu octets\n",
           image.version, image.count, (unsigned long long)size);
    for (i = 0; i < image.count; i++) {
        const struct a71boot_entry *entry = &image.entries[i];
        printf("  %-24s offset=%llu size=%llu ", entry->name,
               (unsigned long long)entry->offset,
               (unsigned long long)entry->size);
        rc = a71boot_verify_entry(file_read, f, entry);
        if (rc != A71BOOT_OK) {
            printf("SHA-256 INVALIDE (%s)\n", a71boot_strerror(rc));
            fclose(f);
            return 1;
        }
        printf("SHA-256 OK\n");
    }
    if (!a71boot_find(&image, "Image")) {
        fprintf(stderr, "entree Image absente\n");
        fclose(f);
        return 1;
    }
    fclose(f);
    return 0;
}

int main(int argc, char **argv)
{
    if (argc == 2 && strcmp(argv[1], "--selftest") == 0)
        return sha_selftest();
    if (argc == 3 && strcmp(argv[1], "--verify") == 0)
        return verify_file(argv[2]);
    fprintf(stderr, "usage: %s --selftest | --verify IMAGE\n", argv[0]);
    return 2;
}
