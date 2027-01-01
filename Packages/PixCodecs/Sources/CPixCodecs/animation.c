// GIF writer and animated WebP for PixPress.
//
// The GIF side is our own: GIF89a + LZW, palettes from palette.c (libimagequant). Frames are streamed, only two are
// held at a time. Each frame stores just the rectangle that changed, with unchanged pixels left transparent, which is
// what keeps animated GIFs small.

#include "pixcodecs.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include <webp/encode.h>
#include <webp/mux.h>

#define OPAQUE_ALPHA 128  // GIF pixels are on or off; callers flatten first, this only rounds what is left

// ------------------------------------------------------------------ alpha

void pix_flatten_alpha(const uint8_t *rgba, size_t count, bool keep_transparency, int threshold,
                       uint8_t r, uint8_t g, uint8_t b, uint8_t *out) {
  const int matte[3] = {r, g, b};
  for (size_t i = 0; i < count; i++) {
    const uint8_t *s = rgba + i * 4;
    uint8_t *d = out + i * 4;
    const int a = s[3];
    if (keep_transparency && (a == 0 || a < threshold)) {
      memset(d, 0, 4);
      continue;
    }
    for (int k = 0; k < 3; k++) d[k] = (uint8_t)((s[k] * a + matte[k] * (255 - a) + 127) / 255);
    d[3] = 255;
  }
}

// ------------------------------------------------------------------ growing byte buffer

typedef struct { uint8_t *data; size_t size, cap; int failed; } bytes_t;

static void put(bytes_t *b, const void *src, size_t n) {
  if (b->failed) return;
  if (b->size + n > b->cap) {
    size_t cap = b->cap ? b->cap : 4096;
    while (cap < b->size + n) cap *= 2;
    uint8_t *grown = realloc(b->data, cap);
    if (!grown) { b->failed = 1; return; }
    b->data = grown;
    b->cap = cap;
  }
  memcpy(b->data + b->size, src, n);
  b->size += n;
}
static void put8(bytes_t *b, int v) { const uint8_t c = (uint8_t)v; put(b, &c, 1); }
static void put16(bytes_t *b, int v) { put8(b, v & 255); put8(b, (v >> 8) & 255); }

// ------------------------------------------------------------------ LZW

typedef struct {
  bytes_t *out;
  uint8_t block[255];
  int used;
  uint32_t bits;
  int nbits;
} bitstream_t;

static void flush_block(bitstream_t *s) {
  if (!s->used) return;
  put8(s->out, s->used);
  put(s->out, s->block, (size_t)s->used);
  s->used = 0;
}

static void put_code(bitstream_t *s, int code, int width) {
  s->bits |= (uint32_t)code << s->nbits;
  s->nbits += width;
  while (s->nbits >= 8) {
    s->block[s->used++] = (uint8_t)s->bits;
    s->bits >>= 8;
    s->nbits -= 8;
    if (s->used == 255) flush_block(s);
  }
}

#define LZW_SLOTS 16384  // four times the 4096 codes, power of two

static int write_lzw(bytes_t *out, const uint8_t *indices, size_t count, int min_size) {
  int32_t *keys = malloc(LZW_SLOTS * sizeof(int32_t));
  uint16_t *codes = malloc(LZW_SLOTS * sizeof(uint16_t));
  if (!keys || !codes) { free(keys); free(codes); return PIX_ERR_MEMORY; }
  const int clear = 1 << min_size;
  int next = clear + 2, width = min_size + 1;
  memset(keys, 0xFF, LZW_SLOTS * sizeof(int32_t));

  put8(out, min_size);
  bitstream_t s = {.out = out};
  put_code(&s, clear, width);
  int prefix = indices[0];
  for (size_t i = 1; i < count; i++) {
    const int c = indices[i];
    const int32_t key = (int32_t)(prefix << 8 | c);
    uint32_t slot = ((uint32_t)key * 2654435761u) >> 18;
    while (keys[slot] != -1 && keys[slot] != key) slot = (slot + 1) & (LZW_SLOTS - 1);
    if (keys[slot] == key) { prefix = codes[slot]; continue; }
    put_code(&s, prefix, width);
    if (next < 4096) {
      if (next == 1 << width) width++;
      keys[slot] = key;
      codes[slot] = (uint16_t)next++;
    } else {
      put_code(&s, clear, width);
      memset(keys, 0xFF, LZW_SLOTS * sizeof(int32_t));
      next = clear + 2;
      width = min_size + 1;
    }
    prefix = c;
  }
  put_code(&s, prefix, width);
  if (next < 4096 && next == 1 << width) width++;  // the reader adds one more code before the end marker
  put_code(&s, clear + 1, width);
  if (s.nbits > 0) put_code(&s, 0, 8 - s.nbits);
  flush_block(&s);
  put8(out, 0);
  free(keys);
  free(codes);
  return PIX_OK;
}

