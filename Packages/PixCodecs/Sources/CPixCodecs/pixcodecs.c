// PixCodecs C shim. See include/pixcodecs.h for the contract.
// Encoder settings follow Squoosh's encoders (GoogleChromeLabs/squoosh, Apache-2.0).

#include "pixcodecs.h"

#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <jpeglib.h>
#include <webp/decode.h>
#include <webp/encode.h>
#include <avif/avif.h>
#include <jxl/decode.h>
#include <jxl/encode.h>
#include <jxl/thread_parallel_runner.h>
#include <libimagequant.h>

#define QOI_IMPLEMENTATION
#define QOI_NO_STDIO
#include "qoi.h"

// ------------------------------------------------------------------ helpers

void pix_buffer_free(pix_buffer *buffer) {
  if (!buffer) return;
  free(buffer->data);
  buffer->data = NULL;
  buffer->size = 0;
}

void pix_image_free(pix_image *image) {
  if (!image) return;
  free(image->rgba);
  image->rgba = NULL;
  image->width = image->height = 0;
}

static int set_buffer_copy(pix_buffer *out, const void *bytes, size_t size) {
  out->data = malloc(size ? size : 1);
  if (!out->data) return PIX_ERR_MEMORY;
  memcpy(out->data, bytes, size);
  out->size = size;
  return PIX_OK;
}

static int valid_rgba_args(const uint8_t *rgba, int width, int height, const void *out) {
  return rgba && out && width > 0 && height > 0 && width <= 65535 && height <= 65535;
}

static int cpu_count(void) {
  long n = sysconf(_SC_NPROCESSORS_ONLN);
  return n > 0 ? (int)n : 1;
}

// ------------------------------------------------------------------ MozJPEG

struct pix_jpeg_error {
  struct jpeg_error_mgr base;
  jmp_buf jump;
};

static void pix_jpeg_error_exit(j_common_ptr cinfo) {
  struct pix_jpeg_error *err = (struct pix_jpeg_error *)cinfo->err;
  longjmp(err->jump, 1);
}

static void pix_jpeg_silence(j_common_ptr cinfo) { (void)cinfo; }

void pix_mozjpeg_default_options(pix_mozjpeg_options *o) {
  // Squoosh defaults (src/features/encoders/mozJPEG/shared/meta.ts).
  o->quality = 75;
  o->baseline = false;
  o->arithmetic = false;
  o->progressive = true;
  o->optimize_coding = true;
  o->smoothing = 0;
  o->color_space = JCS_YCbCr;
  o->quant_table = 3;
  o->trellis_multipass = false;
  o->trellis_opt_zero = false;
  o->trellis_opt_table = false;
  o->trellis_loops = 1;
  o->auto_subsample = true;
  o->chroma_subsample = 2;
  o->separate_chroma_quality = false;
  o->chroma_quality = 75;
}

