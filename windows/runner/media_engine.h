// The app's media engine on Windows (roadmap v0.2.0 C1,
// docs/design/windows-remove-ffmpeg.md): a video probed, a frame taken
// out of it, and a video written with the app's colour LUTs (each from
// its time on, fading into the next) and its overlay pictures, by
// Windows' own Media Foundation and Direct3D 11. The frames stay on the
// graphics card from the decoder to the encoder.
//
// Nothing of Flutter in here: media_engine_channel.cpp puts it on the
// channel `uwmedia/media_engine` (lib/engine/mobile_engine.dart), and
// A command-line program of the development tree (spike/windows_native,
// not in a release) runs it without the app.
#ifndef RUNNER_MEDIA_ENGINE_H_
#define RUNNER_MEDIA_ENGINE_H_

#include <atomic>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <vector>

namespace uwmedia {

// What went wrong, in words for the user.
class EngineError : public std::runtime_error {
 public:
  explicit EngineError(const std::string& what) : std::runtime_error(what) {}
};

// The encode was stopped by Cancel().
class EngineCancelled : public std::exception {};

struct ClipInfo {
  int width = 0;  // as shown (turned upright)
  int height = 0;
  double duration_ms = 0;
  double fps = 0;        // 0 when the file does not say
  int64_t bitrate = 0;   // 0 when the file does not say
  std::string mime;      // "video/hevc", "video/avc", else empty
  bool hdr = false;
  int bits = 8;
  int rotation = 0;
};

struct Frame {
  int width = 0;
  int height = 0;
  std::vector<uint8_t> rgba;
};

// Where a moving crop window's top-left corner is at a time (seconds
// from the video's, or the part's, start; pixels of the picture).
struct CropMove {
  double seconds = 0;
  double x = 0, y = 0;
};

struct TimedLut {
  double seconds = 0;
  std::vector<uint8_t> lut;  // size^3 byte triples, red fastest
};

struct LayerPicture {
  std::wstring path;
  double seconds = 0;
};

struct Layer {
  int x = 0;
  int y = 0;
  std::vector<LayerPicture> pictures;
};

struct EncodeJob {
  std::wstring input;
  std::wstring output;
  int fit_width = 0;  // 0: the picture's own size
  int fit_height = 0;
  bool has_crop = false;
  int crop_x = 0, crop_y = 0, crop_width = 0, crop_height = 0;
  // The window's way when it moves (spec §10.122, roadmap D4): its corner
  // at times, in a straight line between two; empty when it stands still.
  std::vector<CropMove> crop_moves;
  bool h264 = false;
  int64_t bitrate = 0;  // 0: the source's
  bool has_part = false;
  double start = 0, end = 0;
  int lut_size = 0;
  double lut_fade = 0;
  std::vector<TimedLut> luts;
  std::vector<Layer> layers;
  bool compare = false;  // asked for a comparison, which this engine has not
};

struct EncodeResult {
  int64_t ms = 0;
  int64_t bytes = 0;
  std::string mime;
  std::string encoder;
};

class MediaEngine {
 public:
  // Throws EngineError for a file that is no video Windows can read.
  static ClipInfo Probe(const std::wstring& path);

  // The frame at `seconds`, no bigger than max_width by max_height, its
  // colours read with BT.601 and averaged down (spec §10.30). Throws
  // EngineError when there is none.
  static Frame FrameAt(const std::wstring& path, double seconds, int max_width,
                       int max_height);

  // Writes the job. Throws EngineCancelled after Cancel(), EngineError
  // when it fails.
  EncodeResult Encode(const EncodeJob& job);

  void Cancel() { cancel_ = true; }
  int Progress() const { return progress_; }

 private:
  std::atomic<bool> cancel_{false};
  std::atomic<int> progress_{0};
};

}  // namespace uwmedia

#endif  // RUNNER_MEDIA_ENGINE_H_
