#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <utility>
#include <vector>

#include "platform.h"

namespace {

bool find_device(DWORD index, DISPLAY_DEVICEW* device) {
  *device = {};
  device->cb = sizeof(*device);
  return EnumDisplayDevicesW(nullptr, index, device, 0) != 0;
}

// Where a screen is and how large, in physical pixels whatever the calling
// thread's DPI awareness. False for one that is not part of the desktop, which
// can still have a mode.
bool current_mode(const DISPLAY_DEVICEW& device, DEVMODEW* mode) {
  *mode = {};
  mode->dmSize = sizeof(*mode);
  return (device.StateFlags & DISPLAY_DEVICE_ACTIVE) != 0 &&
         EnumDisplaySettingsExW(device.DeviceName, ENUM_CURRENT_SETTINGS, mode, 0) != 0;
}

}  // namespace

namespace mc {

bool platform_supported() { return true; }

// Windows asks for nothing at runtime: the user's privacy settings decide
// whether the microphone and camera deliver anything.
int permission(int kind) {
  return kind >= MC_PERMISSION_MICROPHONE && kind <= MC_PERMISSION_INPUT
             ? MC_PERMISSION_GRANTED
             : MC_PERMISSION_UNSUPPORTED;
}

void request_permission(int kind, std::function<void(bool)> done) {
  done(permission(kind) == MC_PERMISSION_GRANTED);
}

void open_permission_settings(int kind) {
  const wchar_t* page = nullptr;
  if (kind == MC_PERMISSION_MICROPHONE) page = L"ms-settings:privacy-microphone";
  if (kind == MC_PERMISSION_CAMERA) page = L"ms-settings:privacy-webcam";
  if (page != nullptr) ShellExecuteW(nullptr, L"open", page, nullptr, nullptr, SW_SHOWNORMAL);
}

int displays(mc_display* out, int capacity) {
  int written = 0;
  for (DWORD index = 0; written < capacity; index++) {
    DISPLAY_DEVICEW device;
    if (!find_device(index, &device)) break;
    DEVMODEW mode;
    if (!current_mode(device, &mode)) continue;
    mc_display& display = out[written++];
    display = {};
    // A device keeps its index while other screens come and go.
    display.id = index;
    display.x = mode.dmPosition.x;
    display.y = mode.dmPosition.y;
    display.width = mode.dmPelsWidth;
    display.height = mode.dmPelsHeight;
    display.pixel_width = static_cast<int32_t>(mode.dmPelsWidth);
    display.pixel_height = static_cast<int32_t>(mode.dmPelsHeight);
    display.primary = (device.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) != 0 ? 1 : 0;
  }
  return written;
}

// ---- screen capture ----

namespace {

// One output row, each pixel blended from the four source pixels around it. At
// half size, which is what a 4K screen gets, that is their exact average.
class RowScaler {
 public:
  RowScaler(int source_width, int source_height, int width, int height)
      : source_height_(source_height), height_(height), columns_(width), row_(width * 4) {
    for (int x = 0; x < width; x++) {
      columns_[x] = sample(x, width, source_width);
      columns_[x].first *= 4;
      columns_[x].second *= 4;
    }
  }

  const uint8_t* row(const uint8_t* pixels, size_t stride, int y) {
    const Sample at = sample(y, height_, source_height_);
    const uint8_t* above = pixels + at.first * stride;
    const uint8_t* below = pixels + at.second * stride;
    uint8_t* out = row_.data();
    for (const Sample& column : columns_) {
      for (int channel = 0; channel < 3; channel++) {
        const int top = above[column.first + channel] * (256 - column.weight) +
                        above[column.second + channel] * column.weight;
        const int bottom = below[column.first + channel] * (256 - column.weight) +
                           below[column.second + channel] * column.weight;
        out[channel] =
            static_cast<uint8_t>((top * (256 - at.weight) + bottom * at.weight) >> 16);
      }
      out += 4;
    }
    return row_.data();
  }

