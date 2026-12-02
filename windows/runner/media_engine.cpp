#include "media_engine.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <codecapi.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mftransform.h>
#include <propvarutil.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <memory>
#include <mutex>
#include <thread>

#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfreadwrite.lib")
#pragma comment(lib, "mf.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "d3dcompiler.lib")
#pragma comment(lib, "dxguid.lib")
#pragma comment(lib, "windowscodecs.lib")
#pragma comment(lib, "propsys.lib")

using Microsoft::WRL::ComPtr;

namespace uwmedia {
namespace {

std::string Hex(HRESULT hr) {
  char text[16];
  snprintf(text, sizeof text, "0x%08lx", static_cast<unsigned long>(hr));
  return text;
}

// Throws an EngineError that says what was being done.
void Check(HRESULT hr, const char* what) {
  if (FAILED(hr)) {
    throw EngineError(std::string(what) + " (" + Hex(hr) + ")");
  }
}

std::string Narrow(const wchar_t* wide) {
  if (!wide) return "";
  int n = WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  std::string text(n > 0 ? n - 1 : 0, 0);
  if (n > 1) {
    WideCharToMultiByte(CP_UTF8, 0, wide, -1, text.data(), n, nullptr, nullptr);
  }
  return text;
}

// COM and Media Foundation for the thread that runs a call, for as long
// as the call lasts.
class Session {
 public:
  Session() {
    com_ = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
    const HRESULT hr = MFStartup(MF_VERSION);
    if (FAILED(hr)) {
      if (com_) CoUninitialize();
      Check(hr, "Media Foundation could not be started");
    }
  }
  ~Session() {
    MFShutdown();
    if (com_) CoUninitialize();
  }

 private:
  bool com_ = false;
};

// The streams of a file the engine reads: its first video and its first
// sound.
struct Streams {
  DWORD video = MAXDWORD;
  DWORD audio = MAXDWORD;
  ComPtr<IMFMediaType> video_type;
  ComPtr<IMFMediaType> audio_type;
};

Streams FindStreams(IMFSourceReader* reader) {
  Streams streams;
  for (DWORD i = 0;; i++) {
    ComPtr<IMFMediaType> type;
    HRESULT hr = reader->GetNativeMediaType(i, 0, &type);
    if (hr == MF_E_INVALIDSTREAMNUMBER) break;
    if (FAILED(hr)) continue;
    GUID major = {};
    type->GetGUID(MF_MT_MAJOR_TYPE, &major);
    if (major == MFMediaType_Video && streams.video == MAXDWORD) {
      streams.video = i;
      streams.video_type = type;
    } else if (major == MFMediaType_Audio && streams.audio == MAXDWORD) {
      streams.audio = i;
      streams.audio_type = type;
    }
  }
  return streams;
}

// The picture's shown size: the type's display aperture where it has one
// (a 2160-line video is stored as 2176 lines), else its frame size.
void ShownSize(IMFMediaType* type, UINT32* width, UINT32* height) {
  MFGetAttributeSize(type, MF_MT_FRAME_SIZE, width, height);
  MFVideoArea area = {};
  UINT32 size = 0;
  if (SUCCEEDED(type->GetBlob(MF_MT_MINIMUM_DISPLAY_APERTURE,
                              reinterpret_cast<UINT8*>(&area), sizeof area,
                              &size)) &&
      size == sizeof area && area.Area.cx > 0 && area.Area.cy > 0) {
    *width = area.Area.cx;
    *height = area.Area.cy;
  }
}

int BitsOf(IMFMediaType* type) {
  GUID sub = {};
  type->GetGUID(MF_MT_SUBTYPE, &sub);
  UINT32 profile = MFGetAttributeUINT32(type, MF_MT_MPEG2_PROFILE, 0);
  if (sub == MFVideoFormat_HEVC || sub == MFVideoFormat_HEVC_ES) {
    // Main 8-bit is 1, Main 4:4:4 8-bit is 6; the others are deeper.
    return profile >= 2 && profile != 6 ? 10 : 8;
  }
  return 8;
}

ClipInfo InfoOf(IMFSourceReader* reader, const Streams& streams) {
  ClipInfo info;
  IMFMediaType* type = streams.video_type.Get();
  UINT32 width = 0, height = 0;
  ShownSize(type, &width, &height);
  info.rotation = MFGetAttributeUINT32(type, MF_MT_VIDEO_ROTATION, 0);
  const bool turned = info.rotation == 90 || info.rotation == 270;
  info.width = turned ? height : width;
  info.height = turned ? width : height;
  UINT32 num = 0, den = 0;
  if (SUCCEEDED(MFGetAttributeRatio(type, MF_MT_FRAME_RATE, &num, &den)) &&
      den > 0) {
    info.fps = static_cast<double>(num) / den;
  }
  info.bitrate = MFGetAttributeUINT32(type, MF_MT_AVG_BITRATE, 0);
  GUID sub = {};
  type->GetGUID(MF_MT_SUBTYPE, &sub);
  if (sub == MFVideoFormat_HEVC || sub == MFVideoFormat_HEVC_ES) {
    info.mime = "video/hevc";
  } else if (sub == MFVideoFormat_H264 || sub == MFVideoFormat_H264_ES) {
    info.mime = "video/avc";
  }
  const UINT32 transfer =
      MFGetAttributeUINT32(type, MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709);
  info.hdr = transfer == MFVideoTransFunc_2084 || transfer == MFVideoTransFunc_HLG;
  info.bits = BitsOf(type);
  PROPVARIANT duration;
  PropVariantInit(&duration);
  if (SUCCEEDED(reader->GetPresentationAttribute(
          static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION,
          &duration)) &&
      duration.vt == VT_UI8) {
    info.duration_ms = duration.uhVal.QuadPart / 10000.0;
  }
  PropVariantClear(&duration);
  return info;
}

void Select(IMFSourceReader* reader, const Streams& streams, bool audio) {
  Check(reader->SetStreamSelection(
            static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE),
        "The video's streams could not be chosen");
  Check(reader->SetStreamSelection(streams.video, TRUE),
        "The video's picture could not be chosen");
  if (audio && streams.audio != MAXDWORD) {
    reader->SetStreamSelection(streams.audio, TRUE);
  }
}

// The decoder's output asked for: 10-bit (P010) for a 10-bit source,
// else 8-bit (NV12). Returns what the decoder gives.
GUID SetDecoded(IMFSourceReader* reader, DWORD stream, int bits) {
  const GUID first = bits == 10 ? MFVideoFormat_P010 : MFVideoFormat_NV12;
  const GUID second = bits == 10 ? MFVideoFormat_NV12 : MFVideoFormat_P010;
  HRESULT hr = E_FAIL;
  for (const GUID& sub : {first, second}) {
    ComPtr<IMFMediaType> type;
    Check(MFCreateMediaType(&type), "No media type");
    type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    type->SetGUID(MF_MT_SUBTYPE, sub);
    hr = reader->SetCurrentMediaType(stream, nullptr, type.Get());
    if (SUCCEEDED(hr)) return sub;
  }
  if (FAILED(hr)) {
    ComPtr<IMFMediaType> native;
    GUID sub = {};
    if (SUCCEEDED(reader->GetNativeMediaType(stream, 0, &native))) {
      native->GetGUID(MF_MT_SUBTYPE, &sub);
    }
    if (sub == MFVideoFormat_HEVC || sub == MFVideoFormat_HEVC_ES) {
      throw EngineError(
          "Windows has no HEVC decoder here: install \"HEVC Video "
          "Extensions\" from the Microsoft Store, or choose FFmpeg as the "
          "video engine on the Settings page");
    }
    Check(hr, "Windows has no decoder for this video");
  }
  return first;
}

void Seek(IMFSourceReader* reader, double seconds) {
  PROPVARIANT position;
  PropVariantInit(&position);
  position.vt = VT_I8;
  position.hVal.QuadPart = static_cast<LONGLONG>(seconds * 10000000.0);
  HRESULT hr = reader->SetCurrentPosition(GUID_NULL, position);
  PropVariantClear(&position);
  Check(hr, "The video could not be moved to its time");
}

const char* kUndecodable =
    "Windows cannot decode this video (for example H.264 4:2:2 10-bit, or "
    "HEVC without the HEVC Video Extensions); choose FFmpeg as the video "
    "engine on the Settings page";

// The time Media Foundation gives the video's first frame. A video with
// frames stored out of order (B-frames) starts a frame or two after
// zero in its count, where ffmpeg and the file's own index start it at
// zero: every time asked for or written is moved by this. Reads the
// first frame and goes back to the start; throws when Windows cannot
// decode the video.
LONGLONG FirstFrameTime(IMFSourceReader* reader, DWORD stream) {
  LONGLONG first = 0;
  for (;;) {
    DWORD flags = 0;
    LONGLONG time = 0;
    ComPtr<IMFSample> sample;
    if (FAILED(reader->ReadSample(stream, 0, nullptr, &flags, &time, &sample))) {
      throw EngineError(kUndecodable);
    }
    if (sample) {
      first = time;
      break;
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
      throw EngineError("The video has no frames");
    }
  }
  Seek(reader, 0);
  return first;
}

// ------------------------------------------------------------ graphics

struct Gpu {
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;
  ComPtr<IMFDXGIDeviceManager> manager;
  UINT token = 0;
};

void MakeGpu(Gpu* gpu) {
  const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1,
                                      D3D_FEATURE_LEVEL_11_0};
  Check(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                          D3D11_CREATE_DEVICE_VIDEO_SUPPORT |
                              D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                          levels, 2, D3D11_SDK_VERSION, &gpu->device, nullptr,
                          &gpu->context),
        "No Direct3D 11 graphics device");
  ComPtr<ID3D10Multithread> threads;
  if (SUCCEEDED(gpu->device.As(&threads))) {
    threads->SetMultithreadProtected(TRUE);
  }
  Check(MFCreateDXGIDeviceManager(&gpu->token, &gpu->manager),
        "No device manager");
  Check(gpu->manager->ResetDevice(gpu->device.Get(), gpu->token),
        "The graphics device was not taken");
}

