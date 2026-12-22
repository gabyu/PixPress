// Reduce palette + dithering for PixPress.
//
// libimagequant picks the palette (and does Floyd-Steinberg itself). Every other mode remaps the
// image onto that palette here: error diffusion (Stucki, Atkinson), ordered thresholds (Bayer,
// random noise, clustered-dot halftone) and, separately, Lattice-Boltzmann dithering.
//
// Lattice-Boltzmann follows Hagenburg, Breuss, Vogel, Weickert, Welk, "A Lattice Boltzmann Model
// for Rotationally Invariant Dithering" (ISVC 2009), eqs. (1)-(12) and Section 4.

#include "pixcodecs.h"

#include <dispatch/dispatch.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include <libimagequant.h>

#define PIX_PI 3.14159265358979323846

static inline int clamp_int(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }
static inline float clamp_f(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }

void pix_palette_default_options(pix_palette_options *o) {
  o->colors = 256;
  o->mode = PIX_DITHER_FLOYD_STEINBERG;
  o->amount = 1.0f;
  o->dot_size = 6;
  o->angle = 45.0f;
  o->iterations = 120;
  o->anti_alias = 0;
  o->smooth_radius = 1.0f;
}

// ------------------------------------------------------------------ palette lookup

typedef struct { uint8_t r, g, b, a; } pix_color;

typedef struct {
  pix_color e[256];
  int n;
  uint16_t *cache;    // (r>>2, g>>2, b>>2, a>>4) cell -> nearest palette index, 0xFFFF = unknown
  uint16_t *partner;  // same cells -> second colour to mix with (ordered modes), 0xFFFF unknown, 0xFFFE none
} pal_t;

#define CACHE_SIZE (1u << 22)

static int pal_init(pal_t *p, const liq_palette *src) {
  p->n = (int)src->count;
  if (p->n < 1) return 0;
  for (int i = 0; i < p->n; i++) {
    p->e[i] = (pix_color){src->entries[i].r, src->entries[i].g, src->entries[i].b, src->entries[i].a};
  }
  p->cache = malloc(CACHE_SIZE * sizeof(uint16_t));
  if (!p->cache) return 0;
  memset(p->cache, 0xFF, CACHE_SIZE * sizeof(uint16_t));
  return 1;
}

static int pal_enable_partners(pal_t *p) {
  p->partner = malloc(CACHE_SIZE * sizeof(uint16_t));
  if (!p->partner) return 0;
  memset(p->partner, 0xFF, CACHE_SIZE * sizeof(uint16_t));
  return 1;
}

static void pal_free(pal_t *p) {
  free(p->cache); p->cache = NULL;
  free(p->partner); p->partner = NULL;
}

static int pal_nearest_exact(const pal_t *p, int r, int g, int b, int a) {
  int best = 0;
  int best_d = 1 << 30;
  for (int i = 0; i < p->n; i++) {
    int dr = r - p->e[i].r, dg = g - p->e[i].g, db = b - p->e[i].b, da = a - p->e[i].a;
    int d = dr * dr + dg * dg + db * db + da * da;
    if (d < best_d) { best_d = d; best = i; }
  }
  return best;
}

// Nearest palette entry, memoized on a 64x64x64x16 grid of colour cells.
static int pal_lookup(pal_t *p, int r, int g, int b, int a) {
  r = clamp_int(r, 0, 255); g = clamp_int(g, 0, 255); b = clamp_int(b, 0, 255); a = clamp_int(a, 0, 255);
  uint32_t key = (uint32_t)(r >> 2) | ((uint32_t)(g >> 2) << 6) | ((uint32_t)(b >> 2) << 12) |
                 ((uint32_t)(a >> 4) << 18);
  uint16_t hit = p->cache[key];
  if (hit != 0xFFFF) return hit;
  int idx = pal_nearest_exact(p, (r & ~3) | 2, (g & ~3) | 2, (b & ~3) | 2, (a & ~15) | 8);
  p->cache[key] = (uint16_t)idx;
  return idx;
}

static inline void put_color(uint8_t *out, size_t pixel, pix_color c) {
  out[pixel * 4 + 0] = c.r; out[pixel * 4 + 1] = c.g; out[pixel * 4 + 2] = c.b; out[pixel * 4 + 3] = c.a;
}

// ------------------------------------------------------------------ error diffusion

typedef struct { int dx, dy; float w; } tap_t;

