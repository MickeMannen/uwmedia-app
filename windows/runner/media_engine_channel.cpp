#include "media_engine_channel.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <exception>
#include <functional>
#include <memory>
#include <string>
#include <thread>
#include <typeinfo>
#include <utility>

#include "media_engine.h"

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Result = flutter::MethodResult<EncodableValue>;

// A call's answer must be given on the thread the window runs on, and
// the engine works on its own: a message-only window takes what a worker
// posts and runs it there.
const wchar_t kWindowClass[] = L"UWMediaEngineReplies";
const UINT kRunMessage = WM_APP + 71;

LRESULT CALLBACK ReplyProc(HWND window, UINT message, WPARAM wparam,
                           LPARAM lparam) {
  if (message == kRunMessage) {
    std::unique_ptr<std::function<void()>> task(
        reinterpret_cast<std::function<void()>*>(lparam));
    (*task)();
    return 0;
  }
  return DefWindowProc(window, message, wparam, lparam);
}

HWND ReplyWindow() {
  static HWND window = nullptr;
  if (!window) {
    WNDCLASSW cls = {};
    cls.lpfnWndProc = ReplyProc;
    cls.hInstance = GetModuleHandle(nullptr);
    cls.lpszClassName = kWindowClass;
    RegisterClassW(&cls);
    window = CreateWindowExW(0, kWindowClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                             nullptr, cls.hInstance, nullptr);
  }
  return window;
}

void OnWindowThread(std::function<void()> task) {
  auto* boxed = new std::function<void()>(std::move(task));
  if (!PostMessage(ReplyWindow(), kRunMessage, 0,
                   reinterpret_cast<LPARAM>(boxed))) {
    delete boxed;
  }
}

std::wstring Wide(const std::string& text) {
  int n = MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  std::wstring wide(n > 0 ? n - 1 : 0, 0);
  if (n > 1) MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, wide.data(), n);
  return wide;
}

const EncodableValue* Find(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(std::string(key)));
  return it == map.end() || it->second.IsNull() ? nullptr : &it->second;
}

std::string Text(const EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text ? *text : "";
}

// A number of the call, whichever of Dart's kinds it came as.
double Number(const EncodableMap& map, const char* key, double otherwise = 0) {
  const auto* value = Find(map, key);
  if (!value) return otherwise;
  if (const auto* d = std::get_if<double>(value)) return *d;
  if (const auto* i = std::get_if<int32_t>(value)) return *i;
  if (const auto* l = std::get_if<int64_t>(value)) return static_cast<double>(*l);
  return otherwise;
}

bool Has(const EncodableMap& map, const char* key) {
  return Find(map, key) != nullptr;
}

uwmedia::EncodeJob JobOf(const EncodableMap& args) {
  uwmedia::EncodeJob job;
  job.input = Wide(Text(args, "input"));
  job.output = Wide(Text(args, "output"));
  if (Has(args, "width") && Has(args, "height")) {
    job.fit_width = static_cast<int>(Number(args, "width"));
    job.fit_height = static_cast<int>(Number(args, "height"));
  }
  if (const auto* crop_value = Find(args, "crop")) {
    if (const auto* crop = std::get_if<EncodableMap>(crop_value)) {
      job.has_crop = true;
      job.crop_x = static_cast<int>(Number(*crop, "x"));
      job.crop_y = static_cast<int>(Number(*crop, "y"));
      job.crop_width = static_cast<int>(Number(*crop, "width"));
      job.crop_height = static_cast<int>(Number(*crop, "height"));
    }
  }
  if (const auto* moves_value = Find(args, "cropMoves")) {
    if (const auto* moves = std::get_if<EncodableList>(moves_value)) {
      for (const auto& entry : *moves) {
        if (const auto* map = std::get_if<EncodableMap>(&entry)) {
          job.crop_moves.push_back(
              {Number(*map, "seconds"), Number(*map, "x"), Number(*map, "y")});
        }
      }
    }
  }
  job.h264 = Text(args, "codec") == "h264";
  job.bitrate = static_cast<int64_t>(Number(args, "bitrate"));
  if (Has(args, "start") && Has(args, "end")) {
    job.has_part = true;
    job.start = Number(args, "start");
    job.end = Number(args, "end");
  }
  job.compare = Has(args, "compareMask");
  job.lut_size = static_cast<int>(Number(args, "lutSize"));
  job.lut_fade = Number(args, "lutFade");
  if (const auto* luts_value = Find(args, "luts")) {
    if (const auto* luts = std::get_if<EncodableList>(luts_value)) {
      for (const auto& entry : *luts) {
        const auto* map = std::get_if<EncodableMap>(&entry);
        if (!map) continue;
        const auto* bytes_value = Find(*map, "lut");
        const auto* bytes =
            bytes_value ? std::get_if<std::vector<uint8_t>>(bytes_value) : nullptr;
        if (!bytes) continue;
        uwmedia::TimedLut lut;
        lut.seconds = Number(*map, "seconds");
        lut.lut = *bytes;
        job.luts.push_back(std::move(lut));
      }
    }
  }
  if (const auto* layers_value = Find(args, "layers")) {
    if (const auto* layers = std::get_if<EncodableList>(layers_value)) {
      for (const auto& entry : *layers) {
        const auto* map = std::get_if<EncodableMap>(&entry);
        if (!map) continue;
        uwmedia::Layer layer;
        layer.x = static_cast<int>(Number(*map, "x"));
        layer.y = static_cast<int>(Number(*map, "y"));
        const auto* pictures_value = Find(*map, "pictures");
        const auto* pictures =
            pictures_value ? std::get_if<EncodableList>(pictures_value) : nullptr;
        if (pictures) {
          for (const auto& picture_entry : *pictures) {
            const auto* picture_map = std::get_if<EncodableMap>(&picture_entry);
            if (!picture_map) continue;
            uwmedia::LayerPicture picture;
            picture.path = Wide(Text(*picture_map, "path"));
            picture.seconds = Number(*picture_map, "seconds");
            layer.pictures.push_back(std::move(picture));
          }
        }
        job.layers.push_back(std::move(layer));
      }
    }
  }
  return job;
}