 private:
  struct Sample {
    int first;
    int second;
    int weight;  // of `second`, out of 256
  };

  static Sample sample(int index, int size, int source_size) {
    const double at = std::max(0.0, (index + 0.5) * source_size / size - 0.5);
    const int first = std::min(static_cast<int>(at), source_size - 1);
    return {first, std::min(first + 1, source_size - 1),
            static_cast<int>((at - first) * 256)};
  }

  int source_height_;
  int height_;
  std::vector<Sample> columns_;
  std::vector<uint8_t> row_;
};

// Limited-range BT.601, the counterpart of the engine code's i420_to_rgba.
// `width` and `height` are even.
void bgra_to_i420(const uint8_t* pixels, int source_width, int source_height, int width,
                  int height, uint8_t* out) {
  const size_t stride = static_cast<size_t>(source_width) * 4;
  const bool scaled = source_width != width || source_height != height;
  RowScaler scaler(source_width, source_height, width, height);
  std::vector<uint8_t> upper(static_cast<size_t>(width) * 4);
  uint8_t* luma = out;
  uint8_t* u = out + static_cast<size_t>(width) * height;
  uint8_t* v = u + static_cast<size_t>(width / 2) * (height / 2);
  for (int y = 0; y < height; y++) {
    const uint8_t* row = scaled ? scaler.row(pixels, stride, y) : pixels + y * stride;
    for (int x = 0; x < width; x++) {
      const uint8_t* p = row + x * 4;
      luma[x] = static_cast<uint8_t>((25 * p[0] + 129 * p[1] + 66 * p[2] + 4224) >> 8);
    }
    luma += width;
    if (y % 2 == 0) {
      std::copy(row, row + upper.size(), upper.begin());
      continue;
    }
    for (int x = 0; x < width / 2; x++) {
      const uint8_t* a = upper.data() + x * 8;
      const uint8_t* b = row + x * 8;
      const int blue = a[0] + a[4] + b[0] + b[4];
      const int green = a[1] + a[5] + b[1] + b[5];
      const int red = a[2] + a[6] + b[2] + b[6];
      *u++ = static_cast<uint8_t>((112 * blue - 74 * green - 38 * red + 131584) >> 10);
      *v++ = static_cast<uint8_t>((112 * red - 94 * green - 18 * blue + 131584) >> 10);
    }
  }
}

// ntgcalls cannot share a screen on Windows: it asks WebRTC for its generic
// capturer, which only exists on macOS and for PipeWire. This copies the desktop
// with GDI, WebRTC's own default here, and draws the pointer, which is never
// part of the desktop's picture.
class GdiScreenCapture final : public ScreenCapture {
 public:
  GdiScreenCapture(DWORD index, std::wstring name, int width, int height, int fps,
                   ScreenFrame on_frame, std::function<void()> on_ended)
      : index_(index),
        name_(std::move(name)),
        width_(width),
        height_(height),
        fps_(fps),
        on_frame_(std::move(on_frame)),
        on_ended_(std::move(on_ended)),
        frame_(static_cast<size_t>(width) * height * 3 / 2),
        thread_([this] { run(); }) {}

  ~GdiScreenCapture() override {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      stopping_ = true;
    }
    stop_.notify_one();
    thread_.join();
  }

 private:
  void run() {
    memory_ = CreateCompatibleDC(nullptr);
    bool captured = false;
    int missing = 0;
    auto next = std::chrono::steady_clock::now();
    for (;;) {
      DISPLAY_DEVICEW device;
      DEVMODEW mode;
      if (find_device(index_, &device) && name_ == device.DeviceName &&
          current_mode(device, &mode)) {
        missing = 0;
        // The lock screen and elevation prompts are on a desktop this process may
        // not read. The last picture stays until the user's own desktop is back.
        captured = capture(mode) || captured;
        if (captured) on_frame_(frame_.data(), width_, height_);
      } else if (++missing > 3 * fps_) {
        // A screen disappears for a moment while it changes its mode.
        on_ended_();
        break;
      }
      next = std::max(next + std::chrono::microseconds(1000000 / fps_),
                      std::chrono::steady_clock::now());
      std::unique_lock<std::mutex> lock(mutex_);
      if (stop_.wait_until(lock, next, [this] { return stopping_; })) break;
    }
    DeleteDC(memory_);
    if (bitmap_ != nullptr) DeleteObject(bitmap_);
  }

