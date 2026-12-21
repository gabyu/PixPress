// WebP v2 (libwebp2, experimental) for PixCodecs. C++ because libwebp2's API is C++20.
// Mirrors Squoosh's codecs/wp2/enc/wp2_enc.cpp.

#include "pixcodecs.h"

#include <cstdlib>
#include <cstring>
#include <thread>

#include <wp2/decode.h>
#include <wp2/encode.h>

extern "C" void pix_wp2_default_options(pix_wp2_options *o) {
  // Squoosh defaults (src/features/encoders/wp2/shared/meta.ts).
  o->quality = 75;
  o->alpha_quality = 75;
  o->effort = 5;
  o->pass = 1;
  o->uv_mode = 3;    // UVModeAuto
  o->sns = 50;
  o->csp_type = 0;   // kYCoCg
  o->error_diffusion = 0;
  o->use_random_matrix = false;
}

extern "C" int pix_wp2_encode(const uint8_t *rgba, int width, int height,
                              const pix_wp2_options *o, pix_buffer *out) {
  if (!rgba || !out || !o || width <= 0 || height <= 0) return PIX_ERR_ARGS;

  WP2::EncoderConfig config;
  config.quality = o->quality;
  config.alpha_quality = o->alpha_quality;
  config.effort = o->effort;
  config.pass = o->pass;
  config.uv_mode = static_cast<WP2::EncoderConfig::UVMode>(o->uv_mode);
  config.csp_type = static_cast<WP2::Csp>(o->csp_type);
  config.sns = o->sns;
  config.error_diffusion = o->error_diffusion;
  config.use_random_matrix = o->use_random_matrix;
  // thread_level is the number of *extra* threads.
  const unsigned cores = std::thread::hardware_concurrency();
  config.thread_level = cores > 1 ? static_cast<int>(cores) - 1 : 0;
  if (!config.IsValid()) return PIX_ERR_ARGS;

  WP2::ArgbBuffer src(WP2_RGBA_32);
  if (src.Import(WP2_RGBA_32, static_cast<uint32_t>(width), static_cast<uint32_t>(height), rgba,
                 static_cast<uint32_t>(width) * 4) != WP2_STATUS_OK) {
    return PIX_ERR_MEMORY;
  }
  WP2::MemoryWriter writer;
  if (WP2::Encode(src, &writer, config) != WP2_STATUS_OK) return PIX_ERR_CODEC;

  out->data = static_cast<uint8_t *>(malloc(writer.size_ ? writer.size_ : 1));
  if (!out->data) return PIX_ERR_MEMORY;
  memcpy(out->data, writer.mem_, writer.size_);
  out->size = writer.size_;
  return PIX_OK;
}

extern "C" int pix_wp2_decode(const uint8_t *data, size_t size, pix_image *out) {
  if (!data || !size || !out) return PIX_ERR_ARGS;
  WP2::ArgbBuffer buffer(WP2_RGBA_32);
  if (WP2::Decode(data, size, &buffer) != WP2_STATUS_OK) return PIX_ERR_CODEC;
  const uint32_t w = buffer.width(), h = buffer.height();
  const size_t stride = static_cast<size_t>(w) * 4;
  uint8_t *pixels = static_cast<uint8_t *>(malloc(stride * h));
  if (!pixels) return PIX_ERR_MEMORY;
  for (uint32_t y = 0; y < h; y++) memcpy(pixels + y * stride, buffer.GetRow8(y), stride);
  out->rgba = pixels;
  out->width = static_cast<int>(w);
  out->height = static_cast<int>(h);
  return PIX_OK;
}
