// uwraw: develops a camera's RAW file with the LibRaw library into a
// picture the app reads (spec §10.183). One small program beside ffmpeg
// in the downloads, run by the app as a tool; nothing but LibRaw's own
// calls, in the order its dcraw_emu sample makes them.
//
//   uwraw [--half] [--gains R G B] INPUT OUTPUT.bmp
//
// --half        half the size (a quarter of the pixels), much faster: for
//               the small picture the app's white balance is found on.
// --gains R G B the camera's white balance times these, each colour's own
//               (green 1 leaves green as the camera had it): the app's
//               balance, set on the RAW data. Without it, the camera's.
//
// The picture is sRGB, 8 bits a channel, upright, cut to the frame the
// camera's own JPEG has, written as an uncompressed 24-bit BMP. The exit
// code is 0 when the picture was written; else a line on stderr says
// what failed.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "libraw/libraw.h"

static int fail(const char *what, int code) {
  std::fprintf(stderr, "uwraw: %s: %s\n", what, libraw_strerror(code));
  return 1;
}

static void le32(unsigned char *at, unsigned value) {
  at[0] = value & 0xff;
  at[1] = (value >> 8) & 0xff;
  at[2] = (value >> 16) & 0xff;
  at[3] = (value >> 24) & 0xff;
}

