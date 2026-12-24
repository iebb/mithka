#include <dlfcn.h>

#include <cmath>
#include <cstdlib>
#include <cstring>

#include "platform.h"
#include "platform_linux_portal.h"

// X11 is loaded at runtime: the app itself is a GTK program that may well be
// running on Wayland, where none of this is available.
namespace {

struct XRRMonitor {
  unsigned long name;
  int primary;
  int automatic;
  int noutput;
  int x;
  int y;
  int width;
  int height;
  int mwidth;
  int mheight;
  unsigned long* outputs;
};

struct X11 {
  void* display = nullptr;
  unsigned long root = 0;
  int (*Flush)(void*) = nullptr;
  int (*FakeMotion)(void*, int, int, int, unsigned long) = nullptr;
  int (*FakeButton)(void*, unsigned, int, unsigned long) = nullptr;
  int (*FakeKey)(void*, unsigned, int, unsigned long) = nullptr;
  XRRMonitor* (*GetMonitors)(void*, unsigned long, int, int*) = nullptr;
  void (*FreeMonitors)(XRRMonitor*) = nullptr;

  X11() {
    const char* session = std::getenv("XDG_SESSION_TYPE");
    if (session != nullptr && std::strcmp(session, "wayland") == 0) return;
    void* x11 = dlopen("libX11.so.6", RTLD_LAZY);
    void* xtst = dlopen("libXtst.so.6", RTLD_LAZY);
    void* xrandr = dlopen("libXrandr.so.2", RTLD_LAZY);
    if (x11 == nullptr) return;
    const auto open = reinterpret_cast<void* (*)(const char*)>(dlsym(x11, "XOpenDisplay"));
    const auto default_root =
        reinterpret_cast<unsigned long (*)(void*)>(dlsym(x11, "XDefaultRootWindow"));
    load(x11, "XFlush", &Flush);
    if (xtst != nullptr) {
      load(xtst, "XTestFakeMotionEvent", &FakeMotion);
      load(xtst, "XTestFakeButtonEvent", &FakeButton);
      load(xtst, "XTestFakeKeyEvent", &FakeKey);
    }
    if (xrandr != nullptr) {
      load(xrandr, "XRRGetMonitors", &GetMonitors);
      load(xrandr, "XRRFreeMonitors", &FreeMonitors);
    }
    if (open == nullptr || default_root == nullptr || Flush == nullptr) return;
    display = open(nullptr);
    if (display != nullptr) root = default_root(display);
  }

  bool can_control() const {
    return display != nullptr && FakeMotion != nullptr && FakeButton != nullptr &&
           FakeKey != nullptr;
  }

 private:
  template <typename T>
  static void load(void* library, const char* name, T* out) {
    *out = reinterpret_cast<T>(dlsym(library, name));
  }
};

X11& x11() {
  static X11 instance;
  return instance;
}

double scroll_remainder_x = 0;
double scroll_remainder_y = 0;

void wheel(unsigned button, int steps) {
  for (int i = 0; i < steps; i++) {
    x11().FakeButton(x11().display, button, 1, 0);
    x11().FakeButton(x11().display, button, 0, 0);
  }
}

}  // namespace