int pix_mozjpeg_encode(const uint8_t *rgba, int width, int height,
                       const pix_mozjpeg_options *o, pix_buffer *out) {
  if (!valid_rgba_args(rgba, width, height, out) || !o) return PIX_ERR_ARGS;

  struct jpeg_compress_struct cinfo;
  struct pix_jpeg_error jerr;
  unsigned char *mem = NULL;
  unsigned long mem_size = 0;

  cinfo.err = jpeg_std_error(&jerr.base);
  jerr.base.error_exit = pix_jpeg_error_exit;
  jerr.base.output_message = pix_jpeg_silence;
  if (setjmp(jerr.jump)) {
    jpeg_destroy_compress(&cinfo);
    free(mem);
    return PIX_ERR_CODEC;
  }

  jpeg_create_compress(&cinfo);
  jpeg_mem_dest(&cinfo, &mem, &mem_size);

  cinfo.image_width = (JDIMENSION)width;
  cinfo.image_height = (JDIMENSION)height;
  cinfo.input_components = 4;
  cinfo.in_color_space = JCS_EXT_RGBA;

  jpeg_set_defaults(&cinfo);
  jpeg_set_colorspace(&cinfo, (J_COLOR_SPACE)o->color_space);

  if (o->quant_table >= 0) {
    jpeg_c_set_int_param(&cinfo, JINT_BASE_QUANT_TBL_IDX, o->quant_table);
  }
  cinfo.optimize_coding = o->optimize_coding;
  if (o->arithmetic) {
    cinfo.arith_code = TRUE;
    cinfo.optimize_coding = FALSE;
  }
  cinfo.smoothing_factor = o->smoothing;

  jpeg_c_set_bool_param(&cinfo, JBOOLEAN_USE_SCANS_IN_TRELLIS, o->trellis_multipass);
  jpeg_c_set_bool_param(&cinfo, JBOOLEAN_TRELLIS_EOB_OPT, o->trellis_opt_zero);
  jpeg_c_set_bool_param(&cinfo, JBOOLEAN_TRELLIS_Q_OPT, o->trellis_opt_table);
  jpeg_c_set_int_param(&cinfo, JINT_TRELLIS_NUM_LOOPS, o->trellis_loops);

  // Quality. Squoosh uses cjpeg's set_quality_ratings("luma,chroma"); we get the
  // same tables by scaling the chroma table separately and copying it back.
  boolean force_baseline = o->baseline ? TRUE : FALSE;
  if (o->separate_chroma_quality && o->color_space == JCS_YCbCr) {
    UINT16 chroma[DCTSIZE2];
    jpeg_set_quality(&cinfo, o->chroma_quality, force_baseline);
    memcpy(chroma, cinfo.quant_tbl_ptrs[1]->quantval, sizeof(chroma));
    jpeg_set_quality(&cinfo, o->quality, force_baseline);
    memcpy(cinfo.quant_tbl_ptrs[1]->quantval, chroma, sizeof(chroma));
  } else {
    jpeg_set_quality(&cinfo, o->quality, force_baseline);
  }

  if (!o->auto_subsample && o->color_space == JCS_YCbCr) {
    cinfo.comp_info[0].h_samp_factor = o->chroma_subsample;
    cinfo.comp_info[0].v_samp_factor = o->chroma_subsample;
    if (o->chroma_subsample > 2) {
      // Otherwise encoding fails (same workaround as Squoosh).
      jpeg_c_set_int_param(&cinfo, JINT_DC_SCAN_OPT_MODE, 0);
    }
  }

  if (!o->baseline && o->progressive) {
    jpeg_simple_progression(&cinfo);
  } else {
    cinfo.num_scans = 0;
    cinfo.scan_info = NULL;
  }

  jpeg_start_compress(&cinfo, TRUE);
  const size_t stride = (size_t)width * 4;
  while (cinfo.next_scanline < cinfo.image_height) {
    JSAMPROW row = (JSAMPROW)(rgba + (size_t)cinfo.next_scanline * stride);
    jpeg_write_scanlines(&cinfo, &row, 1);
  }
  jpeg_finish_compress(&cinfo);
  jpeg_destroy_compress(&cinfo);

  int rc = set_buffer_copy(out, mem, mem_size);
  free(mem);
  return rc;
}