// Stucki: 1/42 * [. . X 8 4 / 2 4 8 4 2 / 1 2 4 2 1]
static const tap_t STUCKI[] = {
  {1, 0, 8.f / 42}, {2, 0, 4.f / 42},
  {-2, 1, 2.f / 42}, {-1, 1, 4.f / 42}, {0, 1, 8.f / 42}, {1, 1, 4.f / 42}, {2, 1, 2.f / 42},
  {-2, 2, 1.f / 42}, {-1, 2, 2.f / 42}, {0, 2, 4.f / 42}, {1, 2, 2.f / 42}, {2, 2, 1.f / 42},
};

// Atkinson: 1/8 to six neighbours; the last quarter of the error is dropped on purpose.
static const tap_t ATKINSON[] = {
  {1, 0, .125f}, {2, 0, .125f}, {-1, 1, .125f}, {0, 1, .125f}, {1, 1, .125f}, {0, 2, .125f},
};

static void diffuse(const uint8_t *rgba, int w, int h, pal_t *p, const tap_t *taps, int ntaps,
                    float amount, uint8_t *out) {
  const size_t count = (size_t)w * h;
  float *work = malloc(count * 3 * sizeof(float));
  if (!work) return;
  for (size_t i = 0; i < count; i++) {
    work[i * 3 + 0] = rgba[i * 4 + 0];
    work[i * 3 + 1] = rgba[i * 4 + 1];
    work[i * 3 + 2] = rgba[i * 4 + 2];
  }
  for (int y = 0; y < h; y++) {
    const int flip = y & 1;  // serpentine scan avoids directional worms
    for (int i = 0; i < w; i++) {
      const int x = flip ? w - 1 - i : i;
      const size_t px = (size_t)y * w + x;
      const int a = rgba[px * 4 + 3];
      float *v = &work[px * 3];
      const float r = clamp_f(v[0], 0, 255), g = clamp_f(v[1], 0, 255), b = clamp_f(v[2], 0, 255);
      const pix_color c = p->e[pal_lookup(p, (int)lroundf(r), (int)lroundf(g), (int)lroundf(b), a)];
      put_color(out, px, c);
      if (a == 0) continue;  // invisible pixels carry no error
      const float er = (r - c.r) * amount, eg = (g - c.g) * amount, eb = (b - c.b) * amount;
      for (int t = 0; t < ntaps; t++) {
        const int nx = x + (flip ? -taps[t].dx : taps[t].dx);
        const int ny = y + taps[t].dy;
        if (nx < 0 || nx >= w || ny >= h) continue;
        float *n = &work[((size_t)ny * w + nx) * 3];
        n[0] += er * taps[t].w; n[1] += eg * taps[t].w; n[2] += eb * taps[t].w;
      }
    }
  }
  free(work);
}

// ------------------------------------------------------------------ ordered thresholds

static int bayer_value(int n, int x, int y) {
  if (n == 1) return 0;
  const int h = n / 2;
  static const int quadrant[2][2] = {{0, 2}, {3, 1}};
  return 4 * bayer_value(h, x % h, y % h) + quadrant[y >= h][x >= h];
}

float pix_bayer_threshold(int size, int x, int y) {
  if (size != 2 && size != 4 && size != 8) size = 4;
  const int xm = ((x % size) + size) % size, ym = ((y % size) + size) % size;
  return (bayer_value(size, xm, ym) + 0.5f) / (float)(size * size);
}

static float noise_threshold(int x, int y) {
  uint32_t h = (uint32_t)x * 374761393u + (uint32_t)y * 668265263u + 0x9E3779B9u;
  h = (h ^ (h >> 13)) * 1274126177u;
  h ^= h >> 16;
  h = (h ^ (h >> 15)) * 2246822519u;
  h ^= h >> 13;
  return (float)(h >> 8) / 16777216.0f;
}

