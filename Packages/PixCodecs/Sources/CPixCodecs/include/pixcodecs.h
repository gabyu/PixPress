// PixCodecs C shim: one small, uniform API over the native codec libraries.
// Every encoder takes 8-bit RGBA pixels (row stride = width * 4) and returns a
// malloc'd buffer; every decoder returns malloc'd RGBA pixels. Release them with
// pix_buffer_free / pix_image_free. Functions return 0 on success.
//
// Option structs mirror Squoosh's encoder options (codecs/*/enc/*_enc.cpp in
// GoogleChromeLabs/squoosh) so presets map one to one.
#ifndef PIXCODECS_H
#define PIXCODECS_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  uint8_t *data;
  size_t size;
} pix_buffer;

typedef struct {
  uint8_t *rgba;
  int width;
  int height;
} pix_image;

void pix_buffer_free(pix_buffer *buffer);
void pix_image_free(pix_image *image);

enum {
  PIX_OK = 0,
  PIX_ERR_ARGS = -1,
  PIX_ERR_MEMORY = -2,
  PIX_ERR_CODEC = -3,
};

// ------------------------------------------------------------------ MozJPEG

typedef struct {
  int quality;                 // 0-100
  bool baseline;
  bool arithmetic;
  bool progressive;
  bool optimize_coding;
  int smoothing;               // 0-100
  int color_space;             // 1 grayscale, 2 RGB, 3 YCbCr
  int quant_table;             // 0-8, mozjpeg base quant table index
  bool trellis_multipass;
  bool trellis_opt_zero;
  bool trellis_opt_table;
  int trellis_loops;           // 1-50
  bool auto_subsample;
  int chroma_subsample;        // 1-4
  bool separate_chroma_quality;
  int chroma_quality;          // 0-100
} pix_mozjpeg_options;

void pix_mozjpeg_default_options(pix_mozjpeg_options *options);
int pix_mozjpeg_encode(const uint8_t *rgba, int width, int height,
                       const pix_mozjpeg_options *options, pix_buffer *out);
int pix_jpeg_decode(const uint8_t *data, size_t size, pix_image *out);
const char *pix_mozjpeg_version(void);

// ------------------------------------------------------------------ WebP

typedef struct {
  float quality;               // 0-100
  int method;                  // 0-6 effort
  int sns_strength;            // 0-100
  int filter_strength;         // 0-100
  int filter_sharpness;        // 0-7
  int filter_type;             // 0 simple, 1 strong
  int partitions;              // 0-3
  int segments;                // 1-4
  int pass;                    // 1-10
  int preprocessing;           // 0-2
  bool autofilter;
  int partition_limit;         // 0-100
  int alpha_compression;       // 0-1
  int alpha_filtering;         // 0-2
  int alpha_quality;           // 0-100
  bool lossless;
  bool exact;
  int image_hint;              // 0 default, 1 picture, 2 photo, 3 graph
  int target_size;             // bytes, 0 = off
  float target_psnr;           // 0 = off
  int near_lossless;           // 0-100, 100 = off
  bool use_sharp_yuv;
} pix_webp_options;

void pix_webp_default_options(pix_webp_options *options);
int pix_webp_encode(const uint8_t *rgba, int width, int height,
                    const pix_webp_options *options, pix_buffer *out);
int pix_webp_decode(const uint8_t *data, size_t size, pix_image *out);
int pix_webp_config(const pix_webp_options *options, void *webp_config);  // fills a WebPConfig
int pix_webp_version(void);    // 0xMMmmpp

// ------------------------------------------------------------------ AVIF

typedef enum {
  PIX_AVIF_SUBSAMPLE_400 = 0,
  PIX_AVIF_SUBSAMPLE_420 = 1,
  PIX_AVIF_SUBSAMPLE_422 = 2,
  PIX_AVIF_SUBSAMPLE_444 = 3,
} pix_avif_subsample;