// One program for every pass. The frame goes: the decoder's two planes
// to RGB and through the colour tables into a work picture (psGrade),
// the layers' pictures over it (psLayer), then the work picture to the
// encoder's two planes (psOutY, psOutUV).
const char kShader[] = R"(
Texture2D<float> texY : register(t0);
Texture2D<float2> texUV : register(t1);
Texture3D<float4> lutA : register(t2);
Texture3D<float4> lutB : register(t3);
Texture2D<float4> picture : register(t4);
SamplerState lin : register(s0);
cbuffer Frame : register(b0) {
  float mixAB; float lutSize; float hasLut; float pad0;
  float inYOff; float inYRange; float inCOff; float inCRange;
  float inKr; float inKb; float pad1; float pad2;
  float2 uvOffset; float2 uvScale;
  float outYOff; float outYRange; float outCOff; float outCRange;
}
struct VsOut { float4 pos : SV_Position; float2 uv : TEXCOORD0; };
VsOut vs(uint id : SV_VertexID) {
  VsOut o;
  o.uv = float2((id << 1) & 2, id & 2);
  o.pos = float4(o.uv * float2(2, -2) + float2(-1, 1), 0, 1);
  return o;
}
float4 psGrade(VsOut i) : SV_Target {
  float2 uv = uvOffset + i.uv * uvScale;
  float y = (texY.Sample(lin, uv) - inYOff) / inYRange;
  float2 c = (texUV.Sample(lin, uv) - inCOff) / inCRange;
  float r = y + 2.0 * (1.0 - inKr) * c.y;
  float b = y + 2.0 * (1.0 - inKb) * c.x;
  float g = (y - inKr * r - inKb * b) / (1.0 - inKr - inKb);
  float3 rgb = saturate(float3(r, g, b));
  if (hasLut > 0.5) {
    float3 p = rgb * ((lutSize - 1.0) / lutSize) + 0.5 / lutSize;
    float3 a = lutA.Sample(lin, p).rgb;
    rgb = mixAB > 0.0 ? lerp(a, lutB.Sample(lin, p).rgb, mixAB) : a;
  }
  return float4(rgb, 1.0);
}
float4 psLayer(VsOut i) : SV_Target {
  return picture.Sample(lin, i.uv);
}
// BT.709 out, limited range.
float psOutY(VsOut i) : SV_Target {
  float3 rgb = picture.Sample(lin, i.uv).rgb;
  float y = dot(rgb, float3(0.2126, 0.7152, 0.0722));
  return outYOff + y * outYRange;
}
float2 psOutUV(VsOut i) : SV_Target {
  float3 rgb = picture.Sample(lin, i.uv).rgb;
  float y = dot(rgb, float3(0.2126, 0.7152, 0.0722));
  float2 c = float2((rgb.b - y) / 1.8556, (rgb.r - y) / 1.5748);
  return outCOff + c * outCRange;
}
)";

struct FrameConstants {
  float mix = 0, lut_size = 0, has_lut = 0, pad0 = 0;
  float in_y_off = 0, in_y_range = 1, in_c_off = 0, in_c_range = 1;
  float in_kr = 0.2126f, in_kb = 0.0722f, pad1 = 0, pad2 = 0;
  float uv_offset[2] = {0, 0}, uv_scale[2] = {1, 1};
  float out_y_off = 0, out_y_range = 1, out_c_off = 0, out_c_range = 1;
};

ComPtr<ID3DBlob> Compile(const char* entry, const char* target) {
  ComPtr<ID3DBlob> blob, errors;
  HRESULT hr = D3DCompile(kShader, sizeof kShader - 1, "uwmedia", nullptr,
                          nullptr, entry, target, D3DCOMPILE_OPTIMIZATION_LEVEL3,
                          0, &blob, &errors);
  if (FAILED(hr)) {
    throw EngineError(std::string("The engine's shader did not compile: ") +
                      (errors ? static_cast<const char*>(errors->GetBufferPointer())
                              : Hex(hr).c_str()));
  }
  return blob;
}

// The planes' value ranges as a shader reads or writes them (0 to 1 of
// the texture's format): limited range, or full range for a source that
// says so. A P010 value is its ten bits times 64 of 65535.
void Ranges(bool ten, bool full, float* y_off, float* y_range, float* c_off,
            float* c_range) {
  if (ten) {
    const float k = 64.0f / 65535.0f;
    *y_off = full ? 0 : 64 * k;
    *y_range = full ? 1023 * k : 876 * k;
    *c_off = 512 * k;
    *c_range = full ? 1023 * k : 896 * k;
  } else {
    *y_off = full ? 0 : 16 / 255.0f;
    *y_range = full ? 1 : 219 / 255.0f;
    *c_off = 128 / 255.0f;
    *c_range = full ? 1 : 224 / 255.0f;
  }
}

// A colour table of the app (size^3 byte triples, red fastest) as a 3D
// texture.
ComPtr<ID3D11ShaderResourceView> LutTexture(ID3D11Device* device,
                                            const std::vector<uint8_t>& lut,
                                            int size) {
  const size_t count = static_cast<size_t>(size) * size * size;
  std::vector<uint8_t> data(count * 4);
  for (size_t i = 0; i < count; i++) {
    data[i * 4] = lut[i * 3];
    data[i * 4 + 1] = lut[i * 3 + 1];
    data[i * 4 + 2] = lut[i * 3 + 2];
    data[i * 4 + 3] = 255;
  }
  D3D11_TEXTURE3D_DESC desc = {};
  desc.Width = desc.Height = desc.Depth = size;
  desc.MipLevels = 1;
  desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  desc.Usage = D3D11_USAGE_IMMUTABLE;
  desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  D3D11_SUBRESOURCE_DATA init = {data.data(), static_cast<UINT>(size * 4),
                                 static_cast<UINT>(size * size * 4)};
  ComPtr<ID3D11Texture3D> texture;
  Check(device->CreateTexture3D(&desc, &init, &texture), "No colour table");
  ComPtr<ID3D11ShaderResourceView> view;
  Check(device->CreateShaderResourceView(texture.Get(), nullptr, &view),
        "No colour table view");
  return view;
}

// A picture file (a PNG of an overlay) as a texture, its alpha not
// multiplied in.
struct Picture {
  ComPtr<ID3D11ShaderResourceView> view;
  int width = 0;
  int height = 0;
};

Picture LoadPicture(ID3D11Device* device, const std::wstring& path) {
  ComPtr<IWICImagingFactory> factory;
  Check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                         IID_PPV_ARGS(&factory)),
        "No picture reader");
  ComPtr<IWICBitmapDecoder> decoder;
  Check(factory->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ,
                                           WICDecodeMetadataCacheOnDemand,
                                           &decoder),
        "An overlay picture could not be opened");
  ComPtr<IWICBitmapFrameDecode> frame;
  Check(decoder->GetFrame(0, &frame), "An overlay picture could not be read");
  ComPtr<IWICFormatConverter> converter;
  Check(factory->CreateFormatConverter(&converter), "No picture converter");
  Check(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppRGBA,
                              WICBitmapDitherTypeNone, nullptr, 0,
                              WICBitmapPaletteTypeCustom),
        "An overlay picture could not be converted");
  UINT width = 0, height = 0;
  Check(converter->GetSize(&width, &height), "An overlay picture has no size");
  std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4);
  Check(converter->CopyPixels(nullptr, width * 4,
                              static_cast<UINT>(pixels.size()), pixels.data()),
        "An overlay picture could not be read");
  D3D11_TEXTURE2D_DESC desc = {};
  desc.Width = width;
  desc.Height = height;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_IMMUTABLE;
  desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  D3D11_SUBRESOURCE_DATA init = {pixels.data(), width * 4, 0};
  ComPtr<ID3D11Texture2D> texture;
  Check(device->CreateTexture2D(&desc, &init, &texture), "No overlay texture");
  Picture picture;
  picture.width = static_cast<int>(width);
  picture.height = static_cast<int>(height);
  Check(device->CreateShaderResourceView(texture.Get(), nullptr, &picture.view),
        "No overlay view");
  return picture;
}

// A moving crop's corner at [seconds]: the first's before it, the last's
// after it, in a straight line between two (as the Apple engine and
// ffmpeg move it).
std::pair<double, double> CropCornerAt(const std::vector<CropMove>& moves,
                                       double seconds) {
  if (seconds <= moves.front().seconds) return {moves.front().x, moves.front().y};
  if (seconds >= moves.back().seconds) return {moves.back().x, moves.back().y};
  size_t low = 0, high = moves.size() - 1;
  while (high - low > 1) {
    const size_t middle = (low + high) / 2;
    if (moves[middle].seconds <= seconds) low = middle; else high = middle;
  }
  const CropMove& a = moves[low];
  const CropMove& b = moves[high];
  const double span = b.seconds - a.seconds;
  const double k = span <= 0 ? 1 : (seconds - a.seconds) / span;
  return {a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k};
}

int IndexAt(const std::vector<double>& starts, double seconds) {
  int index = 0;
  while (index + 1 < static_cast<int>(starts.size()) &&
         starts[index + 1] <= seconds) {
    index++;
  }
  return index;
}

// The textures the encoder reads from. A texture is free again when the
// sample that carried it has been let go by the encoder.
// {7d0f2c0e-6b0a-4b5e-9d1f-5f2a8c1e4a11}
const GUID kSlotAttribute = {0x7d0f2c0e,
                             0x6b0a,
                             0x4b5e,
                             {0x9d, 0x1f, 0x5f, 0x2a, 0x8c, 0x1e, 0x4a, 0x11}};

class Pool : public Microsoft::WRL::RuntimeClass<
                 Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
                 IMFAsyncCallback> {
 public:
  void Init(int count) { busy_.assign(count, false); }

  // Waits for a free texture; -1 when `cancel` came first, -2 when
  // none came free in half a minute (an encoder that holds more frames
  // than there are textures would otherwise stand still for ever).
  int Take(const std::atomic<bool>& cancel) {
    std::unique_lock<std::mutex> lock(mutex_);
    const auto give_up =
        std::chrono::steady_clock::now() + std::chrono::seconds(30);
    for (;;) {
      for (size_t i = 0; i < busy_.size(); i++) {
        if (!busy_[i]) {
          busy_[i] = true;
          return static_cast<int>(i);
        }
      }
      if (cancel) return -1;
      if (std::chrono::steady_clock::now() > give_up) return -2;
      freed_.wait_for(lock, std::chrono::milliseconds(100));
    }
  }

  void Free(int slot) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      busy_[slot] = false;
    }
    freed_.notify_all();
  }

  STDMETHODIMP GetParameters(DWORD*, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP Invoke(IMFAsyncResult* result) override {
    ComPtr<IUnknown> object;
    ComPtr<IMFSample> sample;
    UINT32 slot = 0;
    if (SUCCEEDED(result->GetObject(&object)) && SUCCEEDED(object.As(&sample)) &&
        SUCCEEDED(sample->GetUINT32(kSlotAttribute, &slot))) {
      Free(static_cast<int>(slot));
    }
    return S_OK;
  }

 private:
  std::mutex mutex_;
  std::condition_variable freed_;
  std::vector<bool> busy_;
};