// ------------------------------------------------------------------ colour tables

#define TABLE_SLOTS 1024

typedef struct {
  uint8_t rgb[256 * 3];
  int count;
  uint32_t keys[TABLE_SLOTS];  // colour | 0xFF000000, 0 = free
  uint8_t index[TABLE_SLOTS];
} table_t;

static inline uint32_t color_key(const uint8_t *p) {
  return 0xFF000000u | (uint32_t)p[0] << 16 | (uint32_t)p[1] << 8 | p[2];
}

static inline uint32_t table_slot(const table_t *t, uint32_t key) {
  uint32_t slot = (key * 2654435761u) >> 22;
  while (t->keys[slot] && t->keys[slot] != key) slot = (slot + 1) & (TABLE_SLOTS - 1);
  return slot;
}

static int table_find(const table_t *t, uint32_t key) {
  const uint32_t slot = table_slot(t, key);
  return t->keys[slot] ? t->index[slot] : -1;
}

// Collects the colours of `count` pixels. 0 when there are more than `max`.
static int table_collect(table_t *t, const uint8_t *rgba, size_t count, int max) {
  memset(t, 0, sizeof(*t));
  for (size_t i = 0; i < count; i++) {
    const uint32_t key = color_key(rgba + i * 4);
    const uint32_t slot = table_slot(t, key);
    if (t->keys[slot]) continue;
    if (t->count == max) return 0;
    t->keys[slot] = key;
    t->index[slot] = (uint8_t)t->count;
    memcpy(t->rgb + t->count * 3, rgba + i * 4, 3);
    t->count++;
  }
  return 1;
}

static int table_bits(int entries) {
  int bits = 1;
  while (1 << bits < entries) bits++;
  return bits;
}

static void put_table(bytes_t *out, const table_t *t, int bits) {
  static const uint8_t zero[3] = {0};
  for (int i = 0; i < 1 << bits; i++) put(out, i < t->count ? t->rgb + i * 3 : zero, 3);
}

// ------------------------------------------------------------------ GIF

struct pix_gif {
  int width, height, plays;
  bytes_t out;
  uint32_t *canvas;     // what the viewer shows before the pending frame: reference colours, 0 = transparent
  uint8_t *pixels;      // pending frame, RGBA
  uint32_t *target;     // pending frame, reference colours
  uint32_t *incoming;   // the frame after it
  uint8_t *draw;        // drawn pixels, packed
  uint8_t *indices;
  int pending, delay_ms, written;
  double clock_ms;      // exact end of the last written frame
  long clock_cs;        // the same as rounded in the file
  table_t global, local;
  int global_bits;
};

void pix_gif_free(pix_gif *g) {
  if (!g) return;
  free(g->out.data); free(g->canvas); free(g->pixels); free(g->target); free(g->incoming);
  free(g->draw); free(g->indices);
  free(g);
}

pix_gif *pix_gif_begin(int width, int height, int plays) {
  if (width <= 0 || height <= 0 || width > 65535 || height > 65535) return NULL;
  pix_gif *g = calloc(1, sizeof(*g));
  if (!g) return NULL;
  const size_t n = (size_t)width * height;
  g->width = width;
  g->height = height;
  g->plays = plays;
  g->canvas = calloc(n, 4);
  g->pixels = malloc(n * 4);
  g->target = malloc(n * 4);
  g->incoming = malloc(n * 4);
  g->draw = malloc(n * 4);
  g->indices = malloc(n);
  if (!g->canvas || !g->pixels || !g->target || !g->incoming || !g->draw || !g->indices) {
    pix_gif_free(g);
    return NULL;
  }
  return g;
}

static void grow(int box[4], int x, int y) {
  if (x < box[0]) box[0] = x;
  if (y < box[1]) box[1] = y;
  if (x > box[2]) box[2] = x;
  if (y > box[3]) box[3] = y;
}