// Fraction of a unit cell covered by a disc of radius r around its centre. Used as the threshold,
// so every grey level lights exactly that share of the cell (dots grow, then merge at the corners).
float pix_halftone_threshold(int x, int y, float dot_size, float angle) {
  if (dot_size < 3.0f) dot_size = 3.0f;
  const double th = angle * PIX_PI / 180.0, c = cos(th), s = sin(th);
  const double px = x + 0.5, py = y + 0.5;
  const double u = (px * c + py * s) / dot_size, v = (-px * s + py * c) / dot_size;
  const double du = u - floor(u + 0.5), dv = v - floor(v + 0.5);
  const double r = sqrt(du * du + dv * dv);
  double area;
  if (r <= 0.5) {
    area = PIX_PI * r * r;
  } else {
    const double rr = r > 0.70710678 ? 0.70710678 : r;
    area = PIX_PI * rr * rr - 4.0 * (rr * rr * acos(0.5 / rr) - 0.5 * sqrt(rr * rr - 0.25));
  }
  if (area < 0) area = 0;
  if (area > 0.999999) area = 0.999999;
  return (float)area;
}

typedef struct {
  int mode;
  float dot_size, angle;
} threshold_t;

static float threshold_at(const threshold_t *t, int x, int y) {
  switch (t->mode) {
    case PIX_DITHER_BAYER2: return pix_bayer_threshold(2, x, y);
    case PIX_DITHER_BAYER4: return pix_bayer_threshold(4, x, y);
    case PIX_DITHER_BAYER8: return pix_bayer_threshold(8, x, y);
    case PIX_DITHER_RANDOM: return noise_threshold(x, y);
    default: return pix_halftone_threshold(x, y, t->dot_size, t->angle);
  }
}

static inline int cell_key(int r, int g, int b, int a) {
  return (int)((uint32_t)(r >> 2) | ((uint32_t)(g >> 2) << 6) | ((uint32_t)(b >> 2) << 12) | ((uint32_t)(a >> 4) << 18));
}

// The colour to mix with the nearest one `c1`, for a pixel near `target`: the palette entry whose
// line from c1 passes closest to the pixel, preferring short hops. Returns -1 if none lies "beyond" c1.
static int pal_find_partner(const pal_t *p, int c1, const int target[4]) {
  const pix_color a = p->e[c1];
  const int base[4] = {a.r, a.g, a.b, a.a};
  int best = -1;
  double best_cost = 1e300;
  for (int i = 0; i < p->n; i++) {
    if (i == c1) continue;
    const int d[4] = {p->e[i].r - base[0], p->e[i].g - base[1], p->e[i].b - base[2], p->e[i].a - base[3]};
    const double denom = (double)d[0] * d[0] + (double)d[1] * d[1] + (double)d[2] * d[2] + (double)d[3] * d[3];
    if (denom == 0) continue;
    double dot = 0;
    for (int k = 0; k < 4; k++) dot += (double)(target[k] - base[k]) * d[k];
    double r = dot / denom;
    if (r <= 0) continue;
    if (r > 1) r = 1;
    double err = 0;
    for (int k = 0; k < 4; k++) {
      const double diff = target[k] - (base[k] + r * d[k]);
      err += diff * diff;
    }
    const double cost = err + 0.1 * denom;
    if (cost < best_cost) { best_cost = cost; best = i; }
  }
  return best;
}

// Ordered dithering that keeps tone for any palette: each pixel is a mix of its two palette colours
// c1 (nearest) and c2, in proportion r along the line c1->c2, and the threshold decides which one
// it becomes. `amount` pulls the threshold toward 0.5, i.e. toward plain nearest-colour mapping.
// For halftone the darker colour is the "ink" that forms the dots.
static void ordered(const uint8_t *rgba, int w, int h, pal_t *p, const threshold_t *t, float amount,
                    uint8_t *out) {
  const int halftone = t->mode == PIX_DITHER_HALFTONE;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      const size_t px = (size_t)y * w + x;
      const int v[4] = {rgba[px * 4 + 0], rgba[px * 4 + 1], rgba[px * 4 + 2], rgba[px * 4 + 3]};
      const int c1 = pal_lookup(p, v[0], v[1], v[2], v[3]);
      if (v[3] == 0) { put_color(out, px, p->e[c1]); continue; }  // invisible: hidden RGB must not mix in
      const int key = cell_key(v[0], v[1], v[2], v[3]);
      int c2 = p->partner[key];
      if (c2 == 0xFFFF) {
        const int centre[4] = {(v[0] & ~3) | 2, (v[1] & ~3) | 2, (v[2] & ~3) | 2, (v[3] & ~15) | 8};
        c2 = pal_find_partner(p, c1, centre);
        p->partner[key] = (uint16_t)(c2 < 0 ? 0xFFFE : c2);
        if (c2 < 0) c2 = 0xFFFE;
      }
      if (c2 == 0xFFFE) { put_color(out, px, p->e[c1]); continue; }

      const pix_color a = p->e[c1], b = p->e[c2];
      const int d[4] = {b.r - a.r, b.g - a.g, b.b - a.b, b.a - a.a};
      const double denom = (double)d[0] * d[0] + (double)d[1] * d[1] + (double)d[2] * d[2] + (double)d[3] * d[3];
      double ratio = 0;
      for (int k = 0; k < 4; k++) ratio += (double)(v[k] - (k == 0 ? a.r : k == 1 ? a.g : k == 2 ? a.b : a.a)) * d[k];
      ratio = denom > 0 ? ratio / denom : 0;
      ratio = ratio < 0 ? 0 : (ratio > 1 ? 1 : ratio);

      const float tt = 0.5f + (threshold_at(t, x, y) - 0.5f) * amount;
      int pick_c2;
      if (halftone) {
        const int c2_darker = (b.r + b.g + b.b) < (a.r + a.g + a.b);
        const double ink = c2_darker ? ratio : 1.0 - ratio;  // share of the cell covered by the dot
        pick_c2 = c2_darker ? (tt < ink) : !(tt < ink);
      } else {
        pick_c2 = tt < ratio;
      }
      put_color(out, px, pick_c2 ? b : a);
    }
  }
}