int pix_jpeg_decode(const uint8_t *data, size_t size, pix_image *out) {
  if (!data || !size || !out) return PIX_ERR_ARGS;
  struct jpeg_decompress_struct dinfo;
  struct pix_jpeg_error jerr;
  uint8_t *pixels = NULL;

  dinfo.err = jpeg_std_error(&jerr.base);
  jerr.base.error_exit = pix_jpeg_error_exit;
  jerr.base.output_message = pix_jpeg_silence;
  if (setjmp(jerr.jump)) {
    jpeg_destroy_decompress(&dinfo);
    free(pixels);
    return PIX_ERR_CODEC;
  }

  jpeg_create_decompress(&dinfo);
  jpeg_mem_src(&dinfo, data, (unsigned long)size);
  jpeg_read_header(&dinfo, TRUE);
  dinfo.out_color_space = JCS_EXT_RGBA;
  jpeg_start_decompress(&dinfo);

  const size_t stride = (size_t)dinfo.output_width * 4;
  pixels = malloc(stride * dinfo.output_height);
  if (!pixels) {
    jpeg_destroy_decompress(&dinfo);
    return PIX_ERR_MEMORY;
  }
  while (dinfo.output_scanline < dinfo.output_height) {
    JSAMPROW row = pixels + (size_t)dinfo.output_scanline * stride;
    jpeg_read_scanlines(&dinfo, &row, 1);
  }
  out->width = (int)dinfo.output_width;
  out->height = (int)dinfo.output_height;
  out->rgba = pixels;
  jpeg_finish_decompress(&dinfo);
  jpeg_destroy_decompress(&dinfo);
  return PIX_OK;
}

const char *pix_mozjpeg_version(void) {
#ifdef LIBJPEG_TURBO_VERSION
#define PIX_STR2(x) #x
#define PIX_STR(x) PIX_STR2(x)
  return PIX_STR(LIBJPEG_TURBO_VERSION);
#else
  return "unknown";
#endif
}

// ------------------------------------------------------------------ WebP

void pix_webp_default_options(pix_webp_options *o) {
  // Squoosh defaults (src/features/encoders/webP/shared/meta.ts).
  o->quality = 75;
  o->method = 4;
  o->sns_strength = 50;
  o->filter_strength = 60;
  o->filter_sharpness = 0;
  o->filter_type = 1;
  o->partitions = 0;
  o->segments = 4;
  o->pass = 1;
  o->preprocessing = 0;
  o->autofilter = false;
  o->partition_limit = 0;
  o->alpha_compression = 1;
  o->alpha_filtering = 1;
  o->alpha_quality = 100;
  o->lossless = false;
  o->exact = false;
  o->image_hint = 0;
  o->target_size = 0;
  o->target_psnr = 0;
  o->near_lossless = 100;
  o->use_sharp_yuv = false;
}

int pix_webp_encode(const uint8_t *rgba, int width, int height,
                    const pix_webp_options *o, pix_buffer *out) {
  if (!valid_rgba_args(rgba, width, height, out) || !o) return PIX_ERR_ARGS;
  if (width > WEBP_MAX_DIMENSION || height > WEBP_MAX_DIMENSION) return PIX_ERR_ARGS;

  WebPConfig config;
  if (!WebPConfigInit(&config)) return PIX_ERR_CODEC;
  config.quality = o->quality;
  config.method = o->method;
  config.sns_strength = o->sns_strength;
  config.filter_strength = o->filter_strength;
  config.filter_sharpness = o->filter_sharpness;
  config.filter_type = o->filter_type;
  config.partitions = o->partitions;
  config.segments = o->segments;
  config.pass = o->pass;
  config.preprocessing = o->preprocessing;
  config.autofilter = o->autofilter;
  config.partition_limit = o->partition_limit;
  config.alpha_compression = o->alpha_compression;
  config.alpha_filtering = o->alpha_filtering;
  config.alpha_quality = o->alpha_quality;
  config.lossless = o->lossless;
  config.exact = o->exact;
  config.image_hint = (WebPImageHint)o->image_hint;
  config.target_size = o->target_size;
  config.target_PSNR = o->target_psnr;
  config.near_lossless = o->near_lossless;
  config.use_sharp_yuv = o->use_sharp_yuv;
  config.thread_level = 1;
  if (!WebPValidateConfig(&config)) return PIX_ERR_ARGS;

  WebPPicture pic;
  if (!WebPPictureInit(&pic)) return PIX_ERR_CODEC;
  pic.width = width;
  pic.height = height;
  pic.use_argb = 1;
  if (!WebPPictureImportRGBA(&pic, rgba, width * 4)) {
    WebPPictureFree(&pic);
    return PIX_ERR_MEMORY;
  }

  WebPMemoryWriter writer;
  WebPMemoryWriterInit(&writer);
  pic.writer = WebPMemoryWrite;
  pic.custom_ptr = &writer;
  int ok = WebPEncode(&config, &pic);
  WebPPictureFree(&pic);
  int rc = ok ? set_buffer_copy(out, writer.mem, writer.size) : PIX_ERR_CODEC;
  WebPMemoryWriterClear(&writer);
  return rc;
}