void SetVideoTags(IMFMediaType* type) {
  type->SetUINT32(MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709);
  type->SetUINT32(MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709);
  type->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
  type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
}

int Even(int value) { return value & ~1; }

double Unit(double value) { return std::min(1.0, std::max(0.0, value)); }

// Uncompressed sound in an MP4 as Sony's cameras write it ('ipcm',
// 16 bits), read straight from the file. Media Foundation's reader hands
// such sound over one sound frame (four bytes) at a call, which took 22 s
// for ten seconds of sound; the file's own tables say where the bytes
// lie.
class RawPcm {
 public:
  int rate = 0;
  int channels = 0;
  bool big_endian = true;
  int64_t frames = 0;

  // False when the file is not such a file.
  bool Open(const std::wstring& path) {
    file_.open(path.c_str(), std::ios::binary);
    if (!file_) return false;
    file_.seekg(0, std::ios::end);
    const uint64_t size = static_cast<uint64_t>(file_.tellg());
    // The top boxes, to the one that holds the tables.
    uint64_t at = 0;
    std::vector<uint8_t> moov;
    while (at + 8 <= size) {
      uint8_t head[16] = {};
      file_.seekg(at);
      file_.read(reinterpret_cast<char*>(head), 16);
      uint64_t length = Be32(head);
      uint64_t header = 8;
      if (length == 1) {
        length = Be64(head + 8);
        header = 16;
      } else if (length == 0) {
        length = size - at;
      }
      if (length < header || length > size - at) return false;
      if (memcmp(head + 4, "moov", 4) == 0) {
        if (length > (256u << 20)) return false;
        moov.resize(static_cast<size_t>(length - header));
        file_.clear();
        file_.seekg(at + header);
        file_.read(reinterpret_cast<char*>(moov.data()), moov.size());
        break;
      }
      at += length;
      file_.clear();
    }
    if (moov.empty()) return false;
    for (const Box& trak : Children(moov.data(), moov.size())) {
      if (trak.type != "trak") continue;
      const Box mdia = Child(trak, "mdia");
      const Box hdlr = Child(mdia, "hdlr");
      if (hdlr.size < 12 || memcmp(hdlr.data + 8, "soun", 4) != 0) continue;
      const Box stbl = Child(Child(mdia, "minf"), "stbl");
      const Box stsd = Child(stbl, "stsd");
      if (stsd.size < 8 + 36) return false;
      const uint8_t* entry = stsd.data + 8;
      const size_t entry_size = Be32(entry);
      if (memcmp(entry + 4, "ipcm", 4) != 0 || entry_size < 36 ||
          entry_size > stsd.size - 8) {
        return false;
      }
      channels = Be16(entry + 24);
      const int bits = Be16(entry + 26);
      rate = static_cast<int>(Be32(entry + 32) >> 16);
      if (bits != 16 || channels < 1 || channels > 2 || rate <= 0) return false;
      // The box that says which byte comes first; the high one when it
      // is not there.
      for (const Box& extra : Children(entry + 36, entry_size - 36)) {
        if (extra.type == "pcmC" && extra.size >= 6) {
          big_endian = (extra.data[4] & 1) == 0;
          if (extra.data[5] != 16) return false;
        }
      }
      frame_bytes_ = channels * 2;
      const Box stsz = Child(stbl, "stsz");
      if (stsz.size < 12 || Be32(stsz.data + 4) != frame_bytes_) return false;
      frames = Be32(stsz.data + 8);
      const Box stsc = Child(stbl, "stsc");
      Box offsets = Child(stbl, "stco");
      const bool wide = offsets.size == 0;
      if (wide) offsets = Child(stbl, "co64");
      if (stsc.size < 8 || offsets.size < 8) return false;
      const uint32_t chunk_count = Be32(offsets.data + 4);
      const uint32_t runs = Be32(stsc.data + 4);
      if (offsets.size < 8 + static_cast<size_t>(chunk_count) * (wide ? 8 : 4) ||
          stsc.size < 8 + static_cast<size_t>(runs) * 12 || runs == 0) {
        return false;
      }
      int64_t first = 0;
      uint32_t run = 0;
      for (uint32_t chunk = 0; chunk < chunk_count && first < frames; chunk++) {
        while (run + 1 < runs &&
               Be32(stsc.data + 8 + (run + 1) * 12) <= chunk + 1) {
          run++;
        }
        const uint32_t count = Be32(stsc.data + 8 + run * 12 + 4);
        const uint64_t offset = wide ? Be64(offsets.data + 8 + chunk * 8ull)
                                     : Be32(offsets.data + 8 + chunk * 4ull);
        chunks_.push_back({first, offset, count});
        first += count;
      }
      frames = std::min(frames, first);
      return frames > 0;
    }
    return false;
  }

  // The sound frames from `from` on, at most `count`, as 16-bit values
  // with the low byte first. Returns how many came.
  int64_t Read(int64_t from, int64_t count, std::vector<uint8_t>* out) {
    count = std::min(count, frames - from);
    if (count <= 0) return 0;
    out->resize(static_cast<size_t>(count) * frame_bytes_);
    int64_t done = 0;
    // The chunk that holds `from`.
    size_t index = std::upper_bound(chunks_.begin(), chunks_.end(), from,
                                    [](int64_t value, const Chunk& chunk) {
                                      return value < chunk.first;
                                    }) -
                   chunks_.begin();
    if (index > 0) index--;
    while (done < count && index < chunks_.size()) {
      const Chunk& chunk = chunks_[index];
      const int64_t skip = from + done - chunk.first;
      const int64_t take = std::min<int64_t>(count - done, chunk.count - skip);
      if (take <= 0) {
        index++;
        continue;
      }
      file_.clear();
      file_.seekg(chunk.offset + skip * frame_bytes_);
      file_.read(reinterpret_cast<char*>(out->data() + done * frame_bytes_),
                 take * frame_bytes_);
      // A file cut short (a card pulled while recording): the sound ends
      // where the file does.
      const int64_t got = file_.gcount() / frame_bytes_;
      done += got;
      if (got < take) {
        frames = from + done;
        break;
      }
      index++;
    }
    out->resize(static_cast<size_t>(done) * frame_bytes_);
    if (big_endian) {
      for (size_t i = 0; i + 1 < out->size(); i += 2) {
        std::swap((*out)[i], (*out)[i + 1]);
      }
    }
    return done;
  }

 private:
  struct Box {
    std::string type;
    const uint8_t* data = nullptr;
    size_t size = 0;
  };
  struct Chunk {
    int64_t first;
    uint64_t offset;
    uint32_t count;
  };

  static uint32_t Be16(const uint8_t* p) { return (p[0] << 8) | p[1]; }
  static uint32_t Be32(const uint8_t* p) {
    return (static_cast<uint32_t>(p[0]) << 24) | (p[1] << 16) | (p[2] << 8) | p[3];
  }
  static uint64_t Be64(const uint8_t* p) {
    return (static_cast<uint64_t>(Be32(p)) << 32) | Be32(p + 4);
  }
  static std::vector<Box> Children(const uint8_t* data, size_t size) {
    std::vector<Box> boxes;
    size_t at = 0;
    while (at + 8 <= size) {
      uint64_t length = Be32(data + at);
      size_t header = 8;
      if (length == 1 && at + 16 <= size) {
        length = Be64(data + at + 8);
        header = 16;
      } else if (length == 0) {
        length = size - at;
      }
      if (length < header || length > size - at) break;
      boxes.push_back({std::string(reinterpret_cast<const char*>(data + at + 4), 4),
                       data + at + header, static_cast<size_t>(length - header)});
      at += static_cast<size_t>(length);
    }
    return boxes;
  }
  static Box Child(const Box& parent, const char* type) {
    if (!parent.data) return {};
    for (const Box& box : Children(parent.data, parent.size)) {
      if (box.type == type) return box;
    }
    return {};
  }

  std::ifstream file_;
  uint32_t frame_bytes_ = 4;
  std::vector<Chunk> chunks_;
};

}  // namespace

// ---------------------------------------------------------------- probe

ClipInfo MediaEngine::Probe(const std::wstring& path) {
  Session session;
  ComPtr<IMFSourceReader> reader;
  Check(MFCreateSourceReaderFromURL(path.c_str(), nullptr, &reader),
        "The file could not be opened as a video");
  const Streams streams = FindStreams(reader.Get());
  if (streams.video == MAXDWORD) {
    throw EngineError("The file has no video");
  }
  return InfoOf(reader.Get(), streams);
}

// -------------------------------------------------------------- frameAt

namespace {

// A video kept open for its frames: the colour analysis asks for a frame
// every few seconds of a clip, and opening the file, the graphics device
// and the decoder for each cost about half a second a frame.
struct GrabSource {
  std::wstring path;
  uint64_t stamp = 0;  // the file's size and time, to know it again
  Gpu gpu;
  ComPtr<IMFSourceReader> reader;
  Streams streams;
  ClipInfo info;
  bool ten = false;
  bool full = false;
  bool bt709 = false;
  UINT32 stored_width = 0, stored_height = 0;
  UINT32 shown_width = 0, shown_height = 0;
  LONGLONG offset = 0;
};

uint64_t FileStamp(const std::wstring& path) {
  WIN32_FILE_ATTRIBUTE_DATA file = {};
  if (!GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &file)) return 0;
  return (static_cast<uint64_t>(file.ftLastWriteTime.dwHighDateTime) << 32 ^
          file.ftLastWriteTime.dwLowDateTime) ^
         (static_cast<uint64_t>(file.nFileSizeHigh) << 32 | file.nFileSizeLow) *
             1000003ull;
}

