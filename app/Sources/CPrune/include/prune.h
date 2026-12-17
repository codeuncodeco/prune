// C interface to the Rust engine. Mirrors engine/src/lib.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { PRUNE_JPEG = 1, PRUNE_PNG = 2, PRUNE_WEBP = 3, PRUNE_AVIF = 4 };

typedef struct {
    uint8_t *data;
    size_t len;
    char *error; // NULL on success
} PruneResult;

typedef struct {
    const uint8_t *rgba;
    size_t width;
    size_t height;
    size_t stride;
    bool has_alpha;
    bool premultiplied;
} PruneImage;

typedef struct {
    uint32_t format;
    uint32_t quality;
    bool lossless;
    const uint8_t *icc;
    size_t icc_len;
    const uint8_t *exif_carrier;
    size_t exif_carrier_len;
} PruneSettings;

PruneResult prune_encode(const PruneImage *image, const PruneSettings *settings);
PruneResult prune_squeeze(const uint8_t *data, size_t len, uint32_t format, bool keep_metadata, uint16_t orientation);
PruneResult prune_scrub(const uint8_t *data, size_t len, uint32_t format, bool keep_metadata, uint16_t orientation);
uint32_t prune_jpeg_quality(const uint8_t *data, size_t len);
void prune_free(PruneResult result);