int pix_webp_decode(const uint8_t *data, size_t size, pix_image *out) {
  if (!data || !size || !out) return PIX_ERR_ARGS;
  int w = 0, h = 0;
  uint8_t *pixels = WebPDecodeRGBA(data, size, &w, &h);
  if (!pixels) return PIX_ERR_CODEC;
  pix_buffer copy = {0};
  int rc = set_buffer_copy(&copy, pixels, (size_t)w * h * 4);
  WebPFree(pixels);
  if (rc != PIX_OK) return rc;
  out->rgba = copy.data;
  out->width = w;
  out->height = h;
  return PIX_OK;
}

int pix_webp_version(void) { return WebPGetEncoderVersion(); }

// ------------------------------------------------------------------ AVIF

void pix_avif_default_options(pix_avif_options *o) {
  // Squoosh defaults (src/features/encoders/avif/shared/meta.ts).
  o->quality = 50;
  o->quality_alpha = -1;
  o->denoise_level = 0;
  o->tile_rows_log2 = 0;
  o->tile_cols_log2 = 0;
  o->speed = 6;
  o->subsample = PIX_AVIF_SUBSAMPLE_420;
  o->chroma_delta_q = false;
  o->sharpness = 0;
  o->tune = PIX_AVIF_TUNE_AUTO;
  o->enable_sharp_yuv = false;
  o->lossless = false;
  o->max_threads = 0;
}

static avifPixelFormat avif_format(pix_avif_subsample s) {
  switch (s) {
    case PIX_AVIF_SUBSAMPLE_400: return AVIF_PIXEL_FORMAT_YUV400;
    case PIX_AVIF_SUBSAMPLE_422: return AVIF_PIXEL_FORMAT_YUV422;
    case PIX_AVIF_SUBSAMPLE_444: return AVIF_PIXEL_FORMAT_YUV444;
    case PIX_AVIF_SUBSAMPLE_420:
    default: return AVIF_PIXEL_FORMAT_YUV420;
  }
}

static void avif_set_int_option(avifEncoder *enc, const char *key, int value) {
  char text[16];
  snprintf(text, sizeof(text), "%d", value);
  (void)avifEncoderSetCodecSpecificOption(enc, key, text);
}