void OpenGrab(const std::wstring& path, GrabSource* out) {
  GrabSource src;
  src.path = path;
  src.stamp = FileStamp(path);
  // Decoded by the graphics card where there is one, the one frame
  // wanted then read back from it.
  ComPtr<IMFAttributes> attributes;
  try {
    MakeGpu(&src.gpu);
    Check(MFCreateAttributes(&attributes, 2), "No attributes");
    attributes->SetUnknown(MF_SOURCE_READER_D3D_MANAGER, src.gpu.manager.Get());
    attributes->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
  } catch (const EngineError&) {
    attributes.Reset();
    src.gpu = Gpu();
  }
  Check(MFCreateSourceReaderFromURL(path.c_str(), attributes.Get(), &src.reader),
        "The file could not be opened as a video");
  src.streams = FindStreams(src.reader.Get());
  if (src.streams.video == MAXDWORD) {
    throw EngineError("The file has no video");
  }
  src.info = InfoOf(src.reader.Get(), src.streams);
  Select(src.reader.Get(), src.streams, false);
  const GUID decoded =
      SetDecoded(src.reader.Get(), src.streams.video, src.info.bits);
  src.ten = decoded == MFVideoFormat_P010;
  ComPtr<IMFMediaType> current;
  Check(src.reader->GetCurrentMediaType(src.streams.video, &current),
        "No decoded type");
  MFGetAttributeSize(current.Get(), MF_MT_FRAME_SIZE, &src.stored_width,
                     &src.stored_height);
  ShownSize(src.streams.video_type.Get(), &src.shown_width, &src.shown_height);
  src.shown_width = std::min(src.shown_width, src.stored_width);
  src.shown_height = std::min(src.shown_height, src.stored_height);
  src.full = MFGetAttributeUINT32(current.Get(), MF_MT_VIDEO_NOMINAL_RANGE,
                                  MFNominalRange_16_235) == MFNominalRange_0_255;
  // BT.709 for a video that says so, else BT.601: what ffmpeg's frame
  // grab on the desktop does (spec 10.30).
  src.bt709 = MFGetAttributeUINT32(src.streams.video_type.Get(), MF_MT_YUV_MATRIX,
                                   MFVideoTransferMatrix_Unknown) ==
              MFVideoTransferMatrix_BT709;
  src.offset = FirstFrameTime(src.reader.Get(), src.streams.video);
  *out = std::move(src);
}

Frame GrabFrame(GrabSource& src, double seconds, int max_width, int max_height) {
  const bool ten = src.ten;
  const bool full = src.full;
  const double kr = src.bt709 ? 0.2126 : 0.299;
  const double kb = src.bt709 ? 0.0722 : 0.114;
  const UINT32 stored_width = src.stored_width;
  const UINT32 stored_height = src.stored_height;
  UINT32 shown_width = src.shown_width;
  UINT32 shown_height = src.shown_height;
  const LONGLONG offset = src.offset;
  const LONGLONG target =
      static_cast<LONGLONG>(std::max(0.0, seconds) * 1e7) + offset;
  // Not past the video's last second: a place after the last frame
  // cannot be gone to, and the frames up to the time are read anyway.
  const double last = std::max(0.0, src.info.duration_ms / 1000.0 - 1.0);
  try {
    Seek(src.reader.Get(), std::min(target / 1e7, last));
  } catch (const EngineError&) {
    Seek(src.reader.Get(), 0);
  }
  ComPtr<IMFSample> sample;
  for (;;) {
    DWORD flags = 0;
    LONGLONG time = 0;
    ComPtr<IMFSample> next;
    HRESULT hr = src.reader->ReadSample(src.streams.video, 0, nullptr, &flags,
                                        &time, &next);
    if (FAILED(hr)) throw EngineError(kUndecodable);
    if (next) sample = next;
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (!next) continue;
    LONGLONG duration = 0;
    next->GetSampleDuration(&duration);
    // The frame shown at the time: the one whose span holds it.
    if (time + std::max<LONGLONG>(duration, 1) > target) break;
  }
  if (!sample) throw EngineError("The video has no frame at that time");

  // The frame's two planes: read back from the card's texture, or as
  // they lie in memory when the processor decoded it.
  BYTE* base = nullptr;
  LONG pitch = 0;
  size_t plane_rows = stored_height;
  ComPtr<IMFMediaBuffer> buffer;
  ComPtr<IMF2DBuffer> two;
  bool locked2d = false;
  ComPtr<ID3D11Texture2D> staging;
  {
    ComPtr<IMFMediaBuffer> first;
    ComPtr<IMFDXGIBuffer> dxgi;
    ComPtr<ID3D11Texture2D> texture;
    UINT subresource = 0;
    if (src.gpu.device && SUCCEEDED(sample->GetBufferByIndex(0, &first)) &&
        SUCCEEDED(first.As(&dxgi)) &&
        SUCCEEDED(dxgi->GetResource(IID_PPV_ARGS(&texture))) &&
        SUCCEEDED(dxgi->GetSubresourceIndex(&subresource))) {
      D3D11_TEXTURE2D_DESC desc = {};
      texture->GetDesc(&desc);
      desc.ArraySize = 1;
      desc.MipLevels = 1;
      desc.Usage = D3D11_USAGE_STAGING;
      desc.BindFlags = 0;
      desc.MiscFlags = 0;
      desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
      Check(src.gpu.device->CreateTexture2D(&desc, nullptr, &staging),
            "The frame could not be read back");
      src.gpu.context->CopySubresourceRegion(staging.Get(), 0, 0, 0, 0,
                                         texture.Get(), subresource, nullptr);
      D3D11_MAPPED_SUBRESOURCE mapped = {};
      Check(src.gpu.context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped),
            "The frame could not be read back");
      base = static_cast<BYTE*>(mapped.pData);
      pitch = static_cast<LONG>(mapped.RowPitch);
      plane_rows = desc.Height;
      shown_width = std::min<UINT32>(shown_width, desc.Width);
      shown_height = std::min<UINT32>(shown_height, desc.Height);
    }
  }
  if (!base) {
    Check(sample->ConvertToContiguousBuffer(&buffer), "No frame buffer");
    DWORD length = 0;
    locked2d = SUCCEEDED(buffer.As(&two)) && SUCCEEDED(two->Lock2D(&base, &pitch));
    if (!locked2d) {
      Check(buffer->Lock(&base, nullptr, &length), "The frame could not be read");
      pitch = static_cast<LONG>(stored_width) * (ten ? 2 : 1);
    }
    // The colour plane follows the brightness plane's stored rows, which
    // may be more than the type says (1088 for 1080 lines): the buffer's
    // length tells.
    DWORD total = 0;
    buffer->GetCurrentLength(&total);
    if (pitch > 0 && total >= static_cast<DWORD>(pitch) * stored_height * 3 / 2) {
      plane_rows = static_cast<size_t>(total) * 2 / 3 / pitch;
    }
  }
  const BYTE* luma = base;
  const BYTE* chroma = base + static_cast<size_t>(pitch) * plane_rows;

  // No bigger than asked for, never bigger than the picture.
  double scale = std::min({1.0, static_cast<double>(max_width) / shown_width,
                           static_cast<double>(max_height) / shown_height});
  Frame frame;
  frame.width = std::max(1, static_cast<int>(std::lround(shown_width * scale)));
  frame.height = std::max(1, static_cast<int>(std::lround(shown_height * scale)));
  frame.rgba.resize(static_cast<size_t>(frame.width) * frame.height * 4);
  const double max_value = ten ? 1023.0 : 255.0;
  auto read = [&](const BYTE* row, int x) -> double {
    if (!ten) return row[x];
    uint16_t value;
    memcpy(&value, row + static_cast<size_t>(x) * 2, 2);
    return value >> 6;
  };
  // The rows shared out among the processor's cores: a 4K frame is
  // eight million pixels, each turned to RGB.
  auto rows = [&](int from, int to) {
    for (int oy = from; oy < to; oy++) {
      const int y0 = static_cast<int>(static_cast<int64_t>(oy) * shown_height / frame.height);
      const int y1 = std::max(
          y0 + 1, static_cast<int>(static_cast<int64_t>(oy + 1) * shown_height / frame.height));
      for (int ox = 0; ox < frame.width; ox++) {
        const int x0 = static_cast<int>(static_cast<int64_t>(ox) * shown_width / frame.width);
        const int x1 = std::max(
            x0 + 1, static_cast<int>(static_cast<int64_t>(ox + 1) * shown_width / frame.width));
        // Each pixel to RGB first, then the average, as the desktop's
        // frame grab (`format=rgb24,scale=...:flags=area`, spec §10.30):
        // averaged while still YUV, strong colours come out differently.
        double sum_r = 0, sum_g = 0, sum_b = 0;
        for (int y = y0; y < y1; y++) {
          const BYTE* luma_row = luma + static_cast<size_t>(pitch) * y;
          const BYTE* chroma_row = chroma + static_cast<size_t>(pitch) * (y / 2);
          for (int x = x0; x < x1; x++) {
            // In steps of the format: 16 to 235 of 255, or 64 to 940 of
            // 1023, and the colour around the middle.
            const double step = ten ? 4.0 : 1.0;
            double yv = read(luma_row, x);
            double u = read(chroma_row, (x / 2) * 2) - 128.0 * step;
            double v = read(chroma_row, (x / 2) * 2 + 1) - 128.0 * step;
            if (full) {
              yv /= max_value;
              u /= max_value;
              v /= max_value;
            } else {
              yv = (yv - 16.0 * step) / (219.0 * step);
              u /= 224.0 * step;
              v /= 224.0 * step;
            }
            const double red = yv + 2.0 * (1.0 - kr) * v;
            const double blue = yv + 2.0 * (1.0 - kb) * u;
            const double green = (yv - kr * red - kb * blue) / (1.0 - kr - kb);
            sum_r += std::round(Unit(red) * 255.0);
            sum_g += std::round(Unit(green) * 255.0);
            sum_b += std::round(Unit(blue) * 255.0);
          }
        }
        const double n = static_cast<double>(y1 - y0) * (x1 - x0);
        const double r = sum_r / n / 255.0, g = sum_g / n / 255.0,
                     b = sum_b / n / 255.0;
        uint8_t* out = &frame.rgba[(static_cast<size_t>(oy) * frame.width + ox) * 4];
        auto byte = [](double value) {
          return static_cast<uint8_t>(
              std::lround(std::min(1.0, std::max(0.0, value)) * 255.0));
        };
        out[0] = byte(r);
        out[1] = byte(g);
        out[2] = byte(b);
        out[3] = 255;
      }
    }
  };
  const int workers = std::max(
      1, std::min<int>({8, static_cast<int>(std::thread::hardware_concurrency()),
                        frame.height}));
  std::vector<std::thread> threads;
  for (int w = 1; w < workers; w++) {
    threads.emplace_back(rows, frame.height * w / workers,
                         frame.height * (w + 1) / workers);
  }
  rows(0, frame.height / workers);
  for (auto& thread : threads) thread.join();
  if (staging) {
    src.gpu.context->Unmap(staging.Get(), 0);
  } else if (locked2d) {
    two->Unlock2D();
  } else {
    buffer->Unlock();
  }
  return frame;
}