typedef enum {
  PIX_AVIF_TUNE_AUTO = 0,
  PIX_AVIF_TUNE_PSNR = 1,
  PIX_AVIF_TUNE_SSIM = 2,
} pix_avif_tune;

typedef struct {
  int quality;                 // 0-100
  int quality_alpha;           // 0-100, -1 = same as quality
  int denoise_level;           // 0-50
  int tile_rows_log2;          // 0-6
  int tile_cols_log2;          // 0-6
  int speed;                   // 0 (slowest) - 10 (fastest)
  pix_avif_subsample subsample;
  bool chroma_delta_q;
  int sharpness;               // 0-7
  pix_avif_tune tune;
  bool enable_sharp_yuv;
  bool lossless;
  int max_threads;             // 0 = all cores
} pix_avif_options;

void pix_avif_default_options(pix_avif_options *options);
int pix_avif_encode(const uint8_t *rgba, int width, int height,
                    const pix_avif_options *options, pix_buffer *out);
int pix_avif_decode(const uint8_t *data, size_t size, pix_image *out);
const char *pix_avif_version(void);

// ------------------------------------------------------------------ JPEG XL

typedef struct {
  int effort;                  // 1-9 (Squoosh "speed")
  float quality;               // 0-100, 100 = lossless
  bool progressive;
  int epf;                     // -1 auto, 0-3
  bool lossy_palette;
  int decoding_speed_tier;     // 0-4
  float photon_noise_iso;      // 0 = off
  bool lossy_modular;
} pix_jxl_options;

void pix_jxl_default_options(pix_jxl_options *options);
int pix_jxl_encode(const uint8_t *rgba, int width, int height,
                   const pix_jxl_options *options, pix_buffer *out);
int pix_jxl_decode(const uint8_t *data, size_t size, pix_image *out);
uint32_t pix_jxl_version(void); // MMMmmmppp

// ------------------------------------------------------------------ OxiPNG (Rust)

int pix_oxipng_encode_rgba(const uint8_t *rgba, uint32_t width, uint32_t height,
                           uint8_t level, bool interlace, uint8_t **out, size_t *out_len);
int pix_oxipng_optimize_png(const uint8_t *png, size_t png_len, uint8_t level,
                            bool interlace, uint8_t **out, size_t *out_len);
int pix_oxipng_encode(const uint8_t *rgba, int width, int height, int level,
                      bool interlace, pix_buffer *out);

// ------------------------------------------------------------------ WebP v2 (experimental)

typedef struct {
  float quality;               // 0-100 (100 = lossless)
  float alpha_quality;         // 0-100
  int effort;                  // 0-9
  int pass;                    // 1-10
  int uv_mode;                 // 0 adapt, 1 4:2:0, 2 4:4:4, 3 auto
  float sns;                   // 0-100 spatial noise shaping
  int csp_type;                // 0 YCoCg, 1 YCbCr, 2 custom, 3 YIQ
  int error_diffusion;         // 0-100
  bool use_random_matrix;
} pix_wp2_options;

void pix_wp2_default_options(pix_wp2_options *options);
int pix_wp2_encode(const uint8_t *rgba, int width, int height,
                   const pix_wp2_options *options, pix_buffer *out);
int pix_wp2_decode(const uint8_t *data, size_t size, pix_image *out);

// ------------------------------------------------------------------ Resize (Rust)

// Squoosh's resize filters. method: 0 triangle, 1 Catmull-Rom, 2 Mitchell, 3 Lanczos3.
// `dst` holds dst_w * dst_h * 4 bytes. Returns 0 on success.
int pix_resize_rgba(const uint8_t *src, uint32_t src_w, uint32_t src_h, uint8_t *dst,
                    uint32_t dst_w, uint32_t dst_h, uint32_t method, bool premultiply,
                    bool linear);