int pix_avif_encode(const uint8_t *rgba, int width, int height,
                    const pix_avif_options *o, pix_buffer *out) {
  if (!valid_rgba_args(rgba, width, height, out) || !o) return PIX_ERR_ARGS;

  avifPixelFormat format = o->lossless ? AVIF_PIXEL_FORMAT_YUV444 : avif_format(o->subsample);
  avifImage *image = avifImageCreate((uint32_t)width, (uint32_t)height, 8, format);
  if (!image) return PIX_ERR_MEMORY;
  image->colorPrimaries = AVIF_COLOR_PRIMARIES_BT709;
  image->transferCharacteristics = AVIF_TRANSFER_CHARACTERISTICS_SRGB;
  image->matrixCoefficients = o->lossless ? AVIF_MATRIX_COEFFICIENTS_IDENTITY
                                          : AVIF_MATRIX_COEFFICIENTS_BT601;
  image->yuvRange = AVIF_RANGE_FULL;

  avifRGBImage rgb;
  avifRGBImageSetDefaults(&rgb, image);
  rgb.format = AVIF_RGB_FORMAT_RGBA;
  rgb.depth = 8;
  rgb.pixels = (uint8_t *)rgba;
  rgb.rowBytes = (uint32_t)width * 4;
  if (o->enable_sharp_yuv && !o->lossless) {
    rgb.chromaDownsampling = AVIF_CHROMA_DOWNSAMPLING_SHARP_YUV;
  }
  if (avifImageRGBToYUV(image, &rgb) != AVIF_RESULT_OK) {
    avifImageDestroy(image);
    return PIX_ERR_CODEC;
  }

  avifEncoder *enc = avifEncoderCreate();
  if (!enc) {
    avifImageDestroy(image);
    return PIX_ERR_MEMORY;
  }
  enc->maxThreads = o->max_threads > 0 ? o->max_threads : cpu_count();
  enc->speed = o->speed;
  enc->tileRowsLog2 = o->tile_rows_log2;
  enc->tileColsLog2 = o->tile_cols_log2;
  if (o->lossless) {
    enc->quality = AVIF_QUALITY_LOSSLESS;
    enc->qualityAlpha = AVIF_QUALITY_LOSSLESS;
  } else {
    enc->quality = o->quality;
    enc->qualityAlpha = o->quality_alpha < 0 ? o->quality : o->quality_alpha;
    avif_set_int_option(enc, "sharpness", o->sharpness);
    if (o->denoise_level > 0) avif_set_int_option(enc, "color:denoise-noise-level", o->denoise_level);
    if (o->chroma_delta_q) (void)avifEncoderSetCodecSpecificOption(enc, "color:enable-chroma-deltaq", "1");
    if (o->tune == PIX_AVIF_TUNE_PSNR) (void)avifEncoderSetCodecSpecificOption(enc, "tune", "psnr");
    if (o->tune == PIX_AVIF_TUNE_SSIM) (void)avifEncoderSetCodecSpecificOption(enc, "tune", "ssim");
  }

  avifRWData output = AVIF_DATA_EMPTY;
  avifResult result = avifEncoderWrite(enc, image, &output);
  int rc = result == AVIF_RESULT_OK ? set_buffer_copy(out, output.data, output.size) : PIX_ERR_CODEC;
  avifRWDataFree(&output);
  avifEncoderDestroy(enc);
  avifImageDestroy(image);
  return rc;
}

int pix_avif_decode(const uint8_t *data, size_t size, pix_image *out) {
  if (!data || !size || !out) return PIX_ERR_ARGS;
  avifDecoder *dec = avifDecoderCreate();
  avifImage *image = avifImageCreateEmpty();
  if (!dec || !image) {
    if (dec) avifDecoderDestroy(dec);
    if (image) avifImageDestroy(image);
    return PIX_ERR_MEMORY;
  }
  dec->maxThreads = cpu_count();
  int rc = PIX_ERR_CODEC;
  if (avifDecoderReadMemory(dec, image, data, size) == AVIF_RESULT_OK) {
    avifRGBImage rgb;
    avifRGBImageSetDefaults(&rgb, image);
    rgb.format = AVIF_RGB_FORMAT_RGBA;
    rgb.depth = 8;
    if (avifRGBImageAllocatePixels(&rgb) == AVIF_RESULT_OK) {
      if (avifImageYUVToRGB(image, &rgb) == AVIF_RESULT_OK) {
        const size_t stride = (size_t)rgb.width * 4;
        uint8_t *pixels = malloc(stride * rgb.height);
        if (pixels) {
          for (uint32_t y = 0; y < rgb.height; y++) {
            memcpy(pixels + y * stride, rgb.pixels + (size_t)y * rgb.rowBytes, stride);
          }
          out->rgba = pixels;
          out->width = (int)rgb.width;
          out->height = (int)rgb.height;
          rc = PIX_OK;
        } else {
          rc = PIX_ERR_MEMORY;
        }
      }
      avifRGBImageFreePixels(&rgb);
    }
  }
  avifImageDestroy(image);
  avifDecoderDestroy(dec);
  return rc;
}