// ------------------------------------------------------------------ Lattice-Boltzmann dithering

// Directions of the 3x3 stencil and their weights t_alpha (paper eq. 7).
static const int LB_DX[9] = {0, 1, -1, 0, 0, 1, -1, 1, -1};
static const int LB_DY[9] = {0, 0, 0, 1, -1, 1, 1, -1, -1};
static const float LB_T[9] = {4.f / 9, 1.f / 9, 1.f / 9, 1.f / 9, 1.f / 9, 1.f / 36, 1.f / 36, 1.f / 36, 1.f / 36};
#define LB_NU 1.0f  // "very low" grey value: such pixels drain completely (rule 2, eq. 10)

// Does the pixel with grey value `v` send particles to a neighbour with value `nv` (eq. 10)?
static inline int lb_sends(float v, float nv) {
  if (v > 255.0f || v < LB_NU) return 1;  // surplus and nearly empty pixels give to every neighbour
  return nv > v && nv < 255.0f;           // otherwise only towards brighter, unsaturated neighbours
}

// Sum of the weights a pixel spreads over: its own role (centre) plus allowed in-bounds neighbours.
static float lb_weight_sum(const float *u, int w, int h, int x, int y, float v) {
  float sum = (v > 255.0f || v < LB_NU) ? 0.0f : LB_T[0];
  for (int d = 1; d < 9; d++) {
    const int nx = x + LB_DX[d], ny = y + LB_DY[d];
    if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;  // no flow across the border
    if (lb_sends(v, u[(size_t)ny * w + nx])) sum += LB_T[d];
  }
  return sum;
}

typedef struct {
  const float *u;
  float *un, *scale;
  int w, h;
  double *partial;
} lb_ctx;

static void lb_scale_rows(const lb_ctx *c, int y0, int y1) {
  for (int y = y0; y < y1; y++) {
    for (int x = 0; x < c->w; x++) {
      const size_t i = (size_t)y * c->w + x;
      const float v = c->u[i];
      const float sum = lb_weight_sum(c->u, c->w, c->h, x, y, v);
      const float mass = v > 255.0f ? v - 255.0f : v;  // surplus is what flows away from an over-full pixel
      c->scale[i] = sum > 0 ? mass / sum : 0.0f;
    }
  }
}

static void lb_gather_rows(const lb_ctx *c, int y0, int y1, double *diff) {
  double acc = 0;
  for (int y = y0; y < y1; y++) {
    for (int x = 0; x < c->w; x++) {
      const size_t i = (size_t)y * c->w + x;
      const float v = c->u[i];
      const float own_sum = lb_weight_sum(c->u, c->w, c->h, x, y, v);
      float next;
      if (v > 255.0f) next = own_sum > 0 ? 255.0f : v;
      else if (v < LB_NU) next = own_sum > 0 ? 0.0f : v;
      else next = c->scale[i] * LB_T[0];
      // Particles arriving from the eight neighbours.
      for (int d = 1; d < 9; d++) {
        const int sx = x - LB_DX[d], sy = y - LB_DY[d];  // the source sits at x - e_d
        if (sx < 0 || sx >= c->w || sy < 0 || sy >= c->h) continue;
        const size_t s = (size_t)sy * c->w + sx;
        if (lb_sends(c->u[s], v)) next += c->scale[s] * LB_T[d];
      }
      c->un[i] = next;
      const double dv = (double)next - v;
      acc += dv * dv;
    }
  }
  *diff = acc;
}

