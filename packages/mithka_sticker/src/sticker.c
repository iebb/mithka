// Stateless across files. One bounded pair of software decoders per worker.
#include <stdint.h>
#include <stdlib.h>
#include "vpx/vp8dx.h"
#include "vpx/vpx_decoder.h"

#ifdef _WIN32
#define API __declspec(dllexport)
#else
#define API __attribute__((visibility("default"), used))
#endif

typedef struct {
  vpx_codec_ctx_t color, alpha;
  int width, height;
} Decoder;

API Decoder *sticker_open(int vp9, int w, int h) {
  if (w <= 0 || h <= 0 || w > 1024 || h > 1024) return NULL;
  Decoder *d = calloc(1, sizeof(*d));
  if (!d) return NULL;
  d->width = w;
  d->height = h;
  vpx_codec_iface_t *codec = vp9 ? vpx_codec_vp9_dx() : vpx_codec_vp8_dx();
  if (vpx_codec_dec_init(&d->color, codec, NULL, 0) != VPX_CODEC_OK) {
    free(d);
    return NULL;
  }
  if (vpx_codec_dec_init(&d->alpha, codec, NULL, 0) != VPX_CODEC_OK) {
    vpx_codec_destroy(&d->color);
    free(d);
    return NULL;
  }
  return d;
}

API void sticker_close(Decoder *d) {
  if (!d) return;
  vpx_codec_destroy(&d->color);
  vpx_codec_destroy(&d->alpha);
  free(d);
}

static vpx_image_t *decode(vpx_codec_ctx_t *ctx, const uint8_t *p, int n,
                           const Decoder *d) {
  if (!p || n <= 0 || n > 2097152 ||
      vpx_codec_decode(ctx, p, (unsigned)n, NULL, 0) != VPX_CODEC_OK) return NULL;
  vpx_codec_iter_t it = NULL;
  vpx_image_t *im = vpx_codec_get_frame(ctx, &it);
  if (!im || im->fmt != VPX_IMG_FMT_I420 || im->bit_depth != 8 ||
      im->d_w != (unsigned)d->width || im->d_h != (unsigned)d->height) return NULL;
  return im;
}

static uint8_t clip(int value) {
  return value < 0 ? 0 : value > 255 ? 255 : (uint8_t)value;
}

// Export straight RGBA. Flutter raw images require premultiplied channels.
API int sticker_decode(Decoder *d, const uint8_t *block, int size,
                       const uint8_t *extra, int alpha_size, uint8_t *out, int capacity, int premultiply) {
  if (!d || !out || capacity < d->width * d->height * 4) return 0;
  vpx_image_t *im = decode(&d->color, block, size, d);
  vpx_image_t *mask = alpha_size ? decode(&d->alpha, extra, alpha_size, d) : NULL;
  if (!im || (alpha_size && !mask)) return 0;
  const int full = im->range == VPX_CR_FULL_RANGE;
  const int hd = im->cs == VPX_CS_BT_709;
  for (int y = 0; y < d->height; ++y) {
    const uint8_t *luma = im->planes[0] + y * im->stride[0];
    const uint8_t *u = im->planes[1] + (y / 2) * im->stride[1];
    const uint8_t *v = im->planes[2] + (y / 2) * im->stride[2];
    const uint8_t *alpha = mask ? mask->planes[0] + y * mask->stride[0] : NULL;
    for (int x = 0; x < d->width; ++x) {
      int l = (full ? luma[x] * 256 : (luma[x] - 16) * 298) + 128;
      int b = u[x/2] - 128, r = v[x/2] - 128;
      *out++ = clip((l + (full ? (hd ? 403 : 359) : (hd ? 459 : 409)) * r) >> 8);
      *out++ = clip((l - (full ? (hd ? 48 : 88) : (hd ? 55 : 100)) * b
                       - (full ? (hd ? 120 : 183) : (hd ? 136 : 208)) * r) >> 8);
      *out++ = clip((l + (full ? (hd ? 475 : 454) : (hd ? 541 : 516)) * b) >> 8);
      const int a = alpha ? alpha[x] : 255;
      if (premultiply && a < 255) {
        for (int k = -3; k < 0; k++) out[k] = (uint8_t)((out[k] * a + 127) / 255);
      }
      *out++ = (uint8_t)a;
    }
  }
  return 1;
}