const char *pix_avif_version(void) { return avifVersion(); }

// ------------------------------------------------------------------ JPEG XL

void pix_jxl_default_options(pix_jxl_options *o) {
  // Squoosh defaults (src/features/encoders/jxl/shared/meta.ts).
  o->effort = 7;
  o->quality = 75;
  o->progressive = false;
  o->epf = -1;
  o->lossy_palette = false;
  o->decoding_speed_tier = 0;
  o->photon_noise_iso = 0;
  o->lossy_modular = false;
}

int pix_jxl_encode(const uint8_t *rgba, int width, int height,
                   const pix_jxl_options *o, pix_buffer *out) {
  if (!valid_rgba_args(rgba, width, height, out) || !o) return PIX_ERR_ARGS;

  JxlEncoder *enc = JxlEncoderCreate(NULL);
  void *runner = JxlThreadParallelRunnerCreate(NULL, JxlThreadParallelRunnerDefaultNumWorkerThreads());
  if (!enc || !runner) {
    if (enc) JxlEncoderDestroy(enc);
    if (runner) JxlThreadParallelRunnerDestroy(runner);
    return PIX_ERR_MEMORY;
  }
  int rc = PIX_ERR_CODEC;
  uint8_t *buf = NULL;
  const bool lossless = o->quality >= 100 && !o->lossy_palette;

  if (JxlEncoderSetParallelRunner(enc, JxlThreadParallelRunner, runner) != JXL_ENC_SUCCESS) goto done;

  JxlBasicInfo info;
  JxlEncoderInitBasicInfo(&info);
  info.xsize = (uint32_t)width;
  info.ysize = (uint32_t)height;
  info.bits_per_sample = 8;
  info.exponent_bits_per_sample = 0;
  info.num_color_channels = 3;
  info.num_extra_channels = 1;
  info.alpha_bits = 8;
  info.alpha_exponent_bits = 0;
  info.uses_original_profile = lossless ? JXL_TRUE : JXL_FALSE;
  if (JxlEncoderSetBasicInfo(enc, &info) != JXL_ENC_SUCCESS) goto done;

  JxlColorEncoding color;
  JxlColorEncodingSetToSRGB(&color, JXL_FALSE);
  if (JxlEncoderSetColorEncoding(enc, &color) != JXL_ENC_SUCCESS) goto done;

  JxlEncoderFrameSettings *fs = JxlEncoderFrameSettingsCreate(enc, NULL);
  if (!fs) goto done;
  JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_EFFORT, o->effort);
  if (lossless) {
    JxlEncoderSetFrameLossless(fs, JXL_TRUE);
  } else {
    JxlEncoderSetFrameDistance(fs, JxlEncoderDistanceFromQuality(o->quality));
  }
  JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_EPF, o->epf);
  JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_DECODING_SPEED, o->decoding_speed_tier);
  if (o->photon_noise_iso > 0) {
    JxlEncoderFrameSettingsSetFloatOption(fs, JXL_ENC_FRAME_SETTING_PHOTON_NOISE, o->photon_noise_iso);
  }
  if (o->progressive) {
    JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_RESPONSIVE, 1);
    JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_QPROGRESSIVE_AC, 1);
    JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_PROGRESSIVE_DC, 1);
  }
  if (o->lossy_modular || o->lossy_palette) {
    JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_MODULAR, 1);
  }
  if (o->lossy_palette) {
    JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_LOSSY_PALETTE, 1);
    JxlEncoderFrameSettingsSetOption(fs, JXL_ENC_FRAME_SETTING_PALETTE_COLORS, 0);
  }

  JxlPixelFormat format = {4, JXL_TYPE_UINT8, JXL_NATIVE_ENDIAN, 0};
  if (JxlEncoderAddImageFrame(fs, &format, rgba, (size_t)width * height * 4) != JXL_ENC_SUCCESS) goto done;
  JxlEncoderCloseInput(enc);

  size_t capacity = 64 * 1024, used = 0;
  buf = malloc(capacity);
  if (!buf) { rc = PIX_ERR_MEMORY; goto done; }
  for (;;) {
    uint8_t *next = buf + used;
    size_t avail = capacity - used;
    JxlEncoderStatus status = JxlEncoderProcessOutput(enc, &next, &avail);
    used = (size_t)(next - buf);
    if (status == JXL_ENC_SUCCESS) break;
    if (status != JXL_ENC_NEED_MORE_OUTPUT) goto done;
    capacity *= 2;
    uint8_t *grown = realloc(buf, capacity);
    if (!grown) { rc = PIX_ERR_MEMORY; goto done; }
    buf = grown;
  }
  out->data = buf;
  out->size = used;
  buf = NULL;
  rc = PIX_OK;