namespace mc {

bool platform_supported() { return true; }

int permission(int kind) {
  if (portal::available()) {
    if (kind == MC_PERMISSION_INPUT) {
      return portal::can_control() ? MC_PERMISSION_GRANTED : MC_PERMISSION_UNSUPPORTED;
    }
    if (kind == MC_PERMISSION_SCREEN) return MC_PERMISSION_GRANTED;
  }
  if (kind == MC_PERMISSION_INPUT) {
    return x11().can_control() ? MC_PERMISSION_GRANTED : MC_PERMISSION_UNSUPPORTED;
  }
  if (kind == MC_PERMISSION_SCREEN) {
    return x11().display != nullptr && x11().GetMonitors != nullptr
               ? MC_PERMISSION_GRANTED
               : MC_PERMISSION_UNSUPPORTED;
  }
  return kind == MC_PERMISSION_MICROPHONE || kind == MC_PERMISSION_CAMERA
             ? MC_PERMISSION_GRANTED
             : MC_PERMISSION_UNSUPPORTED;
}

void request_permission(int kind, std::function<void(bool)> done) {
  done(permission(kind) == MC_PERMISSION_GRANTED);
}

void open_permission_settings(int) {}

int displays(mc_display* out, int capacity) {
  if (portal::available()) return portal::displays(out, capacity);
  X11& x = x11();
  if (x.display == nullptr || x.GetMonitors == nullptr) return 0;
  int count = 0;
  XRRMonitor* monitors = x.GetMonitors(x.display, x.root, 1, &count);
  if (monitors == nullptr) return 0;
  int written = 0;
  for (int i = 0; i < count && written < capacity; i++) {
    mc_display& display = out[written++];
    display = {};
    // The engine's X11 capturer identifies a screen by this same atom.
    display.id = static_cast<int64_t>(monitors[i].name);
    display.x = monitors[i].x;
    display.y = monitors[i].y;
    display.width = monitors[i].width;
    display.height = monitors[i].height;
    display.pixel_width = monitors[i].width;
    display.pixel_height = monitors[i].height;
    display.primary = monitors[i].primary != 0 ? 1 : 0;
  }
  if (x.FreeMonitors != nullptr) x.FreeMonitors(monitors);
  return written;
}

bool system_picks_screen() { return portal::available(); }

std::unique_ptr<ScreenCapture> start_screen_capture(int64_t display, int width, int height,
                                                    int fps, bool for_assistance,
                                                    ScreenFrame on_frame,
                                                    std::function<void()> on_ended,
                                                    const std::atomic<bool>& cancelled,
                                                    std::string* error) {
  if (!portal::available()) return nullptr;
  return portal::start_screen_capture(display, width, height, fps, for_assistance,
                                      std::move(on_frame), std::move(on_ended), cancelled,
                                      error);
}

std::unique_ptr<VoiceIO> start_voice_io(std::function<void(const int16_t*)>) {
  return nullptr;
}

void input_move(double x, double y) {
  if (portal::available()) return portal::input_move(x, y);
  X11& display = x11();
  if (!display.can_control()) return;
  display.FakeMotion(display.display, -1, static_cast<int>(std::lround(x)),
                     static_cast<int>(std::lround(y)), 0);
  display.Flush(display.display);
}

void input_button(int button, bool down, double x, double y) {
  if (portal::available()) return portal::input_button(button, down, x, y);
  X11& display = x11();
  if (!display.can_control() || button < 0 || button > 4) return;
  static constexpr unsigned kButtons[] = {1, 3, 2, 8, 9};
  input_move(x, y);
  display.FakeButton(display.display, kButtons[button], down ? 1 : 0, 0);
  display.Flush(display.display);
}

void input_scroll(double dx, double dy) {
  if (portal::available()) return portal::input_scroll(dx, dy);
  X11& display = x11();
  if (!display.can_control()) return;
  // X11 has no pixel scrolling; one wheel click is about 50 logical pixels.
  scroll_remainder_x += dx / 50;
  scroll_remainder_y += dy / 50;
  const int whole_x = static_cast<int>(scroll_remainder_x);
  const int whole_y = static_cast<int>(scroll_remainder_y);
  scroll_remainder_x -= whole_x;
  scroll_remainder_y -= whole_y;
  wheel(whole_y > 0 ? 5 : 4, std::abs(whole_y));
  wheel(whole_x > 0 ? 7 : 6, std::abs(whole_x));
  display.Flush(display.display);
}

void input_key(int code, bool down) {
  if (portal::available()) return portal::input_key(code, down);
  X11& display = x11();
  if (!display.can_control() || code < 8 || code > 255) return;
  display.FakeKey(display.display, static_cast<unsigned>(code), down ? 1 : 0, 0);
  display.Flush(display.display);
}

}  // namespace mc