// hq2x/hq3x/hq4x pixel-art upscaling. `dst` holds (src_w*factor)*(src_h*factor)*4 bytes.
int pix_hqx_rgba(const uint8_t *src, uint32_t src_w, uint32_t src_h, uint32_t factor,
                 uint8_t *dst);

// ------------------------------------------------------------------ QOI

int pix_qoi_encode(const uint8_t *rgba, int width, int height, pix_buffer *out);
int pix_qoi_decode(const uint8_t *data, size_t size, pix_image *out);

// ------------------------------------------------------------------ Reduce palette + dithering

// How pixels are mapped onto the palette. Palettes come from libimagequant, except for
// Lattice-Boltzmann, which dithers each channel on an even grid of levels.
typedef enum {
  PIX_DITHER_NONE = 0,
  PIX_DITHER_FLOYD_STEINBERG,  // libimagequant's remapper; amount = dithering level
  PIX_DITHER_STUCKI,
  PIX_DITHER_ATKINSON,
  PIX_DITHER_BAYER2,
  PIX_DITHER_BAYER4,
  PIX_DITHER_BAYER8,
  PIX_DITHER_RANDOM,
  PIX_DITHER_HALFTONE,         // clustered dots: dot_size px pitch, angle degrees
  PIX_DITHER_LATTICE_BOLTZMANN // Hagenburg et al. 2009; iterations = max iterations
} pix_dither_mode;

typedef struct {
  int colors;       // 2-256
  int mode;         // pix_dither_mode
  float amount;     // 0-1: error strength, or threshold spread for ordered/random/halftone
  int dot_size;     // halftone cell size in px, 3 and up
  float angle;      // halftone screen angle in degrees
  int iterations;   // Lattice-Boltzmann iteration cap
} pix_palette_options;

void pix_palette_default_options(pix_palette_options *options);

// Reduce `rgba` to a palette and write the dithered result (RGBA) into `out_rgba`
// (width*height*4 bytes). Returns 0 on success.
int pix_palette_reduce(const uint8_t *rgba, int width, int height,
                       const pix_palette_options *options, uint8_t *out_rgba);

// ------------------------------------------------------------------ GIF and animation

// Make alpha on/off for GIF. Pixels below `threshold` (0-255) become fully transparent when `keep_transparency`;
// all others are blended onto the matte colour and made opaque.
void pix_flatten_alpha(const uint8_t *rgba, size_t count, bool keep_transparency, int threshold,
                       uint8_t r, uint8_t g, uint8_t b, uint8_t *out);

// Still GIF. Images with more colours than GIF can hold (256) are reduced without dithering.
int pix_gif_encode(const uint8_t *rgba, int width, int height, pix_buffer *out);

// Animated GIF, one frame at a time. `plays` 0 = forever. `reference` (may be NULL) is the frame before palette
// reduction: a pixel is stored again only when its reference colour changed, so dithering does not shimmer.
typedef struct pix_gif pix_gif;
pix_gif *pix_gif_begin(int width, int height, int plays);
int pix_gif_add(pix_gif *gif, const uint8_t *rgba, const uint8_t *reference, int delay_ms);
int pix_gif_finish(pix_gif *gif, pix_buffer *out);
void pix_gif_free(pix_gif *gif);

typedef struct pix_webp_anim pix_webp_anim;
pix_webp_anim *pix_webp_anim_begin(int width, int height, int plays, const pix_webp_options *options);
int pix_webp_anim_add(pix_webp_anim *anim, const uint8_t *rgba, int delay_ms);
int pix_webp_anim_finish(pix_webp_anim *anim, pix_buffer *out);
void pix_webp_anim_free(pix_webp_anim *anim);

// Threshold functions behind the ordered modes, exposed for tests. Each returns a value in [0, 1).
float pix_bayer_threshold(int size, int x, int y);                        // size 2, 4 or 8
float pix_halftone_threshold(int x, int y, float dot_size, float angle);  // clustered dot

const char *pix_imagequant_version(void);

#ifdef __cplusplus
}
#endif

#endif