done:
  free(buf);
  JxlEncoderDestroy(enc);
  JxlThreadParallelRunnerDestroy(runner);
  return rc;
}

int pix_jxl_decode(const uint8_t *data, size_t size, pix_image *out) {
  if (!data || !size || !out) return PIX_ERR_ARGS;
  JxlDecoder *dec = JxlDecoderCreate(NULL);
  void *runner = JxlThreadParallelRunnerCreate(NULL, JxlThreadParallelRunnerDefaultNumWorkerThreads());
  if (!dec || !runner) {
    if (dec) JxlDecoderDestroy(dec);
    if (runner) JxlThreadParallelRunnerDestroy(runner);
    return PIX_ERR_MEMORY;
  }
  int rc = PIX_ERR_CODEC;
  uint8_t *pixels = NULL;
  JxlBasicInfo info = {0};
  JxlPixelFormat format = {4, JXL_TYPE_UINT8, JXL_NATIVE_ENDIAN, 0};

  if (JxlDecoderSetParallelRunner(dec, JxlThreadParallelRunner, runner) != JXL_DEC_SUCCESS) goto done;
  if (JxlDecoderSubscribeEvents(dec, JXL_DEC_BASIC_INFO | JXL_DEC_FULL_IMAGE) != JXL_DEC_SUCCESS) goto done;
  if (JxlDecoderSetInput(dec, data, size) != JXL_DEC_SUCCESS) goto done;
  JxlDecoderCloseInput(dec);

  for (;;) {
    JxlDecoderStatus status = JxlDecoderProcessInput(dec);
    if (status == JXL_DEC_BASIC_INFO) {
      if (JxlDecoderGetBasicInfo(dec, &info) != JXL_DEC_SUCCESS) goto done;
    } else if (status == JXL_DEC_NEED_IMAGE_OUT_BUFFER) {
      size_t needed = 0;
      if (JxlDecoderImageOutBufferSize(dec, &format, &needed) != JXL_DEC_SUCCESS) goto done;
      free(pixels);
      pixels = malloc(needed);
      if (!pixels) { rc = PIX_ERR_MEMORY; goto done; }
      if (JxlDecoderSetImageOutBuffer(dec, &format, pixels, needed) != JXL_DEC_SUCCESS) goto done;
    } else if (status == JXL_DEC_FULL_IMAGE) {
      continue;  // first frame decoded; keep going until SUCCESS
    } else if (status == JXL_DEC_SUCCESS) {
      break;
    } else {
      goto done;
    }
  }
  if (!pixels) goto done;
  out->rgba = pixels;
  out->width = (int)info.xsize;
  out->height = (int)info.ysize;
  pixels = NULL;
  rc = PIX_OK;

done:
  free(pixels);
  JxlDecoderDestroy(dec);
  JxlThreadParallelRunnerDestroy(runner);
  return rc;
}