static void lb_run_phase(const lb_ctx *c, int phase) {
  const int bands = c->h < 64 ? (c->h > 0 ? c->h : 1) : 64;
  dispatch_apply((size_t)bands, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t b) {
    const int y0 = (int)((size_t)c->h * b / bands), y1 = (int)((size_t)c->h * (b + 1) / bands);
    if (phase == 0) lb_scale_rows(c, y0, y1);
    else lb_gather_rows(c, y0, y1, &c->partial[b]);
  });
}

// macOS qsort_r: the context comes first in the comparator.
static int cmp_desc(void *ctx, const void *a, const void *b) {
  const float *u = ctx;
  const float fa = u[*(const size_t *)a], fb = u[*(const size_t *)b];
  return fa < fb ? 1 : (fa > fb ? -1 : 0);
}

// Dither one channel (values 0..255) to two levels. `bits[i]` is 1 for white. Returns 0 on success.
static int lb_binary(float *u, int w, int h, int iterations, float epsilon, uint8_t *bits) {
  const size_t count = (size_t)w * h;
  if (count == 1) { bits[0] = u[0] >= 127.5f; return 0; }
  float *own = malloc(count * sizeof(float)), *scale = malloc(count * sizeof(float));
  double *partial = calloc(64, sizeof(double));
  if (!own || !scale || !partial) { free(own); free(scale); free(partial); return -2; }
  float *un = own;  // u and un swap every iteration; `own` is the buffer allocated here

  for (int it = 0; it < iterations; it++) {
    lb_ctx c = {u, un, scale, w, h, partial};
    lb_run_phase(&c, 0);
    lb_run_phase(&c, 1);
    double diff = 0;
    for (int b = 0; b < 64; b++) { diff += partial[b]; partial[b] = 0; }
    float *swap = u; u = un; un = swap;  // u is now the new state
    if (sqrt(diff) < epsilon) break;
  }

  // Pixels that have not fully settled get a grey-value-preserving threshold: as many extra whites
  // as the remaining mass allows, given to the brightest ones.
  double mass = 0;
  size_t whites = 0, open = 0;
  for (size_t i = 0; i < count; i++) {
    mass += u[i];
    if (u[i] >= 254.5f) whites++;
    else if (u[i] > 0.5f) open++;
  }
  size_t want = (size_t)llround(mass / 255.0);
  size_t *idx = open ? malloc(open * sizeof(size_t)) : NULL;
  size_t m = 0;
  for (size_t i = 0; i < count; i++) {
    bits[i] = u[i] >= 254.5f;
    if (u[i] < 254.5f && u[i] > 0.5f && idx) idx[m++] = i;
  }
  if (idx && want > whites) {
    qsort_r(idx, m, sizeof(size_t), u, cmp_desc);
    size_t extra = want - whites;
    if (extra > m) extra = m;
    for (size_t k = 0; k < extra; k++) bits[idx[k]] = 1;
  }
  free(idx);
  free(own);  // never the caller's buffer, whichever of the two `u` ended up pointing at
  free(scale);
  free(partial);
  return 0;
}

static int lb_reduce(const uint8_t *rgba, int w, int h, const pix_palette_options *o, uint8_t *out) {
  const size_t count = (size_t)w * h;
  int levels = (int)floorf(cbrtf((float)o->colors) + 1e-4f);
  if (levels < 2) levels = 2;
  float *field = malloc(count * sizeof(float));
  uint8_t *base = malloc(count), *bits = malloc(count);
  if (!field || !base || !bits) { free(field); free(base); free(bits); return PIX_ERR_MEMORY; }

  for (int ch = 0; ch < 3; ch++) {
    for (size_t i = 0; i < count; i++) {
      // Split the value into a level below it and a 0..255 remainder to dither between two levels.
      const float s = rgba[i * 4 + ch] / 255.0f * (levels - 1);
      int k = (int)floorf(s);
      if (k > levels - 2) k = levels - 2;
      base[i] = (uint8_t)k;
      field[i] = (s - k) * 255.0f;
    }
    if (lb_binary(field, w, h, o->iterations, 0.5f, bits) != 0) {
      free(field); free(base); free(bits);
      return PIX_ERR_MEMORY;
    }
    for (size_t i = 0; i < count; i++) {
      out[i * 4 + ch] = (uint8_t)lroundf((base[i] + bits[i]) * 255.0f / (levels - 1));
    }
  }
  for (size_t i = 0; i < count; i++) out[i * 4 + 3] = rgba[i * 4 + 3];
  free(field); free(base); free(bits);
  return PIX_OK;
}