// The one thread the frames are grabbed on. It keeps the last video open
// (GrabSource) and lets it go when no frame was asked for in three
// seconds, or when another video is asked for, or before an encode.
// Everything of Media Foundation it holds is made, used and let go on
// this thread.
class Grabber {
 public:
  static Grabber& Instance() {
    // Never destroyed: the thread lives as long as the app.
    static Grabber* instance = new Grabber();
    return *instance;
  }

  Frame Grab(const std::wstring& path, double seconds, int max_width,
             int max_height) {
    Request request;
    request.path = path;
    request.seconds = seconds;
    request.max_width = max_width;
    request.max_height = max_height;
    Run(&request);
    if (request.error) std::rethrow_exception(request.error);
    return std::move(request.frame);
  }

  // Lets the open video go, and waits until it is gone.
  void Drop() {
    Request request;
    request.drop = true;
    Run(&request);
  }

 private:
  struct Request {
    std::wstring path;
    double seconds = 0;
    int max_width = 0, max_height = 0;
    bool drop = false;
    bool done = false;
    Frame frame;
    std::exception_ptr error;
  };

  Grabber() { std::thread([this]() { Loop(); }).detach(); }

  void Run(Request* request) {
    std::unique_lock<std::mutex> lock(mutex_);
    queue_.push_back(request);
    wake_.notify_all();
    done_.wait(lock, [request]() { return request->done; });
  }

  void Loop() {
    // Without Media Foundation every grab is answered with why.
    std::unique_ptr<Session> session;
    std::exception_ptr broken;
    try {
      session = std::make_unique<Session>();
    } catch (...) {
      broken = std::current_exception();
    }
    std::unique_ptr<GrabSource> open;
    for (;;) {
      Request* request = nullptr;
      {
        std::unique_lock<std::mutex> lock(mutex_);
        if (!wake_.wait_for(lock, std::chrono::seconds(3),
                            [this]() { return !queue_.empty(); })) {
          lock.unlock();
          open.reset();
          continue;
        }
        request = queue_.front();
        queue_.erase(queue_.begin());
      }
      try {
        if (request->drop) {
          open.reset();
        } else if (broken) {
          std::rethrow_exception(broken);
        } else {
          if (!open || open->path != request->path ||
              open->stamp != FileStamp(request->path)) {
            open.reset();
            auto fresh = std::make_unique<GrabSource>();
            OpenGrab(request->path, fresh.get());
            open = std::move(fresh);
          }
          request->frame = GrabFrame(*open, request->seconds, request->max_width,
                                     request->max_height);
        }
      } catch (...) {
        request->error = std::current_exception();
        // A video that failed is not kept.
        open.reset();
      }
      {
        std::lock_guard<std::mutex> lock(mutex_);
        request->done = true;
      }
      done_.notify_all();
    }
  }

  std::mutex mutex_;
  std::condition_variable wake_, done_;
  std::vector<Request*> queue_;
};

}  // namespace

Frame MediaEngine::FrameAt(const std::wstring& path, double seconds,
                           int max_width, int max_height) {
  return Grabber::Instance().Grab(path, seconds, max_width, max_height);
}

// --------------------------------------------------------------- encode