uint32_t pix_jxl_version(void) { return JxlEncoderVersion(); }

// ------------------------------------------------------------------ OxiPNG

int pix_oxipng_encode(const uint8_t *rgba, int width, int height, int level,
                      bool interlace, pix_buffer *out) {
  if (!valid_rgba_args(rgba, width, height, out)) return PIX_ERR_ARGS;
  uint8_t *data = NULL;
  size_t size = 0;
  int rc = pix_oxipng_encode_rgba(rgba, (uint32_t)width, (uint32_t)height,
                                  (uint8_t)(level < 0 ? 0 : level), interlace, &data, &size);
  if (rc != 0) return PIX_ERR_CODEC;
  out->data = data;  // allocated with malloc by the Rust side
  out->size = size;
  return PIX_OK;
}

// ------------------------------------------------------------------ QOI

int pix_qoi_encode(const uint8_t *rgba, int width, int height, pix_buffer *out) {
  if (!valid_rgba_args(rgba, width, height, out)) return PIX_ERR_ARGS;
  qoi_desc desc = {(unsigned int)width, (unsigned int)height, 4, QOI_SRGB};
  int len = 0;
  void *data = qoi_encode(rgba, &desc, &len);
  if (!data) return PIX_ERR_CODEC;
  out->data = data;  // QOI_MALLOC defaults to malloc
  out->size = (size_t)len;
  return PIX_OK;
}

int pix_qoi_decode(const uint8_t *data, size_t size, pix_image *out) {
  if (!data || !size || !out || size > 0x7fffffff) return PIX_ERR_ARGS;
  qoi_desc desc;
  void *pixels = qoi_decode(data, (int)size, &desc, 4);
  if (!pixels) return PIX_ERR_CODEC;
  out->rgba = pixels;
  out->width = (int)desc.width;
  out->height = (int)desc.height;
  return PIX_OK;
}

// ------------------------------------------------------------------ libimagequant

int pix_imagequant_reduce(const uint8_t *rgba, int width, int height, int colors,
                          float dither, uint8_t *out_rgba) {
  if (!valid_rgba_args(rgba, width, height, out_rgba)) return PIX_ERR_ARGS;
  if (colors < 2) colors = 2;
  if (colors > 256) colors = 256;

  const size_t count = (size_t)width * height;
  int rc = PIX_ERR_CODEC;
  liq_attr *attr = liq_attr_create();
  liq_image *image = NULL;
  liq_result *result = NULL;
  uint8_t *indices = NULL;
  if (!attr) return PIX_ERR_MEMORY;

  if (liq_set_max_colors(attr, colors) != LIQ_OK) goto done;
  image = liq_image_create_rgba(attr, rgba, width, height, 0);
  if (!image) goto done;
  if (liq_image_quantize(image, attr, &result) != LIQ_OK) goto done;
  liq_set_dithering_level(result, dither < 0 ? 0 : (dither > 1 ? 1 : dither));

  indices = malloc(count);
  if (!indices) { rc = PIX_ERR_MEMORY; goto done; }
  if (liq_write_remapped_image(result, image, indices, count) != LIQ_OK) goto done;

  const liq_palette *palette = liq_get_palette(result);
  for (size_t i = 0; i < count; i++) {
    liq_color c = palette->entries[indices[i]];
    out_rgba[i * 4 + 0] = c.r;
    out_rgba[i * 4 + 1] = c.g;
    out_rgba[i * 4 + 2] = c.b;
    out_rgba[i * 4 + 3] = c.a;
  }
  rc = PIX_OK;

done:
  free(indices);
  if (result) liq_result_destroy(result);
  if (image) liq_image_destroy(image);
  liq_attr_destroy(attr);
  return rc;
}

const char *pix_imagequant_version(void) { return LIQ_VERSION_STRING; }