// Writes the pending frame. `next` is the frame after it, NULL for the last one.
static int write_pending(pix_gif *g, const uint32_t *next) {
  const int w = g->width, h = g->height;
  const int still = !g->written && !next;

  // A GIF frame can only add pixels. To make one transparent again, this frame has to be wiped after it was shown,
  // so its rectangle must cover every pixel that the next frame needs gone.
  int wipe = 0, see_through = 0;
  int box[4] = {w, h, -1, -1};
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      const size_t i = (size_t)y * w + x;
      const int gone = next && g->target[i] && !next[i];
      wipe |= gone;
      see_through |= !g->target[i];
      if (gone || g->target[i] != g->canvas[i]) grow(box, x, y);
    }
  }
  if (still) { box[0] = box[1] = 0; box[2] = w - 1; box[3] = h - 1; }
  if (box[2] < 0) box[0] = box[1] = box[2] = box[3] = 0;  // nothing changed: one transparent pixel
  const int bw = box[2] - box[0] + 1, bh = box[3] - box[1] + 1;
  const size_t area = (size_t)bw * bh;

  // Pack the pixels to draw; the others show what is already there.
  size_t drawn = 0;
  for (int y = box[1]; y <= box[3]; y++) {
    for (int x = box[0]; x <= box[2]; x++) {
      const size_t i = (size_t)y * w + x;
      if (g->target[i] && g->target[i] != g->canvas[i]) memcpy(g->draw + 4 * drawn++, g->pixels + i * 4, 4);
    }
  }
  // Also flag frames that are see-through only outside their rectangle: ImageIO shows them on black otherwise.
  const int holes = drawn < area || see_through;
  for (size_t i = 0; i < drawn; i++) g->draw[i * 4 + 3] = 255;

  const int max = holes ? 255 : 256;
  if (!table_collect(&g->local, g->draw, drawn, max)) {
    pix_palette_options o;
    pix_palette_default_options(&o);
    o.colors = max;
    uint8_t *reduced = malloc(drawn * 4);
    if (!reduced) return PIX_ERR_MEMORY;
    const int rc = pix_palette_reduce(g->draw, (int)drawn, 1, &o, reduced);
    if (rc == PIX_OK) memcpy(g->draw, reduced, drawn * 4);
    free(reduced);
    if (rc != PIX_OK) return rc;
    if (!table_collect(&g->local, g->draw, drawn, max)) return PIX_ERR_CODEC;
  }

  const table_t *table = &g->local;
  int bits = table_bits(g->local.count + holes), use_global = 0;
  if (!g->written) {
    // The first frame's colours are the file's table. Keep a free slot for the holes of later frames.
    if (next && g->local.count < 256) bits = table_bits(g->local.count + 1);
    g->global = g->local;
    g->global_bits = bits;
    use_global = 1;
    put(&g->out, "GIF89a", 6);
    put16(&g->out, w);
    put16(&g->out, h);
    put8(&g->out, 0x80 | 0x70 | (bits - 1));
    put8(&g->out, 0);
    put8(&g->out, 0);
    put_table(&g->out, &g->global, bits);
    if (next && g->plays != 1) {  // without this block a GIF plays once
      put(&g->out, "\x21\xFF\x0BNETSCAPE2.0\x03\x01", 16);
      put16(&g->out, g->plays <= 0 ? 0 : (g->plays - 1 > 65535 ? 65535 : g->plays - 1));
      put8(&g->out, 0);
    }
  } else if (!holes || g->global.count < 1 << g->global_bits) {
    use_global = 1;
    for (int i = 0; i < g->local.count && use_global; i++) {
      use_global = table_find(&g->global, color_key(g->local.rgb + i * 3)) >= 0;
    }
  }
  if (use_global) { table = &g->global; bits = g->global_bits; }
  const int transparent = table->count;  // first unused slot, kept free when there are holes

  size_t d = 0, k = 0;
  for (int y = box[1]; y <= box[3]; y++) {
    for (int x = box[0]; x <= box[2]; x++, k++) {
      const size_t i = (size_t)y * w + x;
      g->indices[k] = (uint8_t)(g->target[i] && g->target[i] != g->canvas[i]
                                    ? table_find(table, color_key(g->draw + 4 * d++)) : transparent);
    }
  }

  if (!still || holes) {
    // Round against the running clock so short delays do not drift. Browsers slow 0 and 1 (hundredths) down to 10:
    // never turn a faster-than-GIF delay into one of those.
    g->clock_ms += g->delay_ms;
    int cs = (int)(lround(g->clock_ms / 10) - g->clock_cs);
    if (cs < 2 && g->delay_ms >= 15) cs = 2;
    if (cs < 0) cs = 0;
    if (cs > 65535) cs = 65535;
    g->clock_cs += cs;
    put(&g->out, "\x21\xF9\x04", 3);
    put8(&g->out, (next ? (wipe ? 2 : 1) << 2 : 0) | (holes ? 1 : 0));
    put16(&g->out, still ? 0 : cs);
    put8(&g->out, holes ? transparent : 0);
    put8(&g->out, 0);
  }
  put8(&g->out, 0x2C);
  put16(&g->out, box[0]);
  put16(&g->out, box[1]);
  put16(&g->out, bw);
  put16(&g->out, bh);
  put8(&g->out, use_global ? 0 : 0x80 | (bits - 1));
  if (!use_global) put_table(&g->out, table, bits);
  const int rc = write_lzw(&g->out, g->indices, area, bits < 2 ? 2 : bits);
  if (rc != PIX_OK) return rc;

  memcpy(g->canvas, g->target, (size_t)w * h * 4);
  if (wipe) {
    for (int y = box[1]; y <= box[3]; y++) memset(g->canvas + (size_t)y * w + box[0], 0, (size_t)bw * 4);
  }
  g->written++;
  return g->out.failed ? PIX_ERR_MEMORY : PIX_OK;
}