EncodeResult MediaEngine::Encode(const EncodeJob& job) {
  // cancel_ is not reset here: a Stop may come before this thread has
  // started, and each encode has an engine of its own.
  progress_ = 0;
  const auto started = std::chrono::steady_clock::now();
  // The frame grabs' open video and its decoder are let go first.
  Grabber::Instance().Drop();
  Session session;
  if (job.compare) {
    throw EngineError(
        "The Windows engine writes no comparison yet; choose FFmpeg as the "
        "video engine on the Settings page");
  }
  const size_t lut_bytes =
      static_cast<size_t>(job.lut_size) * job.lut_size * job.lut_size * 3;
  for (const auto& lut : job.luts) {
    if (job.lut_size < 2 || lut.lut.size() != lut_bytes) {
      throw EngineError("A colour LUT of the wrong size");
    }
  }

  Gpu gpu;
  MakeGpu(&gpu);

  // The source.
  ComPtr<IMFAttributes> reader_attributes;
  Check(MFCreateAttributes(&reader_attributes, 2), "No attributes");
  reader_attributes->SetUnknown(MF_SOURCE_READER_D3D_MANAGER, gpu.manager.Get());
  reader_attributes->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
  ComPtr<IMFSourceReader> reader;
  Check(MFCreateSourceReaderFromURL(job.input.c_str(), reader_attributes.Get(),
                                    &reader),
        "The file could not be opened as a video");
  const Streams streams = FindStreams(reader.Get());
  if (streams.video == MAXDWORD) throw EngineError("The file has no video");
  const ClipInfo info = InfoOf(reader.Get(), streams);
  if (info.rotation != 0) {
    throw EngineError(
        "The Windows engine does not turn a video shot on its side yet; "
        "choose FFmpeg as the video engine on the Settings page");
  }
  if (info.hdr) {
    throw EngineError(
        "The Windows engine does not take HDR video yet; choose FFmpeg as "
        "the video engine on the Settings page");
  }
  Select(reader.Get(), streams, true);
  const GUID decoded = SetDecoded(reader.Get(), streams.video, info.bits);
  const bool ten_in = decoded == MFVideoFormat_P010;
  // Before anything is written: a video Windows cannot decode fails
  // here.
  const LONGLONG video_offset = FirstFrameTime(reader.Get(), streams.video);
  ComPtr<IMFMediaType> decoded_type;
  Check(reader->GetCurrentMediaType(streams.video, &decoded_type),
        "No decoded type");
  const bool full_in =
      MFGetAttributeUINT32(decoded_type.Get(), MF_MT_VIDEO_NOMINAL_RANGE,
                           MFNominalRange_16_235) == MFNominalRange_0_255;
  const UINT32 matrix = MFGetAttributeUINT32(
      streams.video_type.Get(), MF_MT_YUV_MATRIX, MFVideoTransferMatrix_Unknown);
  // A video that does not say is read as BT.601 whatever its size, as
  // ffmpeg reads it: the two engines then give the same picture.
  const bool bt601 = matrix == MFVideoTransferMatrix_BT601 ||
                     matrix == MFVideoTransferMatrix_Unknown;
  UINT32 fps_num = 30, fps_den = 1;
  MFGetAttributeRatio(streams.video_type.Get(), MF_MT_FRAME_RATE, &fps_num,
                      &fps_den);
  if (fps_num == 0 || fps_den == 0) {
    fps_num = 30;
    fps_den = 1;
  }

  // The sizes: the source as shown, the part of it worked on, and what
  // is written.
  const int source_width = Even(info.width);
  const int source_height = Even(info.height);
  if (source_width < 2 || source_height < 2) {
    throw EngineError("The video has no picture size");
  }
  int work_x = 0, work_y = 0, work_width = source_width,
      work_height = source_height;
  if (job.has_crop) {
    work_x = std::clamp(job.crop_x, 0, source_width - 2);
    work_y = std::clamp(job.crop_y, 0, source_height - 2);
    // A window that moves keeps its size wherever it starts; its place
    // is kept inside the picture at each frame.
    const bool moves = !job.crop_moves.empty();
    work_width = Even(std::clamp(job.crop_width, 2,
                                 moves ? source_width : source_width - work_x));
    work_height = Even(std::clamp(job.crop_height, 2,
                                  moves ? source_height : source_height - work_y));
  }
  const bool fit = job.fit_width > 0 && job.fit_height > 0;
  const int out_width = fit ? Even(job.fit_width) : work_width;
  const int out_height = fit ? Even(job.fit_height) : work_height;
  // Where the work picture lies in what is written: scaled to fit and
  // centred, black around it (as ffmpeg's scale and pad).
  int placed_x = 0, placed_y = 0, placed_width = out_width,
      placed_height = out_height;
  if (fit) {
    const double scale = std::min(static_cast<double>(out_width) / work_width,
                                  static_cast<double>(out_height) / work_height);
    placed_width = std::min(out_width, Even(static_cast<int>(std::lround(work_width * scale))));
    placed_height = std::min(out_height, Even(static_cast<int>(std::lround(work_height * scale))));
    placed_x = Even((out_width - placed_width) / 2);
    placed_y = Even((out_height - placed_height) / 2);
  }
  const bool smaller = placed_width < work_width || placed_height < work_height;

  // The writer. Ten bits out for a ten-bit source where the encoder
  // takes them, else eight.
  ComPtr<IMFAttributes> writer_attributes;
  Check(MFCreateAttributes(&writer_attributes, 3), "No attributes");
  writer_attributes->SetUnknown(MF_SINK_WRITER_D3D_MANAGER, gpu.manager.Get());
  writer_attributes->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
  DeleteFileW(job.output.c_str());
  // Whatever goes wrong from here on, no half-written result is left:
  // the file goes when this does, unless the encode came to its end.
  // Declared before the writer, so the writer has let the file go first.
  struct Unfinished {
    std::wstring path;
    bool keep = false;
    ~Unfinished() {
      if (!keep) DeleteFileW(path.c_str());
    }
  } unfinished{job.output};
  int64_t bitrate = job.bitrate;
  if (bitrate <= 0 && info.bitrate > 0) {
    // The source's, less for a smaller picture.
    const double share =
        std::min(1.0, static_cast<double>(out_width) * out_height /
                          (static_cast<double>(source_width) * source_height));
    bitrate = static_cast<int64_t>(info.bitrate * share);
  }
  if (bitrate <= 0) {
    bitrate = static_cast<int64_t>(out_width) * out_height * fps_num / fps_den / 9;
  }
  ComPtr<IMFSinkWriter> writer;
  DWORD video_out = 0;
  bool ten_out = ten_in && !job.h264;
  for (;;) {
    writer.Reset();
    Check(MFCreateSinkWriterFromURL(job.output.c_str(), nullptr,
                                    writer_attributes.Get(), &writer),
          "The result file could not be made");
    ComPtr<IMFMediaType> out_type;
    Check(MFCreateMediaType(&out_type), "No media type");
    out_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    out_type->SetGUID(MF_MT_SUBTYPE,
                      job.h264 ? MFVideoFormat_H264 : MFVideoFormat_HEVC);
    out_type->SetUINT32(MF_MT_AVG_BITRATE, static_cast<UINT32>(bitrate));
    out_type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    MFSetAttributeSize(out_type.Get(), MF_MT_FRAME_SIZE, out_width, out_height);
    MFSetAttributeRatio(out_type.Get(), MF_MT_FRAME_RATE, fps_num, fps_den);
    MFSetAttributeRatio(out_type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
    out_type->SetUINT32(MF_MT_MPEG2_PROFILE,
                        job.h264 ? static_cast<UINT32>(eAVEncH264VProfile_High)
                                 : static_cast<UINT32>(
                                       ten_out ? eAVEncH265VProfile_Main_420_10
                                               : eAVEncH265VProfile_Main_420_8));
    SetVideoTags(out_type.Get());
    HRESULT hr = writer->AddStream(out_type.Get(), &video_out);
    if (SUCCEEDED(hr)) {
      ComPtr<IMFMediaType> in_type;
      Check(MFCreateMediaType(&in_type), "No media type");
      in_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      in_type->SetGUID(MF_MT_SUBTYPE,
                       ten_out ? MFVideoFormat_P010 : MFVideoFormat_NV12);
      in_type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      MFSetAttributeSize(in_type.Get(), MF_MT_FRAME_SIZE, out_width, out_height);
      MFSetAttributeRatio(in_type.Get(), MF_MT_FRAME_RATE, fps_num, fps_den);
      MFSetAttributeRatio(in_type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
      SetVideoTags(in_type.Get());
      // The asked bitrate held (owner, 2026-12-02, 0.2 fixing FIX13): with
      // an average alone Intel's encoder wrote 75 % and 54 % of it. A
      // constant rate is asked of the encoder; one that refuses it is
      // set up as before. Not for a copy for sharing, whose bitrate is a
      // most.
      ComPtr<IMFAttributes> held;
      if (!job.h264 && SUCCEEDED(MFCreateAttributes(&held, 2))) {
        held->SetUINT32(CODECAPI_AVEncCommonRateControlMode,
                        eAVEncCommonRateControlMode_CBR);
        held->SetUINT32(CODECAPI_AVEncCommonMeanBitRate,
                        static_cast<UINT32>(bitrate));
      }
      hr = writer->SetInputMediaType(video_out, in_type.Get(), held.Get());
      if (FAILED(hr) && held) {
        hr = writer->SetInputMediaType(video_out, in_type.Get(), nullptr);
      }
    }
    if (SUCCEEDED(hr)) break;
    if (!ten_out) {
      Check(hr, job.h264 ? "Windows has no H.264 encoder for this video"
                         : "Windows has no HEVC encoder for this video (the "
                           "HEVC Video Extensions may be missing)");
    }
    // No encoder here takes ten bits: eight then.
    ten_out = false;
  }

  // The sound: as it is when it is AAC, else encoded as AAC.
  DWORD audio_out = MAXDWORD;
  // Sony's sound in an MP4 ('ipcm', 16-bit PCM) is read from the file by
  // the engine itself (RawPcm) and encoded as AAC.
  bool raw_pcm = false;
  RawPcm raw;
  UINT32 raw_rate = 0, raw_channels = 0;
  if (streams.audio != MAXDWORD) {
    GUID sub = {};
    streams.audio_type->GetGUID(MF_MT_SUBTYPE, &sub);
    HRESULT hr = E_FAIL;
    const UINT32 native_bits = MFGetAttributeUINT32(
        streams.audio_type.Get(), MF_MT_AUDIO_BITS_PER_SAMPLE, 0);
    if (sub.Data1 == 0x6970636d /* 'ipcm' */ && native_bits == 16 &&
        raw.Open(job.input)) {
      raw_rate = raw.rate;
      raw_channels = raw.channels;
      reader->SetStreamSelection(streams.audio, FALSE);
      ComPtr<IMFMediaType> pcm;
      Check(MFCreateMediaType(&pcm), "No media type");
      pcm->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
      pcm->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
      pcm->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
      pcm->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, raw_rate);
      pcm->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, raw_channels);
      pcm->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, raw_channels * 2);
      pcm->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND,
                     raw_rate * raw_channels * 2);
      pcm->SetUINT32(MF_MT_ALL_SAMPLES_INDEPENDENT, TRUE);
      ComPtr<IMFMediaType> aac;
      Check(MFCreateMediaType(&aac), "No media type");
      aac->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
      aac->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
      aac->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
      aac->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, raw_rate);
      aac->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, raw_channels);
      aac->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 24000);
      aac->SetUINT32(MF_MT_AAC_PAYLOAD_TYPE, 0);
      hr = writer->AddStream(aac.Get(), &audio_out);
      if (SUCCEEDED(hr)) {
        hr = writer->SetInputMediaType(audio_out, pcm.Get(), nullptr);
      }
      raw_pcm = SUCCEEDED(hr);
    } else if (sub == MFAudioFormat_AAC) {
      hr = writer->AddStream(streams.audio_type.Get(), &audio_out);
      if (SUCCEEDED(hr)) {
        hr = writer->SetInputMediaType(audio_out, streams.audio_type.Get(), nullptr);
      }
    } else {
      // The sound decoded and encoded again as AAC, at its own rate and
      // channels (the AAC encoder takes 44.1 and 48 kHz, one or two
      // channels).
      const UINT32 rate = MFGetAttributeUINT32(
          streams.audio_type.Get(), MF_MT_AUDIO_SAMPLES_PER_SECOND, 48000);
      const UINT32 channels = MFGetAttributeUINT32(
          streams.audio_type.Get(), MF_MT_AUDIO_NUM_CHANNELS, 2);
      ComPtr<IMFMediaType> pcm;
      Check(MFCreateMediaType(&pcm), "No media type");
      pcm->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
      pcm->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
      pcm->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
      pcm->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
      pcm->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, channels);
      pcm->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, channels * 2);
      pcm->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, rate * channels * 2);
      pcm->SetUINT32(MF_MT_ALL_SAMPLES_INDEPENDENT, TRUE);
      hr = reader->SetCurrentMediaType(streams.audio, nullptr, pcm.Get());
      ComPtr<IMFMediaType> pcm_full;
      if (SUCCEEDED(hr)) hr = reader->GetCurrentMediaType(streams.audio, &pcm_full);
      if (SUCCEEDED(hr)) {
        ComPtr<IMFMediaType> aac;
        Check(MFCreateMediaType(&aac), "No media type");
        aac->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        aac->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
        aac->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        aac->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
        aac->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, channels);
        aac->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 24000);
        aac->SetUINT32(MF_MT_AAC_PAYLOAD_TYPE, 0);
        hr = writer->AddStream(aac.Get(), &audio_out);
        if (SUCCEEDED(hr)) {
          hr = writer->SetInputMediaType(audio_out, pcm_full.Get(), nullptr);
        }
      }
    }
    if (FAILED(hr)) {
      // A video without its sound is not what was asked for.
      throw EngineError("The video's sound could not be taken along (" +
                        Hex(hr) + ")");
    }
  }
  Check(writer->BeginWriting(), "The encoder could not be started");

  EncodeResult result;
  result.mime = job.h264 ? "video/avc" : "video/hevc";
  {
    ComPtr<IMFSinkWriterEx> extended;
    ComPtr<IMFTransform> encoder;
    GUID category = {};
    if (SUCCEEDED(writer.As(&extended))) {
      // The last transform of the stream is the encoder.
      for (DWORD i = 0;; i++) {
        ComPtr<IMFTransform> transform;
        if (FAILED(extended->GetTransformForStream(video_out, i, &category,
                                                   &transform))) {
          break;
        }
        if (category == MFT_CATEGORY_VIDEO_ENCODER) encoder = transform;
      }
    }
    ComPtr<IMFAttributes> attributes;
    WCHAR name[256] = L"";
    if (encoder && SUCCEEDED(encoder->GetAttributes(&attributes)) &&
        SUCCEEDED(attributes->GetString(MFT_FRIENDLY_NAME_Attribute, name, 256,
                                        nullptr))) {
      result.encoder = Narrow(name);
    }
    if (result.encoder.empty()) {
      result.encoder = job.h264 ? "Media Foundation H.264" : "Media Foundation HEVC";
    }
    result.encoder += ten_out ? ", 10-bit" : ", 8-bit";
  }

  // The graphics side.
  ID3D11Device* device = gpu.device.Get();
  ID3D11DeviceContext* context = gpu.context.Get();
  const DXGI_FORMAT in_format = ten_in ? DXGI_FORMAT_P010 : DXGI_FORMAT_NV12;
  const DXGI_FORMAT in_luma = ten_in ? DXGI_FORMAT_R16_UNORM : DXGI_FORMAT_R8_UNORM;
  const DXGI_FORMAT in_chroma =
      ten_in ? DXGI_FORMAT_R16G16_UNORM : DXGI_FORMAT_R8G8_UNORM;
  const DXGI_FORMAT out_format = ten_out ? DXGI_FORMAT_P010 : DXGI_FORMAT_NV12;
  const DXGI_FORMAT out_luma = ten_out ? DXGI_FORMAT_R16_UNORM : DXGI_FORMAT_R8_UNORM;
  const DXGI_FORMAT out_chroma =
      ten_out ? DXGI_FORMAT_R16G16_UNORM : DXGI_FORMAT_R8G8_UNORM;

  ComPtr<ID3D11VertexShader> vertex_shader;
  ComPtr<ID3D11PixelShader> grade_shader, layer_shader, out_y_shader, out_uv_shader;
  {
    auto blob = Compile("vs", "vs_5_0");
    Check(device->CreateVertexShader(blob->GetBufferPointer(),
                                     blob->GetBufferSize(), nullptr,
                                     &vertex_shader),
          "No vertex shader");
    const struct {
      const char* entry;
      ComPtr<ID3D11PixelShader>* shader;
    } pixel[] = {{"psGrade", &grade_shader},
                 {"psLayer", &layer_shader},
                 {"psOutY", &out_y_shader},
                 {"psOutUV", &out_uv_shader}};
    for (const auto& p : pixel) {
      auto code = Compile(p.entry, "ps_5_0");
      Check(device->CreatePixelShader(code->GetBufferPointer(),
                                      code->GetBufferSize(), nullptr,
                                      p.shader->GetAddressOf()),
            "No pixel shader");
    }
  }
  ComPtr<ID3D11SamplerState> sampler;
  {
    D3D11_SAMPLER_DESC desc = {};
    desc.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    desc.AddressU = desc.AddressV = desc.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    desc.MaxLOD = D3D11_FLOAT32_MAX;
    Check(device->CreateSamplerState(&desc, &sampler), "No sampler");
  }
  ComPtr<ID3D11BlendState> blend;
  {
    D3D11_BLEND_DESC desc = {};
    desc.RenderTarget[0].BlendEnable = TRUE;
    desc.RenderTarget[0].SrcBlend = D3D11_BLEND_SRC_ALPHA;
    desc.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
    desc.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
    desc.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
    desc.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_ONE;
    desc.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
    desc.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    Check(device->CreateBlendState(&desc, &blend), "No blend state");
  }
  ComPtr<ID3D11RasterizerState> raster;
  {
    D3D11_RASTERIZER_DESC desc = {};
    desc.FillMode = D3D11_FILL_SOLID;
    desc.CullMode = D3D11_CULL_NONE;
    desc.DepthClipEnable = FALSE;
    Check(device->CreateRasterizerState(&desc, &raster), "No rasterizer state");
  }
  ComPtr<ID3D11Buffer> constant_buffer;
  {
    D3D11_BUFFER_DESC desc = {};
    desc.ByteWidth = sizeof(FrameConstants);
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    Check(device->CreateBuffer(&desc, nullptr, &constant_buffer), "No constants");
  }

  // The decoded frame copied to where a shader can read it (the
  // decoder's own textures are for decoding only).
  ComPtr<ID3D11Texture2D> source;
  ComPtr<ID3D11ShaderResourceView> source_y, source_uv;
  {
    D3D11_TEXTURE2D_DESC desc = {};
    desc.Width = source_width;
    desc.Height = source_height;
    desc.MipLevels = 1;
    desc.ArraySize = 1;
    desc.Format = in_format;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    Check(device->CreateTexture2D(&desc, nullptr, &source), "No source texture");
    D3D11_SHADER_RESOURCE_VIEW_DESC view = {};
    view.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
    view.Texture2D.MipLevels = 1;
    view.Format = in_luma;
    Check(device->CreateShaderResourceView(source.Get(), &view, &source_y),
          "No source view");
    view.Format = in_chroma;
    Check(device->CreateShaderResourceView(source.Get(), &view, &source_uv),
          "No source view");
  }
  // The work picture: RGB, 16 bits a channel, with smaller copies of
  // itself when it is written smaller.
  ComPtr<ID3D11Texture2D> work;
  ComPtr<ID3D11ShaderResourceView> work_view;
  ComPtr<ID3D11RenderTargetView> work_target;
  {
    D3D11_TEXTURE2D_DESC desc = {};
    desc.Width = work_width;
    desc.Height = work_height;
    desc.MipLevels = smaller ? 0 : 1;
    desc.ArraySize = 1;
    desc.Format = DXGI_FORMAT_R16G16B16A16_UNORM;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    desc.MiscFlags = smaller ? D3D11_RESOURCE_MISC_GENERATE_MIPS : 0;
    Check(device->CreateTexture2D(&desc, nullptr, &work), "No work texture");
    Check(device->CreateShaderResourceView(work.Get(), nullptr, &work_view),
          "No work view");
    D3D11_RENDER_TARGET_VIEW_DESC target = {};
    target.Format = desc.Format;
    target.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2D;
    Check(device->CreateRenderTargetView(work.Get(), &target, &work_target),
          "No work target");
  }
  // What the encoder reads.
  const int pool_size = 16;
  ComPtr<Pool> pool = Microsoft::WRL::Make<Pool>();
  pool->Init(pool_size);
  std::vector<ComPtr<ID3D11Texture2D>> targets(pool_size);
  std::vector<ComPtr<ID3D11RenderTargetView>> target_y(pool_size),
      target_uv(pool_size);
  for (int i = 0; i < pool_size; i++) {
    D3D11_TEXTURE2D_DESC desc = {};
    desc.Width = out_width;
    desc.Height = out_height;
    desc.MipLevels = 1;
    desc.ArraySize = 1;
    desc.Format = out_format;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    Check(device->CreateTexture2D(&desc, nullptr, &targets[i]),
          "No output texture");
    D3D11_RENDER_TARGET_VIEW_DESC view = {};
    view.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2D;
    view.Format = out_luma;
    Check(device->CreateRenderTargetView(targets[i].Get(), &view, &target_y[i]),
          "No output target");
    view.Format = out_chroma;
    Check(device->CreateRenderTargetView(targets[i].Get(), &view, &target_uv[i]),
          "No output target");
  }

  FrameConstants constants;
  constants.lut_size = static_cast<float>(job.lut_size);
  constants.has_lut = job.luts.empty() ? 0.0f : 1.0f;
  Ranges(ten_in, full_in, &constants.in_y_off, &constants.in_y_range,
         &constants.in_c_off, &constants.in_c_range);
  constants.in_kr = bt601 ? 0.299f : 0.2126f;
  constants.in_kb = bt601 ? 0.114f : 0.0722f;
  constants.uv_offset[0] = static_cast<float>(work_x) / source_width;
  constants.uv_offset[1] = static_cast<float>(work_y) / source_height;
  constants.uv_scale[0] = static_cast<float>(work_width) / source_width;
  constants.uv_scale[1] = static_cast<float>(work_height) / source_height;
  Ranges(ten_out, false, &constants.out_y_off, &constants.out_y_range,
         &constants.out_c_off, &constants.out_c_range);
  const float black_y[4] = {constants.out_y_off, 0, 0, 0};
  const float black_uv[4] = {constants.out_c_off, constants.out_c_off, 0, 0};

  // The tables and the layers' pictures are made when their time comes
  // and one of each kept (two tables while one fades into the next).
  std::vector<double> lut_starts;
  for (const auto& lut : job.luts) lut_starts.push_back(lut.seconds);
  int lut_a_index = -1, lut_b_index = -1;
  ComPtr<ID3D11ShaderResourceView> lut_a, lut_b;
  std::vector<int> picture_shown(job.layers.size(), -1);
  std::vector<Picture> pictures(job.layers.size());

  const LONGLONG base = job.has_part ? static_cast<LONGLONG>(job.start * 1e7) : 0;
  const LONGLONG stop = job.has_part ? static_cast<LONGLONG>(job.end * 1e7)
                                     : std::numeric_limits<LONGLONG>::max();
  const double span_seconds =
      job.has_part ? std::max(0.001, job.end - job.start)
                   : std::max(0.001, info.duration_ms / 1000.0);
  // The picture's times count from its first frame's.
  const LONGLONG video_base = base + video_offset;
  const LONGLONG video_stop =
      job.has_part ? stop + video_offset : std::numeric_limits<LONGLONG>::max();
  if (base > 0) Seek(reader.Get(), job.start);
  const LONGLONG frame_duration = 10000000LL * fps_den / fps_num;

  bool video_done = false;
  bool audio_done = audio_out == MAXDWORD;
  int frames = 0;
  // The raw sound: written a piece at a time, up to `until` seconds of
  // the result.
  int64_t sound_at = static_cast<int64_t>(
      (job.has_part ? job.start : 0.0) * (raw_pcm ? raw.rate : 1));
  const int64_t sound_from = sound_at;
  std::vector<uint8_t> piece_bytes;
  auto write_sound = [&](double until) {
    if (!raw_pcm) return;
    const int64_t want = sound_from + static_cast<int64_t>(until * raw.rate);
    while (sound_at < want) {
      const int64_t count =
          raw.Read(sound_at, std::min<int64_t>(want - sound_at, raw.rate / 5),
                   &piece_bytes);
      if (count <= 0) return;
      const DWORD size = static_cast<DWORD>(piece_bytes.size());
      ComPtr<IMFMediaBuffer> buffer;
      Check(MFCreateMemoryBuffer(size, &buffer), "No sound buffer");
      BYTE* data = nullptr;
      Check(buffer->Lock(&data, nullptr, nullptr), "No sound buffer");
      memcpy(data, piece_bytes.data(), size);
      buffer->Unlock();
      buffer->SetCurrentLength(size);
      ComPtr<IMFSample> piece;
      Check(MFCreateSample(&piece), "No sound sample");
      piece->AddBuffer(buffer.Get());
      piece->SetSampleTime((sound_at - sound_from) * 10000000LL / raw.rate);
      piece->SetSampleDuration(count * 10000000LL / raw.rate);
      Check(writer->WriteSample(audio_out, piece.Get()),
            "The sound could not be written");
      sound_at += count;
    }
  };
  if (raw_pcm) audio_done = true;
  try {
    while (!video_done || !audio_done) {
      if (cancel_) throw EngineCancelled();
      DWORD actual = 0, flags = 0;
      LONGLONG time = 0;
      ComPtr<IMFSample> sample;
      HRESULT hr = reader->ReadSample(
          static_cast<DWORD>(MF_SOURCE_READER_ANY_STREAM), 0, &actual, &flags,
          &time, &sample);
      if (FAILED(hr)) {
        if (frames == 0) throw EngineError(kUndecodable);
        Check(hr, "The video could not be read to its end");
      }
      const bool is_video = actual == streams.video;
      if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
        if (is_video) {
          video_done = true;
        } else {
          audio_done = true;
        }
        continue;
      }
      if (!sample) continue;
      if (!is_video) {
        if (actual != streams.audio || audio_done) continue;
        if (time >= stop) {
          audio_done = true;
          reader->SetStreamSelection(streams.audio, FALSE);
          continue;
        }
        if (time < base) continue;
        sample->SetSampleTime(time - base);
        Check(writer->WriteSample(audio_out, sample.Get()),
              "The sound could not be written");
        continue;
      }
      if (video_done) continue;
      if (time >= video_stop) {
        video_done = true;
        reader->SetStreamSelection(streams.video, FALSE);
        continue;
      }
      if (time < video_base) continue;
      const double seconds = (time - video_base) / 1e7;

      // The decoded frame to the source texture.
      ComPtr<IMFMediaBuffer> buffer;
      Check(sample->GetBufferByIndex(0, &buffer), "No frame buffer");
      ComPtr<IMFDXGIBuffer> dxgi;
      if (FAILED(buffer.As(&dxgi))) {
        throw EngineError(
            "This video is decoded by the processor, which the Windows "
            "engine does not take yet; choose FFmpeg as the video engine on "
            "the Settings page");
      }
      ComPtr<ID3D11Texture2D> decoded_texture;
      UINT subresource = 0;
      Check(dxgi->GetResource(IID_PPV_ARGS(&decoded_texture)), "No frame texture");
      Check(dxgi->GetSubresourceIndex(&subresource), "No frame texture index");
      const D3D11_BOX box = {0, 0, 0, static_cast<UINT>(source_width),
                             static_cast<UINT>(source_height), 1};
      context->CopySubresourceRegion(source.Get(), 0, 0, 0, 0,
                                     decoded_texture.Get(), subresource, &box);

      // The table of this frame, and how far it has turned into the next.
      constants.mix = 0;
      if (!job.luts.empty()) {
        const int index = IndexAt(lut_starts, seconds);
        float mix = 0;
        if (job.lut_fade > 0 && index + 1 < static_cast<int>(job.luts.size())) {
          const double end = job.luts[index + 1].seconds;
          const double start = std::max(end - job.lut_fade, job.luts[index].seconds);
          if (seconds > start && end > start) {
            mix = static_cast<float>((seconds - start) / (end - start));
          }
        }
        if (lut_a_index != index) {
          if (lut_b_index == index) {
            lut_a = lut_b;
          } else {
            lut_a = LutTexture(device, job.luts[index].lut, job.lut_size);
          }
          lut_a_index = index;
          lut_b.Reset();
          lut_b_index = -1;
        }
        if (mix > 0 && lut_b_index != index + 1) {
          lut_b = LutTexture(device, job.luts[index + 1].lut, job.lut_size);
          lut_b_index = index + 1;
        }
        constants.mix = mix;
      }
      if (!job.crop_moves.empty()) {
        // The window where its way has it at this frame's time, kept
        // inside the picture; its size as set.
        const auto [cx, cy] = CropCornerAt(job.crop_moves, seconds);
        const double x = std::clamp(cx, 0.0, double(source_width - work_width));
        const double y = std::clamp(cy, 0.0, double(source_height - work_height));
        constants.uv_offset[0] = static_cast<float>(x / source_width);
        constants.uv_offset[1] = static_cast<float>(y / source_height);
      }
      context->UpdateSubresource(constant_buffer.Get(), 0, nullptr, &constants,
                                 0, 0);

      context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
      context->IASetInputLayout(nullptr);
      context->VSSetShader(vertex_shader.Get(), nullptr, 0);
      context->RSSetState(raster.Get());
      context->PSSetSamplers(0, 1, sampler.GetAddressOf());
      context->PSSetConstantBuffers(0, 1, constant_buffer.GetAddressOf());

      // 1. The frame through the tables into the work picture.
      ID3D11ShaderResourceView* none[5] = {};
      context->PSSetShaderResources(0, 5, none);
      D3D11_VIEWPORT viewport = {0, 0, static_cast<float>(work_width),
                                 static_cast<float>(work_height), 0, 1};
      context->RSSetViewports(1, &viewport);
      context->OMSetBlendState(nullptr, nullptr, 0xffffffff);
      context->OMSetRenderTargets(1, work_target.GetAddressOf(), nullptr);
      ID3D11ShaderResourceView* grade_views[4] = {
          source_y.Get(), source_uv.Get(), lut_a.Get(),
          lut_b ? lut_b.Get() : lut_a.Get()};
      context->PSSetShaderResources(0, 4, grade_views);
      context->PSSetShader(grade_shader.Get(), nullptr, 0);
      context->Draw(3, 0);

      // 2. The layers' pictures over it, each with its top-left corner
      // at its place.
      for (size_t n = 0; n < job.layers.size(); n++) {
        const Layer& layer = job.layers[n];
        if (layer.pictures.empty()) continue;
        std::vector<double> starts;
        for (const auto& picture : layer.pictures) starts.push_back(picture.seconds);
        const int index = IndexAt(starts, seconds);
        if (picture_shown[n] != index) {
          pictures[n] = LoadPicture(device, layer.pictures[index].path);
          picture_shown[n] = index;
        }
        const Picture& picture = pictures[n];
        D3D11_VIEWPORT at = {static_cast<float>(layer.x),
                             static_cast<float>(layer.y),
                             static_cast<float>(picture.width),
                             static_cast<float>(picture.height), 0, 1};
        context->RSSetViewports(1, &at);
        context->OMSetBlendState(blend.Get(), nullptr, 0xffffffff);
        ID3D11ShaderResourceView* view = picture.view.Get();
        context->PSSetShaderResources(4, 1, &view);
        context->PSSetShader(layer_shader.Get(), nullptr, 0);
        context->Draw(3, 0);
      }
      context->OMSetBlendState(nullptr, nullptr, 0xffffffff);
      ID3D11RenderTargetView* no_target = nullptr;
      context->OMSetRenderTargets(1, &no_target, nullptr);
      if (smaller) context->GenerateMips(work_view.Get());

      // 3. The work picture to the encoder's two planes.
      const int slot = pool->Take(cancel_);
      if (slot == -2) {
        throw EngineError(
            "The encoder took no more frames; choose FFmpeg as the video "
            "engine on the Settings page");
      }
      if (slot < 0) throw EngineCancelled();
      ID3D11ShaderResourceView* out_view = work_view.Get();
      context->PSSetShaderResources(0, 5, none);
      context->PSSetShaderResources(4, 1, &out_view);
      if (fit) context->ClearRenderTargetView(target_y[slot].Get(), black_y);
      D3D11_VIEWPORT luma_at = {static_cast<float>(placed_x),
                                static_cast<float>(placed_y),
                                static_cast<float>(placed_width),
                                static_cast<float>(placed_height), 0, 1};
      context->RSSetViewports(1, &luma_at);
      context->OMSetRenderTargets(1, target_y[slot].GetAddressOf(), nullptr);
      context->PSSetShader(out_y_shader.Get(), nullptr, 0);
      context->Draw(3, 0);
      if (fit) context->ClearRenderTargetView(target_uv[slot].Get(), black_uv);
      D3D11_VIEWPORT chroma_at = {static_cast<float>(placed_x / 2),
                                  static_cast<float>(placed_y / 2),
                                  static_cast<float>(placed_width / 2),
                                  static_cast<float>(placed_height / 2), 0, 1};
      context->RSSetViewports(1, &chroma_at);
      context->OMSetRenderTargets(1, target_uv[slot].GetAddressOf(), nullptr);
      context->PSSetShader(out_uv_shader.Get(), nullptr, 0);
      context->Draw(3, 0);
      context->OMSetRenderTargets(1, &no_target, nullptr);
      context->PSSetShaderResources(0, 5, none);

      // To the encoder; the texture is free again when the sample is.
      ComPtr<IMFMediaBuffer> out_buffer;
      Check(MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D),
                                      targets[slot].Get(), 0, FALSE, &out_buffer),
            "No output buffer");
      ComPtr<IMF2DBuffer> two;
      DWORD length = 0;
      if (SUCCEEDED(out_buffer.As(&two)) &&
          SUCCEEDED(two->GetContiguousLength(&length))) {
        out_buffer->SetCurrentLength(length);
      }
      ComPtr<IMFSample> out_sample;
      ComPtr<IMFTrackedSample> tracked;
      Check(MFCreateTrackedSample(&tracked), "No output sample");
      Check(tracked.As(&out_sample), "No output sample");
      out_sample->SetUINT32(kSlotAttribute, static_cast<UINT32>(slot));
      Check(tracked->SetAllocator(pool.Get(), nullptr), "No output sample");
      Check(out_sample->AddBuffer(out_buffer.Get()), "No output sample");
      out_sample->SetSampleTime(time - video_base);
      LONGLONG duration = 0;
      if (FAILED(sample->GetSampleDuration(&duration)) || duration <= 0) {
        duration = frame_duration;
      }
      out_sample->SetSampleDuration(duration);
      Check(writer->WriteSample(video_out, out_sample.Get()),
            "A frame could not be written");
      frames++;
      // The sound keeps a little ahead of the picture.
      write_sound(std::min(span_seconds, seconds + 0.5));
      progress_ = std::clamp(static_cast<int>(seconds / span_seconds * 100), 0, 99);
    }
    if (frames == 0) throw EngineError("The video has no frames in that part");
    write_sound(span_seconds);
    Check(writer->Finalize(), "The result file could not be finished");
  } catch (...) {
    writer.Reset();
    DeleteFileW(job.output.c_str());
    throw;
  }
  writer.Reset();
  unfinished.keep = true;
  progress_ = 100;

  WIN32_FILE_ATTRIBUTE_DATA file = {};
  if (GetFileAttributesExW(job.output.c_str(), GetFileExInfoStandard, &file)) {
    result.bytes = (static_cast<int64_t>(file.nFileSizeHigh) << 32) |
                   file.nFileSizeLow;
  }
  result.ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                  std::chrono::steady_clock::now() - started)
                  .count();
  return result;
}

}  // namespace uwmedia