// ------------------------------------------------------------------ anti-alias

// Gaussian smoothing of the dithered result. Colour is blurred premultiplied by alpha, so the
// colour of transparent pixels never bleeds into visible ones, then converted back. The output is
// full colour: it no longer has a palette.
static void smooth_rgba(uint8_t *img, int w, int h, float sigma) {
  sigma = clamp_f(sigma, 0.3f, 4.0f);
  const int radius = (int)ceilf(sigma * 3.0f);
  float kernel[2 * 13 + 1];
  const int r = radius > 12 ? 12 : radius;
  float sum = 0;
  for (int i = -r; i <= r; i++) { kernel[i + r] = expf(-(float)(i * i) / (2.0f * sigma * sigma)); sum += kernel[i + r]; }
  for (int i = 0; i <= 2 * r; i++) kernel[i] /= sum;
  const float *kern = kernel;  // blocks cannot capture arrays, only pointers

  const size_t count = (size_t)w * h;
  float *tmp = malloc(count * 4 * sizeof(float));  // premultiplied RGB (0..255 scale) and alpha
  if (!tmp) return;
  const dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
  const int bands = h < 64 ? (h > 0 ? h : 1) : 64;

  dispatch_apply((size_t)bands, q, ^(size_t b) {  // horizontal pass
    const int y0 = (int)((size_t)h * b / bands), y1 = (int)((size_t)h * (b + 1) / bands);
    for (int y = y0; y < y1; y++) {
      for (int x = 0; x < w; x++) {
        float acc[4] = {0, 0, 0, 0};
        for (int k = -r; k <= r; k++) {
          int sx = x + k;
          sx = sx < 0 ? 0 : (sx >= w ? w - 1 : sx);
          const uint8_t *px = &img[((size_t)y * w + sx) * 4];
          const float a = px[3] / 255.0f, wt = kern[k + r];
          acc[0] += wt * px[0] * a; acc[1] += wt * px[1] * a; acc[2] += wt * px[2] * a; acc[3] += wt * px[3];
        }
        memcpy(&tmp[((size_t)y * w + x) * 4], acc, sizeof(acc));
      }
    }
  });

  dispatch_apply((size_t)bands, q, ^(size_t b) {  // vertical pass, back to straight alpha
    const int y0 = (int)((size_t)h * b / bands), y1 = (int)((size_t)h * (b + 1) / bands);
    for (int y = y0; y < y1; y++) {
      for (int x = 0; x < w; x++) {
        float acc[4] = {0, 0, 0, 0};
        for (int k = -r; k <= r; k++) {
          int sy = y + k;
          sy = sy < 0 ? 0 : (sy >= h ? h - 1 : sy);
          const float *t = &tmp[((size_t)sy * w + x) * 4];
          const float wt = kern[k + r];
          acc[0] += wt * t[0]; acc[1] += wt * t[1]; acc[2] += wt * t[2]; acc[3] += wt * t[3];
        }
        uint8_t *out = &img[((size_t)y * w + x) * 4];
        const float a = acc[3] / 255.0f;  // coverage 0..1
        if (a > 1e-4f) {
          out[0] = (uint8_t)lroundf(clamp_f(acc[0] / a, 0, 255));
          out[1] = (uint8_t)lroundf(clamp_f(acc[1] / a, 0, 255));
          out[2] = (uint8_t)lroundf(clamp_f(acc[2] / a, 0, 255));
        }
        out[3] = (uint8_t)lroundf(clamp_f(acc[3], 0, 255));
      }
    }
  });
  free(tmp);
}