int pix_gif_add(pix_gif *g, const uint8_t *rgba, const uint8_t *reference, int delay_ms) {
  if (!g || !rgba) return PIX_ERR_ARGS;
  if (!reference) reference = rgba;
  const size_t n = (size_t)g->width * g->height;
  for (size_t i = 0; i < n; i++) {
    g->incoming[i] = rgba[i * 4 + 3] < OPAQUE_ALPHA ? 0 : color_key(reference + i * 4);
  }
  if (g->pending) {
    const int rc = write_pending(g, g->incoming);
    if (rc != PIX_OK) return rc;
  }
  uint32_t *swap = g->target;
  g->target = g->incoming;
  g->incoming = swap;
  memcpy(g->pixels, rgba, n * 4);
  g->delay_ms = delay_ms < 0 ? 0 : delay_ms;
  g->pending = 1;
  return PIX_OK;
}

int pix_gif_finish(pix_gif *g, pix_buffer *out) {
  if (!g || !out || !g->pending) return PIX_ERR_ARGS;
  const int rc = write_pending(g, NULL);
  if (rc != PIX_OK) return rc;
  put8(&g->out, 0x3B);
  if (g->out.failed) return PIX_ERR_MEMORY;
  out->data = g->out.data;
  out->size = g->out.size;
  memset(&g->out, 0, sizeof(g->out));
  g->pending = 0;
  return PIX_OK;
}

int pix_gif_encode(const uint8_t *rgba, int width, int height, pix_buffer *out) {
  if (!rgba || !out) return PIX_ERR_ARGS;
  pix_gif *g = pix_gif_begin(width, height, 1);
  if (!g) return PIX_ERR_MEMORY;
  int rc = pix_gif_add(g, rgba, NULL, 0);
  if (rc == PIX_OK) rc = pix_gif_finish(g, out);
  pix_gif_free(g);
  return rc;
}

// ------------------------------------------------------------------ animated WebP

struct pix_webp_anim {
  WebPAnimEncoder *encoder;
  WebPConfig config;
  int width, height, clock_ms;
};

void pix_webp_anim_free(pix_webp_anim *a) {
  if (!a) return;
  WebPAnimEncoderDelete(a->encoder);
  free(a);
}

pix_webp_anim *pix_webp_anim_begin(int width, int height, int plays, const pix_webp_options *o) {
  if (!o || width <= 0 || height <= 0 || width > WEBP_MAX_DIMENSION || height > WEBP_MAX_DIMENSION) return NULL;
  pix_webp_anim *a = calloc(1, sizeof(*a));
  if (!a) return NULL;
  a->width = width;
  a->height = height;
  WebPAnimEncoderOptions options;
  if (!WebPAnimEncoderOptionsInit(&options) || pix_webp_config(o, &a->config) != PIX_OK) {
    free(a);
    return NULL;
  }
  options.anim_params.loop_count = plays < 0 ? 0 : (plays > 65535 ? 65535 : plays);  // 0 = forever, like ours
  a->encoder = WebPAnimEncoderNew(width, height, &options);
  if (!a->encoder) { free(a); return NULL; }
  return a;
}

int pix_webp_anim_add(pix_webp_anim *a, const uint8_t *rgba, int delay_ms) {
  if (!a || !rgba) return PIX_ERR_ARGS;
  WebPPicture pic;
  if (!WebPPictureInit(&pic)) return PIX_ERR_CODEC;
  pic.width = a->width;
  pic.height = a->height;
  pic.use_argb = 1;
  int ok = WebPPictureImportRGBA(&pic, rgba, a->width * 4);
  if (ok) ok = WebPAnimEncoderAdd(a->encoder, &pic, a->clock_ms, &a->config);
  WebPPictureFree(&pic);
  a->clock_ms += delay_ms < 1 ? 1 : delay_ms;  // timestamps must increase
  return ok ? PIX_OK : PIX_ERR_CODEC;
}

int pix_webp_anim_finish(pix_webp_anim *a, pix_buffer *out) {
  if (!a || !out) return PIX_ERR_ARGS;
  WebPData data;
  WebPDataInit(&data);
  if (!WebPAnimEncoderAdd(a->encoder, NULL, a->clock_ms, NULL) || !WebPAnimEncoderAssemble(a->encoder, &data)) {
    WebPDataClear(&data);
    return PIX_ERR_CODEC;
  }
  out->data = malloc(data.size);
  if (out->data) memcpy(out->data, data.bytes, data.size);
  out->size = out->data ? data.size : 0;
  WebPDataClear(&data);
  return out->data ? PIX_OK : PIX_ERR_MEMORY;
}