// A text as plain ASCII: the channel takes UTF-8 only, and a text that
// is not (a system's message in its own code page) fails the whole
// answer on the Dart side.
std::string Plain(const std::string& text) {
  std::string plain = text;
  for (char& c : plain) {
    const unsigned char u = static_cast<unsigned char>(c);
    if (u >= 0x80) {
      c = '?';
    } else if (u < 0x20) {
      c = ' ';
    }
  }
  return plain;
}

// Runs `work` on a thread of its own and answers the call with what it
// returns, or with its error, on the window's thread.
void Answer(std::unique_ptr<Result> result,
            std::function<EncodableValue()> work) {
  std::shared_ptr<Result> shared(std::move(result));
  std::thread([shared, work = std::move(work)]() {
    try {
      EncodableValue value = work();
      OnWindowThread([shared, value = std::move(value)]() {
        shared->Success(value);
      });
    } catch (const uwmedia::EngineCancelled&) {
      OnWindowThread([shared]() { shared->Error("cancelled", "Stopped"); });
    } catch (const uwmedia::EngineError& e) {
      const std::string message = Plain(e.what());
      OnWindowThread([shared, message]() { shared->Error("engine", message); });
    } catch (const std::exception& e) {
      // Not one of the engine's own: say what kind it is.
      const std::string message =
          Plain(std::string(typeid(e).name()) + ": " + e.what());
      OnWindowThread([shared, message]() { shared->Error("engine", message); });
    } catch (...) {
      OnWindowThread([shared]() {
        shared->Error("engine", "The video engine failed");
      });
    }
  }).detach();
}

// One encode at a time, as on the other systems: the engine of the one
// going on, for `progress` and `cancel`.
std::shared_ptr<uwmedia::MediaEngine> g_engine;

}  // namespace

void RegisterMediaEngineChannel(flutter::BinaryMessenger* messenger) {
  ReplyWindow();
  // Kept for the life of the app.
  static auto* channel = new flutter::MethodChannel<EncodableValue>(
      messenger, "uwmedia/media_engine",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<Result> result) {
        const std::string& method = call.method_name();
        const auto* args = std::get_if<EncodableMap>(call.arguments());
        const EncodableMap none;
        const EncodableMap& map = args ? *args : none;
        if (method == "probe") {
          const std::wstring path = Wide(Text(map, "path"));
          Answer(std::move(result), [path]() {
            const auto info = uwmedia::MediaEngine::Probe(path);
            EncodableMap out;
            out[EncodableValue("width")] = EncodableValue(info.width);
            out[EncodableValue("height")] = EncodableValue(info.height);
            out[EncodableValue("durationMs")] = EncodableValue(info.duration_ms);
            if (info.fps > 0) {
              out[EncodableValue("fps")] = EncodableValue(info.fps);
            }
            if (info.bitrate > 0) {
              out[EncodableValue("bitrate")] = EncodableValue(info.bitrate);
            }
            if (!info.mime.empty()) {
              out[EncodableValue("mime")] = EncodableValue(info.mime);
            }
            out[EncodableValue("hdr")] = EncodableValue(info.hdr);
            return EncodableValue(out);
          });
        } else if (method == "frameAt") {
          const std::wstring path = Wide(Text(map, "path"));
          const double seconds = Number(map, "seconds");
          const int max_width = static_cast<int>(Number(map, "maxWidth", 1920));
          const int max_height = static_cast<int>(Number(map, "maxHeight", 1080));
          Answer(std::move(result), [path, seconds, max_width, max_height]() {
            auto frame =
                uwmedia::MediaEngine::FrameAt(path, seconds, max_width, max_height);
            EncodableMap out;
            out[EncodableValue("width")] = EncodableValue(frame.width);
            out[EncodableValue("height")] = EncodableValue(frame.height);
            out[EncodableValue("rgba")] = EncodableValue(std::move(frame.rgba));
            return EncodableValue(out);
          });
        } else if (method == "encode") {
          auto engine = std::make_shared<uwmedia::MediaEngine>();
          g_engine = engine;
          auto job = std::make_shared<uwmedia::EncodeJob>(JobOf(map));
          Answer(std::move(result), [engine, job]() {
            const auto done = engine->Encode(*job);
            EncodableMap out;
            out[EncodableValue("ms")] = EncodableValue(done.ms);
            out[EncodableValue("bytes")] = EncodableValue(done.bytes);
            out[EncodableValue("mime")] = EncodableValue(done.mime);
            out[EncodableValue("encoder")] = EncodableValue(done.encoder);
            return EncodableValue(out);
          });
        } else if (method == "progress") {
          result->Success(EncodableValue(g_engine ? g_engine->Progress() : 0));
        } else if (method == "cancel") {
          if (g_engine) g_engine->Cancel();
          result->Success();
        } else {
          // The video of drawn pictures and the copy are not built here
          // (docs/design/windows-remove-ffmpeg.md); the app keeps ffmpeg
          // for them.
          result->NotImplemented();
        }
      });
}