int pix_count_colors(const uint8_t *rgba, int width, int height) {
  if (!rgba || width <= 0 || height <= 0) return 0;
  uint8_t *seen = calloc(1u << 21, 1);  // one bit per RGB value
  if (!seen) return -1;
  int count = 0;
  const size_t n = (size_t)width * height;
  for (size_t i = 0; i < n; i++) {
    if (rgba[i * 4 + 3] == 0) continue;
    const uint32_t key = ((uint32_t)rgba[i * 4] << 16) | ((uint32_t)rgba[i * 4 + 1] << 8) | rgba[i * 4 + 2];
    const uint8_t bit = (uint8_t)(1u << (key & 7));
    if (!(seen[key >> 3] & bit)) { seen[key >> 3] |= bit; count++; }
  }
  free(seen);
  return count;
}

// ------------------------------------------------------------------ entry point

int pix_palette_reduce(const uint8_t *rgba, int width, int height, const pix_palette_options *options,
                       uint8_t *out_rgba) {
  if (!rgba || !out_rgba || !options || width <= 0 || height <= 0) return PIX_ERR_ARGS;
  pix_palette_options o = *options;
  o.colors = clamp_int(o.colors, 2, 256);
  o.amount = clamp_f(o.amount, 0.0f, 1.0f);
  o.dot_size = o.dot_size < 3 ? 3 : o.dot_size;
  o.iterations = clamp_int(o.iterations, 1, 1000);

  if (o.mode == PIX_DITHER_LATTICE_BOLTZMANN) {
    const int lb = lb_reduce(rgba, width, height, &o, out_rgba);
    if (lb == PIX_OK && o.anti_alias) smooth_rgba(out_rgba, width, height, o.smooth_radius);
    return lb;
  }

  const size_t count = (size_t)width * height;
  int rc = PIX_ERR_CODEC;
  liq_attr *attr = liq_attr_create();
  liq_image *image = NULL;
  liq_result *result = NULL;
  pal_t pal = {0};
  if (!attr) return PIX_ERR_MEMORY;

  if (liq_set_max_colors(attr, o.colors) != LIQ_OK) goto done;
  image = liq_image_create_rgba(attr, rgba, width, height, 0);
  if (!image) goto done;
  if (liq_image_quantize(image, attr, &result) != LIQ_OK) goto done;

  if (o.mode == PIX_DITHER_NONE || o.mode == PIX_DITHER_FLOYD_STEINBERG) {
    liq_set_dithering_level(result, o.mode == PIX_DITHER_NONE ? 0.0f : o.amount);
    uint8_t *indices = malloc(count);
    if (!indices) { rc = PIX_ERR_MEMORY; goto done; }
    if (liq_write_remapped_image(result, image, indices, count) == LIQ_OK) {
      const liq_palette *palette = liq_get_palette(result);
      for (size_t i = 0; i < count; i++) {
        const liq_color c = palette->entries[indices[i]];
        put_color(out_rgba, i, (pix_color){c.r, c.g, c.b, c.a});
      }
      rc = PIX_OK;
    }
    free(indices);
    goto done;
  }

  if (!pal_init(&pal, liq_get_palette(result))) { rc = PIX_ERR_MEMORY; goto done; }
  switch (o.mode) {
    case PIX_DITHER_STUCKI:
      diffuse(rgba, width, height, &pal, STUCKI, (int)(sizeof(STUCKI) / sizeof(STUCKI[0])), o.amount, out_rgba);
      break;
    case PIX_DITHER_ATKINSON:
      diffuse(rgba, width, height, &pal, ATKINSON, (int)(sizeof(ATKINSON) / sizeof(ATKINSON[0])), o.amount, out_rgba);
      break;
    case PIX_DITHER_BAYER2:
    case PIX_DITHER_BAYER4:
    case PIX_DITHER_BAYER8:
    case PIX_DITHER_RANDOM:
    case PIX_DITHER_HALFTONE: {
      if (!pal_enable_partners(&pal)) { rc = PIX_ERR_MEMORY; goto done; }
      threshold_t t = {o.mode, (float)o.dot_size, o.angle};
      ordered(rgba, width, height, &pal, &t, o.amount, out_rgba);
      break;
    }
    default:
      rc = PIX_ERR_ARGS;
      goto done;
  }
  rc = PIX_OK;

done:
  pal_free(&pal);
  if (result) liq_result_destroy(result);
  if (image) liq_image_destroy(image);
  liq_attr_destroy(attr);
  if (rc == PIX_OK && o.anti_alias) smooth_rgba(out_rgba, width, height, o.smooth_radius);
  return rc;
}