  bool capture(const DEVMODEW& mode) {
    const int width = static_cast<int>(mode.dmPelsWidth);
    const int height = static_cast<int>(mode.dmPelsHeight);
    if (!resize(width, height)) return false;
    const HDC desktop = GetDC(nullptr);
    if (desktop == nullptr) return false;
    // Without CAPTUREBLT, layered windows can be missing.
    const bool copied = BitBlt(memory_, 0, 0, width, height, desktop, mode.dmPosition.x,
                               mode.dmPosition.y, SRCCOPY | CAPTUREBLT) != 0;
    ReleaseDC(nullptr, desktop);
    if (!copied) return false;
    draw_pointer(mode.dmPosition.x, mode.dmPosition.y);
    GdiFlush();
    bgra_to_i420(pixels_, width, height, width_, height_, frame_.data());
    return true;
  }

  bool resize(int width, int height) {
    if (bitmap_ != nullptr && width == bitmap_width_ && height == bitmap_height_) return true;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(info.bmiHeader);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;  // top row first
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* pixels = nullptr;
    const HBITMAP bitmap =
        CreateDIBSection(memory_, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
    if (bitmap == nullptr) return false;
    SelectObject(memory_, bitmap);
    if (bitmap_ != nullptr) DeleteObject(bitmap_);
    bitmap_ = bitmap;
    bitmap_width_ = width;
    bitmap_height_ = height;
    pixels_ = static_cast<const uint8_t*>(pixels);
    return true;
  }

  void draw_pointer(int left, int top) {
    CURSORINFO cursor{};
    cursor.cbSize = sizeof(cursor);
    if (!GetCursorInfo(&cursor) || cursor.flags != CURSOR_SHOWING) return;
    ICONINFO icon{};
    if (!GetIconInfo(cursor.hCursor, &icon)) return;
    DrawIconEx(memory_, cursor.ptScreenPos.x - left - static_cast<int>(icon.xHotspot),
               cursor.ptScreenPos.y - top - static_cast<int>(icon.yHotspot), cursor.hCursor, 0,
               0, 0, nullptr, DI_NORMAL);
    if (icon.hbmMask != nullptr) DeleteObject(icon.hbmMask);
    if (icon.hbmColor != nullptr) DeleteObject(icon.hbmColor);
  }

  const DWORD index_;
  const std::wstring name_;
  const int width_;
  const int height_;
  const int fps_;
  const ScreenFrame on_frame_;
  const std::function<void()> on_ended_;

  HDC memory_ = nullptr;
  HBITMAP bitmap_ = nullptr;
  int bitmap_width_ = 0;
  int bitmap_height_ = 0;
  const uint8_t* pixels_ = nullptr;
  std::vector<uint8_t> frame_;

  std::mutex mutex_;
  std::condition_variable stop_;
  bool stopping_ = false;
  std::thread thread_;  // last: it uses everything above
};

}  // namespace

bool system_picks_screen() { return false; }

std::unique_ptr<ScreenCapture> start_screen_capture(int64_t display, int width, int height,
                                                    int fps, bool, ScreenFrame on_frame,
                                                    std::function<void()> on_ended,
                                                    const std::atomic<bool>&,
                                                    std::string* error) {
  const auto index = static_cast<DWORD>(display);
  DISPLAY_DEVICEW device;
  if (!find_device(index, &device)) {
    *error = "display not found";
    return nullptr;
  }
  return std::make_unique<GdiScreenCapture>(index, device.DeviceName, width, height, fps,
                                            std::move(on_frame), std::move(on_ended));
}

std::unique_ptr<VoiceIO> start_voice_io(std::function<void(const int16_t*)>) {
  return nullptr;
}

// ---- input ----

// Windows drops all of this, without saying so, while the window in front runs
// with more rights than Mithka or while an elevation prompt or the lock screen is
// up. Only a separately installed service could reach those.
namespace {

void send(INPUT input) { SendInput(1, &input, sizeof(INPUT)); }

INPUT mouse(DWORD flags, DWORD data = 0) {
  INPUT input{};
  input.type = INPUT_MOUSE;
  input.mi.dwFlags = flags;
  input.mi.mouseData = data;
  return input;
}

// Windows wants a share of the whole desktop and rounds it down to a pixel, so
// this aims at the middle of the one that is meant.
LONG absolute(double position, int origin, int size) {
  return std::lround((std::floor(position + 0.5) - origin + 0.5) * 65536.0 /
                     std::max(1, size));
}

INPUT move_to(double x, double y) {
  INPUT input = mouse(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK);
  input.mi.dx = absolute(x, GetSystemMetrics(SM_XVIRTUALSCREEN),
                         GetSystemMetrics(SM_CXVIRTUALSCREEN));
  input.mi.dy = absolute(y, GetSystemMetrics(SM_YVIRTUALSCREEN),
                         GetSystemMetrics(SM_CYVIRTUALSCREEN));
  return input;
}

double scroll_remainder_x = 0;
double scroll_remainder_y = 0;

}  // namespace

void input_move(double x, double y) { send(move_to(x, y)); }

void input_button(int button, bool down, double x, double y) {
  // Injected buttons are the physical ones, which left-handed users swap.
  if (button <= 1 && GetSystemMetrics(SM_SWAPBUTTON) != 0) button = 1 - button;
  INPUT press;
  switch (button) {
    case 0: press = mouse(down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP); break;
    case 1: press = mouse(down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP); break;
    case 2: press = mouse(down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP); break;
    case 3: press = mouse(down ? MOUSEEVENTF_XDOWN : MOUSEEVENTF_XUP, XBUTTON1); break;
    case 4: press = mouse(down ? MOUSEEVENTF_XDOWN : MOUSEEVENTF_XUP, XBUTTON2); break;
    default: return;
  }
  // Sent as one, so a local mouse movement cannot slip in between.
  INPUT both[] = {move_to(x, y), press};
  SendInput(2, both, sizeof(INPUT));
}

void input_scroll(double dx, double dy) {
  // One wheel notch is 120 units and scrolls about 100 logical pixels.
  scroll_remainder_x += dx * 1.2;
  scroll_remainder_y -= dy * 1.2;
  const auto whole_x = static_cast<LONG>(scroll_remainder_x);
  const auto whole_y = static_cast<LONG>(scroll_remainder_y);
  scroll_remainder_x -= whole_x;
  scroll_remainder_y -= whole_y;
  if (whole_y != 0) send(mouse(MOUSEEVENTF_WHEEL, static_cast<DWORD>(whole_y)));
  if (whole_x != 0) send(mouse(MOUSEEVENTF_HWHEEL, static_cast<DWORD>(whole_x)));
}

void input_key(int code, bool down) {
  INPUT input{};
  input.type = INPUT_KEYBOARD;
  input.ki.wScan = static_cast<WORD>(code & 0xFF);
  input.ki.dwFlags = (down ? 0 : KEYEVENTF_KEYUP) |
                     ((code & 0xE000) == 0xE000 ? KEYEVENTF_EXTENDEDKEY : 0);
  // These two carry the codes of window messages, which Windows does not accept
  // back: as input, 0x45 is NumLock and 0xE045 is no key at all.
  if (code == 0x45) {
    input.ki.wVk = VK_PAUSE;
  } else if (code == 0xE045) {
    input.ki.wVk = VK_NUMLOCK;
  } else {
    input.ki.dwFlags |= KEYEVENTF_SCANCODE;
  }
  send(input);
}

}  // namespace mc