// On Windows the names come as UTF-16 (wmain), so that a file in a
// folder with letters outside the system's code page is read; elsewhere
// they are the bytes the system gave.
#ifdef _WIN32
typedef wchar_t pathchar;
static bool is(const pathchar *arg, const char *word) {
  size_t i = 0;
  for (; word[i]; i++) {
    if (arg[i] != static_cast<wchar_t>(word[i])) return false;
  }
  return arg[i] == 0;
}
static double number(const pathchar *arg) { return _wtof(arg); }
static std::FILE *create(const pathchar *path) { return _wfopen(path, L"wb"); }
static void discard(const pathchar *path) { _wremove(path); }
int wmain(int argc, wchar_t **argv) {
#else
typedef char pathchar;
static bool is(const pathchar *arg, const char *word) {
  return !std::strcmp(arg, word);
}
static double number(const pathchar *arg) { return std::atof(arg); }
static std::FILE *create(const pathchar *path) { return std::fopen(path, "wb"); }
static void discard(const pathchar *path) { std::remove(path); }
int main(int argc, char **argv) {
#endif
  bool half = false;
  bool own = false;
  float gains[3] = {1, 1, 1};
  const pathchar *input = nullptr;
  const pathchar *output = nullptr;
  for (int i = 1; i < argc; i++) {
    if (is(argv[i], "--half")) {
      half = true;
    } else if (is(argv[i], "--gains") && i + 3 < argc) {
      own = true;
      for (int c = 0; c < 3; c++) {
        gains[c] = static_cast<float>(number(argv[++i]));
        if (!(gains[c] > 0)) {
          std::fprintf(stderr, "uwraw: a gain must be above 0\n");
          return 2;
        }
      }
    } else if (!input) {
      input = argv[i];
    } else if (!output) {
      output = argv[i];
    } else {
      input = nullptr;
      break;
    }
  }
  if (!input || !output) {
    std::fprintf(stderr,
                 "usage: uwraw [--half] [--gains R G B] INPUT OUTPUT.bmp\n");
    return 2;
  }

  LibRaw raw;
  int code = raw.open_file(input);
  if (code != LIBRAW_SUCCESS) {
    return fail("the file cannot be read", code);
  }
  code = raw.unpack();
  if (code != LIBRAW_SUCCESS) {
    return fail("the RAW data cannot be unpacked", code);
  }

  libraw_output_params_t &params = raw.imgdata.params;
  params.output_color = 1;  // sRGB
  params.output_bps = 8;
  params.half_size = half ? 1 : 0;
  // LibRaw takes the camera's balance before multipliers given to it,
  // so the two are not asked for together.
  params.use_camera_wb = own ? 0 : 1;
  if (own) {
    // The camera's own multipliers, each times the gain asked for. A
    // camera that wrote none leaves LibRaw's daylight ones in force.
    const float *cam = raw.imgdata.color.cam_mul;
    if (cam[0] > 0 && cam[1] > 0 && cam[2] > 0) {
      const float green2 = cam[3] > 0 ? cam[3] : cam[1];
      params.user_mul[0] = cam[0] * gains[0];
      params.user_mul[1] = cam[1] * gains[1];
      params.user_mul[2] = cam[2] * gains[2];
      params.user_mul[3] = green2 * gains[1];
    } else {
      const float *pre = raw.imgdata.color.pre_mul;
      const float green2 = pre[3] > 0 ? pre[3] : pre[1];
      params.user_mul[0] = pre[0] * gains[0];
      params.user_mul[1] = pre[1] * gains[1];
      params.user_mul[2] = pre[2] * gains[2];
      params.user_mul[3] = green2 * gains[1];
    }
  }
  // The frame the camera's own picture has, where the file says it.
  const libraw_raw_inset_crop_t &crop = raw.imgdata.sizes.raw_inset_crops[0];
  if (crop.cwidth > 0 && crop.cheight > 0 &&
      crop.cleft + crop.cwidth <= raw.imgdata.sizes.raw_width &&
      crop.ctop + crop.cheight <= raw.imgdata.sizes.raw_height) {
    params.cropbox[0] = crop.cleft;
    params.cropbox[1] = crop.ctop;
    params.cropbox[2] = crop.cwidth;
    params.cropbox[3] = crop.cheight;
  }

  code = raw.dcraw_process();
  if (code != LIBRAW_SUCCESS) {
    return fail("the picture cannot be developed", code);
  }
  libraw_processed_image_t *image = raw.dcraw_make_mem_image(&code);
  if (!image) {
    return fail("the picture cannot be made", code);
  }
  if (image->type != LIBRAW_IMAGE_BITMAP || image->colors != 3 ||
      image->bits != 8) {
    std::fprintf(stderr, "uwraw: a picture of a kind not written\n");
    LibRaw::dcraw_clear_mem(image);
    return 1;
  }

  const unsigned width = image->width;
  const unsigned height = image->height;
  const unsigned stride = (width * 3 + 3) & ~3u;
  unsigned char header[54] = {'B', 'M'};
  le32(header + 2, 54 + stride * height);
  le32(header + 10, 54);
  le32(header + 14, 40);
  le32(header + 18, width);
  le32(header + 22, height);
  header[26] = 1;
  header[28] = 24;
  le32(header + 34, stride * height);
  le32(header + 38, 2835);
  le32(header + 42, 2835);

  std::FILE *out = create(output);
  if (!out) {
    std::fprintf(stderr, "uwraw: the picture's file cannot be made\n");
    LibRaw::dcraw_clear_mem(image);
    return 1;
  }
  bool ok = std::fwrite(header, 1, 54, out) == 54;
  std::vector<unsigned char> row(stride, 0);
  // A BMP's rows go from the bottom up, each pixel blue, green, red.
  for (unsigned y = height; ok && y-- > 0;) {
    const unsigned char *from = image->data + static_cast<size_t>(y) * width * 3;
    for (unsigned x = 0; x < width; x++) {
      row[x * 3] = from[x * 3 + 2];
      row[x * 3 + 1] = from[x * 3 + 1];
      row[x * 3 + 2] = from[x * 3];
    }
    ok = std::fwrite(row.data(), 1, stride, out) == stride;
  }
  ok = std::fclose(out) == 0 && ok;
  LibRaw::dcraw_clear_mem(image);
  if (!ok) {
    std::fprintf(stderr, "uwraw: the picture was not written whole\n");
    discard(output);
    return 1;
  }
  return 0;
}
