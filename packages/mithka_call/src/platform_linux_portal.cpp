#include "platform_linux_portal.h"

#include <dlfcn.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <future>
#include <initializer_list>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <utility>
#include <vector>

// GIO and PipeWire are loaded at runtime and declared here, like X11 in
// platform_linux.cpp: building needs no extra packages, and a system without
// them only loses screen sharing.
namespace {

using Clock = std::chrono::steady_clock;

struct Variant;
struct VariantBuilder;

#define MC_GIO_SYMBOLS(X)                                                               \
  X(void*, g_bus_get_sync, (int type, void* cancellable, void** error))                 \
  X(const char*, g_dbus_connection_get_unique_name, (void* connection))                 \
  X(unsigned, g_dbus_connection_add_filter,                                             \
    (void* connection, void* (*filter)(void*, void*, int, void*), void* data,           \
     void (*release)(void*)))                                                           \
  X(void, g_dbus_connection_call,                                                       \
    (void* connection, const char* name, const char* path, const char* interface,       \
     const char* method, Variant* arguments, const char* reply_type, int flags,         \
     int timeout, void* cancellable, void* done, void* data))                           \
  X(Variant*, g_dbus_connection_call_with_unix_fd_list_sync,                            \
    (void* connection, const char* name, const char* path, const char* interface,       \
     const char* method, Variant* arguments, const char* reply_type, int flags,         \
     int timeout, void* list, void** out_list, void* cancellable, void** error))        \
  X(int, g_unix_fd_list_get, (void* list, int index, void** error))                     \
  X(int, g_dbus_message_get_message_type, (void* message))                              \
  X(const char*, g_dbus_message_get_interface, (void* message))                         \
  X(const char*, g_dbus_message_get_member, (void* message))                            \
  X(const char*, g_dbus_message_get_path, (void* message))                              \
  X(Variant*, g_dbus_message_get_body, (void* message))                                 \
  X(void, g_object_unref, (void* object))                                               \
  X(Variant*, g_variant_new, (const char* format, ...))                                 \
  X(void, g_variant_get, (Variant * value, const char* format, ...))                    \
  X(void, g_variant_get_child, (Variant * value, size_t index, const char* format, ...)) \
  X(size_t, g_variant_n_children, (Variant * value))                                    \
  X(int, g_variant_is_of_type, (Variant * value, const char* type))                     \
  X(int, g_variant_lookup, (Variant * map, const char* key, const char* format, ...))   \
  X(Variant*, g_variant_lookup_value, (Variant * map, const char* key, const char* type)) \
  X(void, g_variant_unref, (Variant * value))                                           \
  X(VariantBuilder*, g_variant_builder_new, (const char* type))                         \
  X(void, g_variant_builder_add, (VariantBuilder * builder, const char* format, ...))   \
  X(void, g_variant_builder_unref, (VariantBuilder * builder))

#define MC_PIPEWIRE_SYMBOLS(X)                                                          \
  X(void, pw_init, (int* argc, char*** argv))                                           \
  X(void*, pw_thread_loop_new, (const char* name, const void* properties))              \
  X(void, pw_thread_loop_destroy, (void* loop))                                         \
  X(void*, pw_thread_loop_get_loop, (void* loop))                                       \
  X(int, pw_thread_loop_start, (void* loop))                                            \
  X(void, pw_thread_loop_stop, (void* loop))                                            \
  X(void*, pw_context_new, (void* loop, void* properties, size_t user_data_size))       \
  X(void, pw_context_destroy, (void* context))                                          \
  X(void*, pw_context_connect_fd,                                                       \
    (void* context, int fd, void* properties, size_t user_data_size))                   \
  X(int, pw_core_disconnect, (void* core))                                              \
  X(void*, pw_properties_new, (const char* key, ...))                                   \
  X(void*, pw_stream_new, (void* core, const char* name, void* properties))             \
  X(void, pw_stream_destroy, (void* stream))                                            \
  X(void, pw_stream_add_listener,                                                       \
    (void* stream, SpaHook* listener, const PwStreamEvents* events, void* data))        \
  X(int, pw_stream_connect,                                                             \
    (void* stream, int direction, uint32_t target, int flags, const void** parameters,  \
     uint32_t count))                                                                   \
  X(int, pw_stream_update_params,                                                       \
    (void* stream, const void** parameters, uint32_t count))                            \
  X(PwBuffer*, pw_stream_dequeue_buffer, (void* stream))                                \
  X(int, pw_stream_queue_buffer, (void* stream, PwBuffer* buffer))

// The parts of PipeWire's public structs used here, in their documented order.
struct SpaChunk {
  uint32_t offset;
  uint32_t size;
  int32_t stride;
  int32_t flags;
};

struct SpaData {
  uint32_t type;
  uint32_t flags;
  int64_t fd;
  uint32_t mapoffset;
  uint32_t maxsize;
  void* data;
  SpaChunk* chunk;
};

struct SpaMeta {
  uint32_t type;
  uint32_t size;
  const void* data;
};

struct SpaCursor {
  uint32_t id;
  uint32_t flags;
  int32_t x;
  int32_t y;
  int32_t hotspot_x;
  int32_t hotspot_y;
  uint32_t bitmap_offset;
};

struct SpaBitmap {
  uint32_t format;
  uint32_t width;
  uint32_t height;
  int32_t stride;
  uint32_t offset;
};

struct SpaBuffer {
  uint32_t n_metas;
  uint32_t n_datas;
  const SpaMeta* metas;
  const SpaData* datas;
};

struct PwBuffer {
  SpaBuffer* buffer;
};

struct SpaHook {
  void* fields[6];
};

struct PwStreamEvents {
  uint32_t version;
  void (*destroy)(void*);
  void (*state_changed)(void*, int before, int state, const char* error);
  void (*control_info)(void*, uint32_t, const void*);
  void (*io_changed)(void*, uint32_t, void*, uint32_t);
  void (*param_changed)(void*, uint32_t id, const void* parameter);
  void (*add_buffer)(void*, PwBuffer*);
  void (*remove_buffer)(void*, PwBuffer*);
  void (*process)(void*);
  void (*drained)(void*);
};

constexpr int kStreamError = -1;
constexpr int kStreamUnconnected = 0;
constexpr int kStreamPaused = 2;
constexpr int kStreamInput = 0;
constexpr int kAutoConnect = 1 << 0;
constexpr int kMapBuffers = 1 << 2;
// Otherwise a vanished screen is replaced by the next video source, a camera.
constexpr int kDontReconnect = 1 << 7;
constexpr int32_t kChunkCorrupted = 1 << 0;

constexpr uint32_t kTypeId = 3;
constexpr uint32_t kTypeInt = 4;
constexpr uint32_t kTypeRectangle = 10;
constexpr uint32_t kTypeFraction = 11;
constexpr uint32_t kTypeObject = 15;
constexpr uint32_t kTypeChoice = 19;
constexpr uint32_t kChoiceRange = 1;
constexpr uint32_t kChoiceEnum = 3;
constexpr uint32_t kChoiceFlags = 4;
constexpr uint32_t kObjectFormat = 0x40003;
constexpr uint32_t kObjectBuffers = 0x40004;
constexpr uint32_t kObjectMeta = 0x40005;
constexpr uint32_t kParamEnumFormat = 3;
constexpr uint32_t kParamFormat = 4;
constexpr uint32_t kParamBuffers = 5;
constexpr uint32_t kParamMeta = 6;
constexpr uint32_t kFormatMediaType = 1;
constexpr uint32_t kFormatMediaSubtype = 2;
constexpr uint32_t kFormatVideoFormat = 0x20001;
constexpr uint32_t kFormatVideoSize = 0x20003;
constexpr uint32_t kFormatVideoFramerate = 0x20004;
constexpr uint32_t kFormatVideoMaxFramerate = 0x20005;
constexpr uint32_t kMediaVideo = 2;
constexpr uint32_t kMediaRaw = 1;
constexpr uint32_t kRgbx = 7;
constexpr uint32_t kBgrx = 8;
constexpr uint32_t kRgba = 11;
constexpr uint32_t kBgra = 12;
constexpr uint32_t kBuffersDataType = 6;
constexpr uint32_t kMetaType = 1;
constexpr uint32_t kMetaSize = 2;
constexpr uint32_t kMetaCursor = 5;
constexpr uint32_t kMetaTransform = 8;
constexpr uint32_t kDataNone = 0xffffffff;
constexpr uint32_t kDataMemPtr = 1;
constexpr uint32_t kDataMemFd = 2;

struct Libraries {
#define MC_FIELD(result, name, arguments) result(*name) arguments = nullptr;
  MC_GIO_SYMBOLS(MC_FIELD)
  MC_PIPEWIRE_SYMBOLS(MC_FIELD)
#undef MC_FIELD
  bool ready = false;

  Libraries() {
    void* gio = dlopen("libgio-2.0.so.0", RTLD_LAZY);
    void* pipewire = dlopen("libpipewire-0.3.so.0", RTLD_LAZY);
    if (gio == nullptr || pipewire == nullptr) return;
    bool complete = true;
#define MC_LOAD(result, name, arguments)                         \
  name = reinterpret_cast<decltype(name)>(dlsym(library, #name)); \
  complete = complete && name != nullptr;
    void* library = gio;
    MC_GIO_SYMBOLS(MC_LOAD)
    library = pipewire;
    MC_PIPEWIRE_SYMBOLS(MC_LOAD)
#undef MC_LOAD
    if (!complete) return;
    pw_init(nullptr, nullptr);
    ready = true;
  }
};

const Libraries& lib() {
  static const Libraries instance;
  return instance;
}

struct VariantRelease {
  void operator()(Variant* value) const { lib().g_variant_unref(value); }
};
using VariantPtr = std::unique_ptr<Variant, VariantRelease>;

// ---- pictures ----

// Which source pixels make up each output pixel, and how much of each, in 1/256.
// Averaging all of them keeps small text and thin lines readable.
struct Axis {
  struct Span {
    int first;
    int count;
    size_t weights;
  };
  std::vector<Span> spans;
  std::vector<uint32_t> weights;

  Axis() = default;
  Axis(int source, int target) {
    const auto step = static_cast<double>(source) / target;
    for (int i = 0; i < target; i++) {
      const double begin = i * step;
      const double end = i + 1 == target ? source : (i + 1) * step;
      Span span{static_cast<int>(begin), 0, weights.size()};
      uint32_t used = 0;
      while (used < 256) {
        const double covered = std::min<double>(end, span.first + span.count + 1) - begin;
        const auto total = static_cast<uint32_t>(covered / (end - begin) * 256 + 0.5);
        weights.push_back(total - used);
        used = total;
        span.count++;
      }
      spans.push_back(span);
    }
  }
};

// 32-bit RGB of one size to I420 of another, BT.601 limited range like the rest
// of the engine.
class Converter {
 public:
  int width = 0;
  int height = 0;

  void configure(uint32_t format, int source_width, int source_height, int max_width,
                 int max_height) {
    const bool blue_first = format == kBgrx || format == kBgra;
    red_ = blue_first ? 2 : 0;
    blue_ = blue_first ? 0 : 2;
    int64_t w = source_width;
    int64_t h = source_height;
    if (w > max_width || h > max_height) {
      if (w * max_height > h * max_width) {
        h = h * max_width / w;
        w = max_width;
      } else {
        w = w * max_height / h;
        h = max_height;
      }
    }
    width = std::max(2, static_cast<int>(w) & ~1);
    height = std::max(2, static_cast<int>(h) & ~1);
    // Losing one odd row or column is better than blurring the whole picture.
    scaled_ = width != (source_width & ~1) || height != (source_height & ~1);
    if (!scaled_) return;
    columns_ = Axis(source_width, width);
    rows_ = Axis(source_height, height);
    sums_.resize(static_cast<size_t>(source_width) * 4);
    lines_.resize(static_cast<size_t>(width) * 8);
  }

  void convert(const uint8_t* pixels, size_t stride, std::vector<uint8_t>* i420) {
    const size_t luma = static_cast<size_t>(width) * height;
    i420->resize(luma + luma / 2);
    uint8_t* y_out = i420->data();
    uint8_t* u_out = y_out + luma;
    uint8_t* v_out = u_out + luma / 4;
    for (int row = 0; row < height; row += 2) {
      const uint8_t* top = pixels + row * stride;
      const uint8_t* bottom = top + stride;
      if (scaled_) {
        const size_t line = static_cast<size_t>(width) * 4;
        scale(pixels, stride, row, lines_.data());
        scale(pixels, stride, row + 1, lines_.data() + line);
        top = lines_.data();
        bottom = top + line;
      }
      convert_luma(top, y_out);
      convert_luma(bottom, y_out + width);
      convert_chroma(top, bottom, u_out, v_out);
      y_out += static_cast<size_t>(width) * 2;
      u_out += width / 2;
      v_out += width / 2;
    }
  }

 private:
  void scale(const uint8_t* pixels, size_t stride, int row, uint8_t* out) {
    const Axis::Span& span = rows_.spans[row];
    std::fill(sums_.begin(), sums_.end(), static_cast<uint16_t>(0));
    for (int i = 0; i < span.count; i++) {
      const uint8_t* line = pixels + (span.first + i) * stride;
      const uint32_t weight = rows_.weights[span.weights + i];
      for (size_t j = 0; j < sums_.size(); j++) {
        sums_[j] = static_cast<uint16_t>(sums_[j] + line[j] * weight);
      }
    }
    for (const Axis::Span& column : columns_.spans) {
      uint32_t total[4] = {};
      const uint16_t* sum = sums_.data() + static_cast<size_t>(column.first) * 4;
      for (int i = 0; i < column.count; i++) {
        const uint32_t weight = columns_.weights[column.weights + i];
        for (int channel = 0; channel < 4; channel++) {
          total[channel] += sum[i * 4 + channel] * weight;
        }
      }
      for (const uint32_t value : total) *out++ = static_cast<uint8_t>(value >> 16);
    }
  }

  void convert_luma(const uint8_t* line, uint8_t* out) const {
    for (int x = 0; x < width; x++) {
      const uint8_t* pixel = line + static_cast<size_t>(x) * 4;
      out[x] = static_cast<uint8_t>(
          (66 * pixel[red_] + 129 * pixel[1] + 25 * pixel[blue_] + 4224) >> 8);
    }
  }

  void convert_chroma(const uint8_t* top, const uint8_t* bottom, uint8_t* u_out,
                      uint8_t* v_out) const {
    constexpr int kBias = (128 << 10) + 512;
    for (int x = 0; x < width / 2; x++) {
      const uint8_t* a = top + static_cast<size_t>(x) * 8;
      const uint8_t* b = bottom + static_cast<size_t>(x) * 8;
      const int red = a[red_] + a[red_ + 4] + b[red_] + b[red_ + 4];
      const int green = a[1] + a[5] + b[1] + b[5];
      const int blue = a[blue_] + a[blue_ + 4] + b[blue_] + b[blue_ + 4];
      u_out[x] = static_cast<uint8_t>((-38 * red - 74 * green + 112 * blue + kBias) >> 10);
      v_out[x] = static_cast<uint8_t>((112 * red - 94 * green - 18 * blue + kBias) >> 10);
    }
  }

  int red_ = 0;
  int blue_ = 0;
  bool scaled_ = false;
  Axis columns_;
  Axis rows_;
  std::vector<uint16_t> sums_;
  std::vector<uint8_t> lines_;
};

// Turns a picture upright. `quarters` is how many quarter turns to the left the
// desktop applied, for a monitor that stands on its side.
void turn_upright(const std::vector<uint8_t>& picture, int width, int height, int quarters,
                  std::vector<uint8_t>* out) {
  out->resize(picture.size());
  const uint8_t* source = picture.data();
  uint8_t* target = out->data();
  for (int plane = 0; plane < 3; plane++) {
    const int w = plane == 0 ? width : width / 2;
    const int h = plane == 0 ? height : height / 2;
    // Where the first upright pixel is, and the steps to the next one and row.
    const ptrdiff_t start = quarters == 1   ? static_cast<ptrdiff_t>(w) * (h - 1)
                            : quarters == 2 ? static_cast<ptrdiff_t>(w) * h - 1
                                            : w - 1;
    const ptrdiff_t across = quarters == 1 ? -w : quarters == 2 ? -1 : w;
    const ptrdiff_t down = quarters == 1 ? 1 : quarters == 2 ? -w : -1;
    const int columns = quarters == 2 ? w : h;
    const int rows = quarters == 2 ? h : w;
    for (int row = 0; row < rows; row++) {
      const uint8_t* pixel = source + start + down * row;
      for (int column = 0; column < columns; column++) *target++ = pixel[across * column];
    }
    source += static_cast<size_t>(w) * h;
  }
}

// A pointer the desktop sends beside the picture instead of in it. KDE does that
// in every session that allows input, whatever the session asked for.
struct Cursor {
  bool visible = false;
  // The top left corner, in pixels of the screen.
  int x = 0;
  int y = 0;
  int width = 0;
  int height = 0;
  // Four bytes each: red, green and blue times alpha, then alpha.
  std::vector<uint8_t> pixels;
};

struct Color {
  int red = 0;
  int green = 0;
  int blue = 0;
  int alpha = 0;
};

// The average color over a square of the screen, transparent beside the cursor.
Color sample_cursor(const Cursor& cursor, double left, double top, double size) {
  const int first_column = static_cast<int>(std::floor(left)) - cursor.x;
  const int first_row = static_cast<int>(std::floor(top)) - cursor.y;
  const int side = std::max(1, static_cast<int>(std::lround(size)));
  Color sum;
  for (int row = std::max(0, first_row); row < std::min(cursor.height, first_row + side); row++) {
    for (int column = std::max(0, first_column);
         column < std::min(cursor.width, first_column + side); column++) {
      const uint8_t* pixel =
          cursor.pixels.data() + (static_cast<size_t>(row) * cursor.width + column) * 4;
      sum.red += pixel[0];
      sum.green += pixel[1];
      sum.blue += pixel[2];
      sum.alpha += pixel[3];
    }
  }
  const int count = side * side;
  return {sum.red / count, sum.green / count, sum.blue / count, sum.alpha / count};
}

// `scale` is the size of a screen pixel in the picture.
void draw_cursor(const Cursor& cursor, double scale, int width, int height, uint8_t* i420) {
  if (!cursor.visible || cursor.pixels.empty()) return;
  const int left = std::max(0, static_cast<int>(cursor.x * scale) & ~1);
  const int top = std::max(0, static_cast<int>(cursor.y * scale) & ~1);
  const int right = std::min(width, static_cast<int>((cursor.x + cursor.width) * scale) + 2);
  const int bottom = std::min(height, static_cast<int>((cursor.y + cursor.height) * scale) + 2);
  uint8_t* u_plane = i420 + static_cast<size_t>(width) * height;
  uint8_t* v_plane = u_plane + static_cast<size_t>(width / 2) * (height / 2);
  const auto blend = [](uint8_t* below, int color, int offset, int alpha) {
    const int mixed = color * 255 / 256 + offset * alpha + *below * (255 - alpha);
    *below = static_cast<uint8_t>((mixed + 127) / 255);
  };
  const double pixel = 1 / scale;
  for (int y = top; y < bottom; y++) {
    for (int x = left; x < right; x++) {
      const Color c = sample_cursor(cursor, x * pixel, y * pixel, pixel);
      if (c.alpha == 0) continue;
      blend(i420 + static_cast<size_t>(y) * width + x,
            66 * c.red + 129 * c.green + 25 * c.blue, 16, c.alpha);
    }
  }
  for (int y = top / 2; y < bottom / 2; y++) {
    for (int x = left / 2; x < right / 2; x++) {
      const Color c = sample_cursor(cursor, x * 2 * pixel, y * 2 * pixel, 2 * pixel);
      if (c.alpha == 0) continue;
      const size_t at = static_cast<size_t>(y) * (width / 2) + x;
      blend(u_plane + at, -38 * c.red - 74 * c.green + 112 * c.blue, 128, c.alpha);
      blend(v_plane + at, 112 * c.red - 94 * c.green - 18 * c.blue, 128, c.alpha);
    }
  }
}

// What the screen looks like now, as the video stream delivers it.
struct Picture {
  std::vector<uint8_t> i420;
  int width = 0;
  int height = 0;
  double scale = 1;
  int quarters = 0;
};

// Hands pictures to the engine from its own thread, at most `fps` a second, and
// repeats the last one on a still screen. Shared with the bus thread, which
// reports the end of a session.
class Feed {
 public:
  // Swaps, so the caller gets a used buffer back.
  void set_picture(Picture* picture) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      std::swap(picture_, *picture);
      fresh_ = true;
    }
    changed_.notify_all();
  }

  void set_cursor(const Cursor& cursor) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      cursor_ = cursor;
      fresh_ = !picture_.i420.empty();
    }
    changed_.notify_all();
  }

  // When the shared monitor changes its scale, GNOME drops the picture and says
  // nothing; the stream is left paused. Other changes pause it for a moment only.
  void set_paused(bool paused) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      give_up_ = paused ? Clock::now() + std::chrono::seconds(3) : Clock::time_point::max();
    }
    changed_.notify_all();
  }

  void set_ready() { set(&ready_); }
  void end() { set(&ended_); }

  bool wait_ready(Clock::time_point deadline, const std::atomic<bool>& cancelled) {
    std::unique_lock<std::mutex> lock(mutex_);
    while (!ready_ && !ended_ && !cancelled && Clock::now() < deadline) {
      changed_.wait_for(lock, std::chrono::milliseconds(50));
    }
    return ready_ && !ended_ && !cancelled;
  }

  void start(int fps, mc::ScreenFrame on_frame, std::function<void()> on_ended) {
    thread_ = std::thread([this, fps, on_frame = std::move(on_frame),
                           on_ended = std::move(on_ended)] { run(fps, on_frame, on_ended); });
  }

  // No callback runs once this returns.
  void stop() {
    set(&stopped_);
    if (thread_.joinable()) thread_.join();
  }

 private:
  void set(bool* flag) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      *flag = true;
    }
    changed_.notify_all();
  }

  void run(int fps, const mc::ScreenFrame& on_frame, const std::function<void()>& on_ended) {
    const Clock::duration interval = std::chrono::nanoseconds(1000000000 / fps);
    // A peer that lost a frame of a still screen needs another.
    const Clock::duration repeat = std::chrono::milliseconds(500);
    std::vector<uint8_t> frame;
    std::vector<uint8_t> turned;
    int width = 0;
    int height = 0;
    Clock::time_point sent = Clock::now() - repeat;
    std::unique_lock<std::mutex> lock(mutex_);
    while (!stopped_ && !ended_) {
      const Clock::time_point now = Clock::now();
      if (now >= give_up_) {
        ended_ = true;
        break;
      }
      if (!fresh_ && frame.empty()) {
        changed_.wait_until(lock, give_up_);
        continue;
      }
      const Clock::time_point due = sent + (fresh_ ? interval : repeat);
      if (now < due) {
        changed_.wait_until(lock, std::min(due, give_up_));
        continue;
      }
      if (fresh_) {
        fresh_ = false;
        frame = picture_.i420;
        width = picture_.width;
        height = picture_.height;
        draw_cursor(cursor_, picture_.scale, width, height, frame.data());
        if (picture_.quarters != 0) {
          turn_upright(frame, width, height, picture_.quarters, &turned);
          frame.swap(turned);
          if (picture_.quarters != 2) std::swap(width, height);
        }
      }
      // Counting from when it was due keeps a late wake-up from lowering the rate.
      sent = now - due < interval ? due : now;
      lock.unlock();
      on_frame(frame.data(), width, height);
      lock.lock();
    }
    const bool tell = !stopped_;
    lock.unlock();
    if (tell) on_ended();
  }

  std::mutex mutex_;
  std::condition_variable changed_;
  Picture picture_;
  Cursor cursor_;
  bool fresh_ = false;
  bool ready_ = false;
  bool ended_ = false;
  bool stopped_ = false;
  Clock::time_point give_up_ = Clock::time_point::max();
  std::thread thread_;
};

// ---- desktop portal ----

constexpr char kPortalName[] = "org.freedesktop.portal.Desktop";
constexpr char kPortalPath[] = "/org/freedesktop/portal/desktop";
constexpr char kScreenCast[] = "org.freedesktop.portal.ScreenCast";
constexpr char kRemoteDesktop[] = "org.freedesktop.portal.RemoteDesktop";
constexpr char kRequest[] = "org.freedesktop.portal.Request";
constexpr char kSession[] = "org.freedesktop.portal.Session";
constexpr char kBusName[] = "org.freedesktop.DBus";

constexpr uint32_t kKeyboard = 1;
constexpr uint32_t kPointer = 2;
constexpr uint32_t kInput = kKeyboard | kPointer;
constexpr uint32_t kMonitor = 1;
constexpr uint32_t kCursorEmbedded = 2;
constexpr uint32_t kPersistUntilRevoked = 2;

// The shared screen, as input and `displays` see it.
struct Target {
  std::string session;
  uint32_t node = 0;
  // Whether input was asked for, and which devices the user allowed.
  bool asked_input = false;
  uint32_t devices = 0;
  double width = 0;
  double height = 0;
  int pixel_width = 0;
  int pixel_height = 0;
};

struct Answer {
  bool arrived = false;
  uint32_t code = 0;
  VariantPtr results;
};

struct State {
  void* bus = nullptr;
  std::mutex mutex;
  std::condition_variable answered;
  std::map<std::string, Answer> requests;
  std::map<std::string, std::shared_ptr<Feed>> sessions;
  Target target;
  unsigned next_token = 1;
};

// Never destroyed: the bus thread can still call in while the app exits.
State& state() {
  static State* const instance = new State;
  return *instance;
}

void end_sessions(const char* only) {
  std::vector<std::shared_ptr<Feed>> ending;
  {
    State& s = state();
    std::lock_guard<std::mutex> lock(s.mutex);
    for (const auto& entry : s.sessions) {
      if (only != nullptr && entry.first != only) continue;
      ending.push_back(entry.second);
      if (s.target.session == entry.first) s.target = {};
    }
  }
  for (const auto& feed : ending) feed->end();
}

// Sees every message on the bus thread, so it must never wait.
void* handle_message(void*, void* message, int incoming, void*) {
  constexpr int kSignal = 4;
  const Libraries& g = lib();
  if (incoming == 0 || g.g_dbus_message_get_message_type(message) != kSignal) return message;
  const char* interface = g.g_dbus_message_get_interface(message);
  const char* member = g.g_dbus_message_get_member(message);
  const char* path = g.g_dbus_message_get_path(message);
  Variant* body = g.g_dbus_message_get_body(message);
  if (interface == nullptr || member == nullptr || path == nullptr) return message;
  if (std::strcmp(interface, kSession) == 0 && std::strcmp(member, "Closed") == 0) {
    end_sessions(path);
  } else if (std::strcmp(interface, kBusName) == 0 &&
             std::strcmp(member, "NameOwnerChanged") == 0 && body != nullptr &&
             g.g_variant_is_of_type(body, "(sss)")) {
    // A portal that went away took its sessions and dialogs with it.
    const char* name = nullptr;
    g.g_variant_get(body, "(&s&s&s)", &name, nullptr, nullptr);
    if (std::strcmp(name, kPortalName) == 0) {
      end_sessions(nullptr);
      State& s = state();
      std::lock_guard<std::mutex> lock(s.mutex);
      for (auto& entry : s.requests) {
        entry.second.arrived = true;
        entry.second.code = 2;
      }
      s.answered.notify_all();
    }
  } else if (std::strcmp(interface, kRequest) == 0 && std::strcmp(member, "Response") == 0 &&
             body != nullptr && g.g_variant_is_of_type(body, "(ua{sv})")) {
    State& s = state();
    std::lock_guard<std::mutex> lock(s.mutex);
    const auto found = s.requests.find(path);
    if (found != s.requests.end()) {
      Variant* results = nullptr;
      g.g_variant_get(body, "(u@a{sv})", &found->second.code, &results);
      found->second.results.reset(results);
      found->second.arrived = true;
      s.answered.notify_all();
    }
  }
  return message;
}

VariantPtr call(const char* name, const char* path, const char* interface, const char* method,
                Variant* arguments, void** descriptors = nullptr) {
  return VariantPtr(lib().g_dbus_connection_call_with_unix_fd_list_sync(
      state().bus, name, path, interface, method, arguments, nullptr, 0, 10000, nullptr,
      descriptors, nullptr, nullptr));
}

// Dismisses a request or session without waiting for the portal.
void close_object(const std::string& path, const char* interface) {
  lib().g_dbus_connection_call(state().bus, kPortalName, path.c_str(), interface, "Close",
                               nullptr, nullptr, 0, -1, nullptr, nullptr, nullptr);
}

class Options {
 public:
  Options() : builder_(lib().g_variant_builder_new("a{sv}")) {}
  ~Options() { lib().g_variant_builder_unref(builder_); }
  Options(const Options&) = delete;
  Options& operator=(const Options&) = delete;

  void add(const char* key, const char* value) { add(key, lib().g_variant_new("s", value)); }
  void add(const char* key, uint32_t value) { add(key, lib().g_variant_new("u", value)); }
  VariantBuilder* get() const { return builder_; }

 private:
  void add(const char* key, Variant* value) {
    lib().g_variant_builder_add(builder_, "{sv}", key, value);
  }
  VariantBuilder* builder_;
};

std::string new_token() {
  State& s = state();
  std::lock_guard<std::mutex> lock(s.mutex);
  return "mithka" + std::to_string(s.next_token++);
}

struct Offer {
  bool screen = false;
  bool input = false;
  bool cursor = false;
};

uint32_t portal_property(const char* interface, const char* name) {
  const Libraries& g = lib();
  const VariantPtr reply = call(kPortalName, kPortalPath, "org.freedesktop.DBus.Properties",
                                "Get", g.g_variant_new("(ss)", interface, name));
  if (reply == nullptr) return 0;
  Variant* value = nullptr;
  g.g_variant_get(reply.get(), "(v)", &value);
  const VariantPtr owned(value);
  uint32_t number = 0;
  if (g.g_variant_is_of_type(value, "u")) g.g_variant_get(value, "u", &number);
  return number;
}

Offer ask_portal() {
  constexpr int kSessionBus = 2;
  const Libraries& g = lib();
  if (!g.ready) return {};
  State& s = state();
  s.bus = g.g_bus_get_sync(kSessionBus, nullptr, nullptr);
  if (s.bus == nullptr) return {};
  Offer offer;
  offer.screen = (portal_property(kScreenCast, "AvailableSourceTypes") & kMonitor) != 0;
  if (!offer.screen) return {};
  offer.cursor =
      (portal_property(kScreenCast, "AvailableCursorModes") & kCursorEmbedded) != 0;
  offer.input = (portal_property(kRemoteDesktop, "AvailableDeviceTypes") & kInput) == kInput;

  g.g_dbus_connection_add_filter(s.bus, handle_message, nullptr, nullptr);
  const std::string from_portal = std::string("type='signal',sender='") + kPortalName + "',";
  const std::string rules[] = {
      from_portal + "interface='" + kRequest + "',member='Response'",
      from_portal + "interface='" + kSession + "',member='Closed'",
      std::string("type='signal',sender='") + kBusName + "',interface='" + kBusName +
          "',member='NameOwnerChanged',arg0='" + kPortalName + "'",
  };
  for (const std::string& rule : rules) {
    if (call(kBusName, "/org/freedesktop/DBus", kBusName, "AddMatch",
             g.g_variant_new("(s)", rule.c_str())) == nullptr) {
      return {};
    }
  }
  return offer;
}

bool is_wayland() {
  const char* type = std::getenv("XDG_SESSION_TYPE");
  if (type != nullptr && std::strcmp(type, "wayland") == 0) return true;
  if (type != nullptr && std::strcmp(type, "x11") == 0) return false;
  // A compositor started from a text console leaves the type at "tty".
  const char* display = std::getenv("WAYLAND_DISPLAY");
  return display != nullptr && *display != 0;
}

Offer offered() {
  // Asking can start the portal, which takes a moment on a cold system. That
  // must not hold up the UI thread; until the answer is there, nothing is offered.
  static const std::shared_future<Offer> answer = [] {
    std::promise<Offer> promise;
    std::shared_future<Offer> future = promise.get_future().share();
    if (!is_wayland()) {
      promise.set_value({});
      return future;
    }
    std::thread([promise = std::move(promise)]() mutable {
      promise.set_value(ask_portal());
    }).detach();
    future.wait_for(std::chrono::milliseconds(300));
    return future;
  }();
  if (answer.wait_for(std::chrono::seconds(0)) != std::future_status::ready) return {};
  return answer.get();
}

// ---- remembered permission ----

// The portal accepts each token once and hands out the next one with it.
std::string token_path() {
  const char* state_home = std::getenv("XDG_STATE_HOME");
  if (state_home != nullptr && *state_home == '/') {
    return std::string(state_home) + "/mithka/screen-share-token";
  }
  const char* home = std::getenv("HOME");
  if (home == nullptr || *home != '/') return "";
  return std::string(home) + "/.local/state/mithka/screen-share-token";
}

std::string take_token() {
  const std::string path = token_path();
  FILE* file = path.empty() ? nullptr : std::fopen(path.c_str(), "re");
  if (file == nullptr) return "";
  char text[256];
  const size_t length = std::fread(text, 1, sizeof(text), file);
  std::fclose(file);
  unlink(path.c_str());
  return std::string(text, length);
}

void save_token(const std::string& token) {
  const std::string path = token_path();
  if (path.empty()) return;
  for (size_t slash = path.find('/', 1); slash != std::string::npos;
       slash = path.find('/', slash + 1)) {
    mkdir(path.substr(0, slash).c_str(), 0700);
  }
  // mkstemp creates the file with 0600.
  std::string temporary = path + ".XXXXXX";
  const int file = mkstemp(temporary.data());
  if (file < 0) return;
  const bool written = write(file, token.data(), token.size()) ==
                       static_cast<ssize_t>(token.size());
  close(file);
  if (!written || std::rename(temporary.c_str(), path.c_str()) != 0) {
    unlink(temporary.c_str());
  }
}

// ---- PipeWire ----

// Builds one of PipeWire's binary parameter objects: a header, then properties
// padded to 8 bytes each.
class Parameter {
 public:
  Parameter(uint32_t type, uint32_t id) : words_{0, kTypeObject, type, id} {}

  Parameter& value(uint32_t key, uint32_t type, uint32_t value) {
    words_.insert(words_.end(), {key, 0, 4, type, value, 0});
    return *this;
  }

  // The first value is the preferred one. `size` is that of one value in words.
  Parameter& choice(uint32_t key, uint32_t kind, uint32_t type, uint32_t size,
                    std::initializer_list<uint32_t> values) {
    words_.insert(words_.end(),
                  {key, 0, 16 + static_cast<uint32_t>(values.size()) * 4, kTypeChoice, kind,
                   0, size * 4, type});
    words_.insert(words_.end(), values);
    if (words_.size() % 2 != 0) words_.push_back(0);
    return *this;
  }

  const void* finish() {
    words_[0] = static_cast<uint32_t>(words_.size() - 2) * 4;
    return words_.data();
  }

 private:
  std::vector<uint32_t> words_;
};

const uint32_t* find_value(const void* parameter, uint32_t key) {
  const auto* words = static_cast<const uint32_t*>(parameter);
  const uint32_t* end = words + 2 + words[0] / 4;
  for (const uint32_t* entry = words + 4; entry + 4 < end;
       entry += 4 + (entry[2] + 7) / 8 * 2) {
    if (entry[0] == key) return entry + (entry[3] == kTypeChoice ? 8 : 4);
  }
  return nullptr;
}

// The video of one portal session. Its callbacks run on PipeWire's own thread.
class VideoStream {
 public:
  VideoStream(std::shared_ptr<Feed> feed, std::string session, int max_width, int max_height)
      : feed_(std::move(feed)),
        session_(std::move(session)),
        max_width_(max_width),
        max_height_(max_height) {}

  ~VideoStream() {
    const Libraries& pw = lib();
    // Set before waiting for a picture in progress: on a computer that cannot keep
    // up, the next one would otherwise begin before this gets the lock.
    stopped_ = true;
    { std::lock_guard<std::mutex> lock(process_mutex_); }
    if (loop_ != nullptr) pw.pw_thread_loop_stop(loop_);
    if (stream_ != nullptr) pw.pw_stream_destroy(stream_);
    if (core_ != nullptr) pw.pw_core_disconnect(core_);
    if (context_ != nullptr) pw.pw_context_destroy(context_);
    if (loop_ != nullptr) pw.pw_thread_loop_destroy(loop_);
  }

  // Takes the descriptor.
  bool start(int fd, uint32_t node, int fps) {
    const Libraries& pw = lib();
    fps_ = fps;
    loop_ = pw.pw_thread_loop_new("mithka-screen", nullptr);
    if (loop_ != nullptr) {
      context_ = pw.pw_context_new(pw.pw_thread_loop_get_loop(loop_), nullptr, 0);
    }
    if (context_ == nullptr) {
      close(fd);
      return false;
    }
    core_ = pw.pw_context_connect_fd(context_, fd, nullptr, 0);
    if (core_ == nullptr) return false;
    stream_ = pw.pw_stream_new(
        core_, "mithka-screen",
        pw.pw_properties_new("media.type", "Video", "media.category", "Capture", "media.role",
                             "Screen", nullptr));
    if (stream_ == nullptr) return false;
    static const PwStreamEvents events = [] {
      PwStreamEvents list{};
      list.state_changed = [](void* self, int, int state, const char*) {
        Feed& feed = *static_cast<VideoStream*>(self)->feed_;
        if (state == kStreamError || state == kStreamUnconnected) feed.end();
        feed.set_paused(state == kStreamPaused);
      };
      list.param_changed = [](void* self, uint32_t id, const void* parameter) {
        if (id == kParamFormat && parameter != nullptr) {
          static_cast<VideoStream*>(self)->set_format(parameter);
        }
      };
      list.process = [](void* self) { static_cast<VideoStream*>(self)->process(); };
      return list;
    }();
    pw.pw_stream_add_listener(stream_, &listener_, &events, this);

    Parameter format = offered_format(fps);
    const void* parameters[] = {format.finish()};
    return pw.pw_stream_connect(stream_, kStreamInput, node,
                                kAutoConnect | kMapBuffers | kDontReconnect, parameters,
                                1) >= 0 &&
           pw.pw_thread_loop_start(loop_) >= 0;
  }

 private:
  static Parameter offered_format(int fps) {
    const auto rate = static_cast<uint32_t>(fps);
    // Without a modifier among the properties, the desktop copies the picture
    // into shared memory instead of handing out a graphics buffer.
    Parameter format(kObjectFormat, kParamEnumFormat);
    format.value(kFormatMediaType, kTypeId, kMediaVideo)
        .value(kFormatMediaSubtype, kTypeId, kMediaRaw)
        .choice(kFormatVideoFormat, kChoiceEnum, kTypeId, 1, {kBgrx, kBgrx, kRgbx, kBgra, kRgba})
        .choice(kFormatVideoSize, kChoiceRange, kTypeRectangle, 2,
                {1920, 1080, 1, 1, 16384, 16384})
        .choice(kFormatVideoFramerate, kChoiceRange, kTypeFraction, 2, {rate, 1, 0, 1, 1000, 1})
        .choice(kFormatVideoMaxFramerate, kChoiceRange, kTypeFraction, 2,
                {rate, 1, 1, 1, rate, 1});
    return format;
  }

  void set_format(const void* parameter) {
    const uint32_t* format = find_value(parameter, kFormatVideoFormat);
    const uint32_t* size = find_value(parameter, kFormatVideoSize);
    if (format == nullptr || size == nullptr) return;
    width_ = static_cast<int>(size[0]);
    height_ = static_cast<int>(size[1]);
    if (width_ < 2 || height_ < 2) return;
    asked_again_ = false;
    format_ = *format;
    arrange();
    Parameter buffers(kObjectBuffers, kParamBuffers);
    buffers.choice(kBuffersDataType, kChoiceFlags, kTypeInt, 1,
                   {1 << kDataMemPtr | 1 << kDataMemFd});
    Parameter transform(kObjectMeta, kParamMeta);
    transform.value(kMetaType, kTypeId, kMetaTransform)
        .value(kMetaSize, kTypeInt, sizeof(uint32_t));
    const auto cursor_size = [](uint32_t side) {
      return static_cast<uint32_t>(sizeof(SpaCursor) + sizeof(SpaBitmap)) + side * side * 4;
    };
    Parameter cursor(kObjectMeta, kParamMeta);
    cursor.value(kMetaType, kTypeId, kMetaCursor)
        .choice(kMetaSize, kChoiceRange, kTypeInt, 1,
                {cursor_size(64), cursor_size(1), cursor_size(1024)});
    const void* parameters[] = {buffers.finish(), transform.finish(), cursor.finish()};
    lib().pw_stream_update_params(stream_, parameters, 3);
    feed_->set_ready();
  }

  // Applies a new size or orientation.
  void arrange() {
    const bool sideways = quarters_ % 2 != 0;
    converter_.configure(format_, width_, height_, sideways ? max_height_ : max_width_,
                         sideways ? max_width_ : max_height_);
    const int upright_width = sideways ? height_ : width_;
    const int upright_height = sideways ? width_ : height_;
    State& s = state();
    std::lock_guard<std::mutex> lock(s.mutex);
    Target& target = s.target;
    if (target.session != session_) return;
    if (target.width <= 0 || target.height <= 0) {
      target.width = upright_width;
      target.height = upright_height;
    } else if (target.pixel_width > 0) {
      // The portal tells the logical size only once. After a change of
      // resolution the scale stays.
      const double scale = std::sqrt(target.width * target.height / target.pixel_width /
                                     target.pixel_height);
      target.width = std::round(upright_width * scale);
      target.height = std::round(upright_height * scale);
    }
    target.pixel_width = upright_width;
    target.pixel_height = upright_height;
  }

  static const SpaMeta* find_meta(const PwBuffer* buffer, uint32_t type, size_t size) {
    for (uint32_t i = 0; i < buffer->buffer->n_metas; i++) {
      const SpaMeta& meta = buffer->buffer->metas[i];
      if (meta.type == type && meta.size >= size) return &meta;
    }
    return nullptr;
  }

  // Returns whether the pointer changed.
  bool read_cursor(const PwBuffer* buffer) {
    const SpaMeta* meta = find_meta(buffer, kMetaCursor, sizeof(SpaCursor));
    if (meta == nullptr) return false;
    const auto* bytes = static_cast<const uint8_t*>(meta->data);
    const auto* info = reinterpret_cast<const SpaCursor*>(bytes);
    const bool was_visible = std::exchange(cursor_.visible, info->id != 0);
    if (!cursor_.visible) return was_visible;
    if (info->bitmap_offset >= sizeof(SpaCursor) &&
        info->bitmap_offset + sizeof(SpaBitmap) <= meta->size) {
      const auto* bitmap = reinterpret_cast<const SpaBitmap*>(bytes + info->bitmap_offset);
      read_bitmap(*bitmap, meta->size - info->bitmap_offset);
      // Only meaningful together with a new image.
      hotspot_x_ = info->hotspot_x;
      hotspot_y_ = info->hotspot_y;
    }
    cursor_.x = info->x - hotspot_x_;
    cursor_.y = info->y - hotspot_y_;
    return true;
  }

  // `size` is what is left of the metadata from the bitmap on.
  void read_bitmap(const SpaBitmap& bitmap, size_t size) {
    cursor_.pixels.clear();
    const bool blue_first = bitmap.format == kBgra;
    const size_t line = static_cast<size_t>(bitmap.width) * 4;
    if ((!blue_first && bitmap.format != kRgba) || bitmap.offset < sizeof(SpaBitmap) ||
        bitmap.width == 0 || bitmap.width > 1024 || bitmap.height == 0 ||
        bitmap.height > 1024 || bitmap.stride < static_cast<int32_t>(line) ||
        bitmap.offset + static_cast<size_t>(bitmap.stride) * (bitmap.height - 1) + line > size) {
      return;
    }
    cursor_.width = static_cast<int>(bitmap.width);
    cursor_.height = static_cast<int>(bitmap.height);
    const auto* row = reinterpret_cast<const uint8_t*>(&bitmap) + bitmap.offset;
    for (uint32_t y = 0; y < bitmap.height; y++, row += bitmap.stride) {
      cursor_.pixels.insert(cursor_.pixels.end(), row, row + line);
    }
    if (!blue_first) return;
    for (size_t i = 0; i < cursor_.pixels.size(); i += 4) {
      std::swap(cursor_.pixels[i], cursor_.pixels[i + 2]);
    }
  }

  // The pixels of a buffer, or null when it carries none.
  const uint8_t* pixels_of(const PwBuffer* buffer, size_t* stride) const {
    if (buffer->buffer->n_datas == 0) return nullptr;
    const SpaData& data = buffer->buffer->datas[0];
    const SpaChunk& chunk = *data.chunk;
    if (data.data == nullptr || chunk.size == 0 || (chunk.flags & kChunkCorrupted) != 0 ||
        width_ < 2 || height_ < 2) {
      return nullptr;
    }
    const size_t line = static_cast<size_t>(width_) * 4;
    *stride = chunk.stride > 0 ? static_cast<size_t>(chunk.stride) : line;
    // A buffer from before a change of size is too small for the new one.
    if (*stride < line || chunk.offset + *stride * (height_ - 1) + line > data.maxsize) {
      return nullptr;
    }
    return static_cast<const uint8_t*>(data.data) + chunk.offset;
  }

  void process() {
    // While its loop thread ends, PipeWire makes this call from another one.
    std::lock_guard<std::mutex> lock(process_mutex_);
    if (stopped_) return;
    const Libraries& pw = lib();
    PwBuffer* newest = nullptr;
    const uint8_t* pixels = nullptr;
    size_t stride = 0;
    bool cursor_changed = false;
    bool empty = false;
    while (PwBuffer* buffer = pw.pw_stream_dequeue_buffer(stream_)) {
      empty = empty || (buffer->buffer->n_datas > 0 &&
                        buffer->buffer->datas[0].type == kDataNone);
      cursor_changed = read_cursor(buffer) || cursor_changed;
      size_t next_stride = 0;
      const uint8_t* next = pixels_of(buffer, &next_stride);
      if (next == nullptr) {
        pw.pw_stream_queue_buffer(stream_, buffer);
        continue;
      }
      if (newest != nullptr) pw.pw_stream_queue_buffer(stream_, newest);
      newest = buffer;
      pixels = next;
      stride = next_stride;
    }
    if (empty && !asked_again_) {
      // PipeWire sometimes hands over buffers before the desktop has put any memory
      // into them. They never get any; offering the format again makes new ones.
      asked_again_ = true;
      Parameter format = offered_format(fps_);
      const void* parameters[] = {format.finish()};
      pw.pw_stream_update_params(stream_, parameters, 1);
    }
    if (cursor_changed) feed_->set_cursor(cursor_);
    if (newest == nullptr) return;
    int quarters = 0;
    if (const SpaMeta* meta = find_meta(newest, kMetaTransform, sizeof(uint32_t))) {
      // The values past 3 are for mirrored monitors, which stay mirrored.
      quarters = static_cast<int>(*static_cast<const uint32_t*>(meta->data) % 4);
    }
    if (quarters != quarters_) {
      quarters_ = quarters;
      arrange();
    }
    converter_.convert(pixels, stride, &picture_.i420);
    pw.pw_stream_queue_buffer(stream_, newest);
    picture_.width = converter_.width;
    picture_.height = converter_.height;
    picture_.scale = static_cast<double>(converter_.width) / width_;
    picture_.quarters = quarters_;
    feed_->set_picture(&picture_);
  }

  const std::shared_ptr<Feed> feed_;
  const std::string session_;
  const int max_width_;
  const int max_height_;
  void* loop_ = nullptr;
  void* context_ = nullptr;
  void* core_ = nullptr;
  void* stream_ = nullptr;
  SpaHook listener_{};
  std::mutex process_mutex_;
  std::atomic<bool> stopped_{false};
  bool asked_again_ = false;
  int fps_ = 0;
  Converter converter_;
  Picture picture_;
  Cursor cursor_;
  int hotspot_x_ = 0;
  int hotspot_y_ = 0;
  uint32_t format_ = 0;
  int width_ = 0;
  int height_ = 0;
  int quarters_ = 0;
};

Target current_target() {
  State& s = state();
  std::lock_guard<std::mutex> lock(s.mutex);
  return s.target;
}

bool accepts(uint32_t device) { return (current_target().devices & device) != 0; }

// ---- input ----

struct InputEvent {
  enum Kind { kMove, kButton, kScroll, kKey, kRelease };
  Kind kind;
  int code;
  bool down;
  double x;
  double y;
};

// Sends input from its own thread, one call at a time. The portal handles every
// call on a thread of its own, so calls that overlap overtake each other: a
// click would land where the pointer was before.
class InputSender {
 public:
  // Never destroyed, because its thread runs until the app exits.
  static InputSender& shared() {
    static InputSender* const instance = new InputSender;
    return *instance;
  }

  void add(const InputEvent& event) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      // Only the latest position matters while an older one still waits.
      if (event.kind == InputEvent::kMove && !queue_.empty() &&
          queue_.back().kind == InputEvent::kMove) {
        queue_.back() = event;
      } else {
        queue_.push_back(event);
      }
    }
    added_.notify_one();
  }

  // Lets go of everything that is still down, and waits until that is sent. GNOME
  // does this by itself when a session closes, KDE does not.
  void release_all() {
    add({InputEvent::kRelease, 0, false, 0, 0});
    std::unique_lock<std::mutex> lock(mutex_);
    idle_.wait_for(lock, std::chrono::milliseconds(500),
                   [this] { return queue_.empty() && !busy_; });
  }

 private:
  InputSender() {
    std::thread([this] { run(); }).detach();
  }

  // Works out which of the desktops' mistakes to make up for.
  void learn_desktop() {
    const char* name = std::getenv("XDG_CURRENT_DESKTOP");
    const std::string desktop = name == nullptr ? "" : name;
    // GNOME (Mutter up to 51 at least) divides absolute positions by the scale
    // of a scaled display, while the portal refuses any beyond the logical size.
    // Most of the screen is then out of reach.
    misreads_scale_ = desktop.find("GNOME") != std::string::npos;
    if (desktop.find("KDE") == std::string::npos) return;
    // KDE turned vertical scrolling around before Plasma 6.8.
    const VariantPtr reply =
        call("org.kde.KWin", "/KWin", "org.kde.KWin", "supportInformation", nullptr);
    if (reply == nullptr || !lib().g_variant_is_of_type(reply.get(), "(s)")) return;
    const char* text = nullptr;
    lib().g_variant_get(reply.get(), "(&s)", &text);
    const char* version = std::strstr(text, "KWin version: ");
    int major = 0;
    int minor = 0;
    if (version == nullptr ||
        std::sscanf(version, "KWin version: %d.%d", &major, &minor) != 2) {
      return;
    }
    reverses_scroll_ = major < 6 || (major == 6 && minor < 8);
  }

  void run() {
    learn_desktop();
    std::unique_lock<std::mutex> lock(mutex_);
    for (;;) {
      busy_ = false;
      if (queue_.empty()) idle_.notify_all();
      added_.wait(lock, [this] { return !queue_.empty(); });
      const InputEvent event = queue_.front();
      queue_.pop_front();
      busy_ = true;
      lock.unlock();
      deliver(event);
      lock.lock();
    }
  }

  void deliver(const InputEvent& event) {
    const Target target = current_target();
    if (target.session != session_) {
      session_ = target.session;
      held_.clear();
      placed_ = false;
    }
    const uint32_t device = event.kind == InputEvent::kRelease ? kInput
                            : event.kind == InputEvent::kKey   ? kKeyboard
                                                               : kPointer;
    if ((target.devices & device) == 0) return;
    const char* session = session_.c_str();
    switch (event.kind) {
      case InputEvent::kMove:
        move(target, event.x, event.y, false);
        break;
      case InputEvent::kButton:
        move(target, event.x, event.y, event.down);
        press(event.code, event.down);
        break;
      case InputEvent::kScroll:
        notify("NotifyPointerAxis",
               lib().g_variant_new("(oa{sv}dd)", session, nullptr, event.x,
                                   reverses_scroll_ ? -event.y : event.y));
        break;
      case InputEvent::kKey:
        press(event.code, event.down);
        break;
      case InputEvent::kRelease:
        for (const int code : std::set<int>(held_)) press(code, false);
        break;
    }
  }

  // A key or a button; their evdev codes do not overlap.
  void press(int code, bool down) {
    if (down) {
      held_.insert(code);
    } else {
      held_.erase(code);
    }
    notify(code < kFirstButton ? "NotifyKeyboardKeycode" : "NotifyPointerButton",
           lib().g_variant_new("(oa{sv}iu)", session_.c_str(), nullptr, code, down ? 1u : 0u));
  }

  void move(const Target& target, double x, double y, bool exact) {
    const Libraries& g = lib();
    const char* session = session_.c_str();
    if (!misreads_scale_ || target.pixel_width <= target.width) {
      notify("NotifyPointerMotionAbsolute",
             g.g_variant_new("(oa{sv}udd)", session, nullptr, target.node, x, y));
      return;
    }
    // Next to the origin that mistake is less than a pixel, so positions are
    // reached from there by relative motion. The origin itself would open GNOME's
    // overview. Going back there for every step would be visible, and once per
    // click is enough to undo whatever the local mouse did in between.
    const bool dragging = held_.lower_bound(kFirstButton) != held_.end();
    if (!placed_ || (exact && !dragging)) {
      notify("NotifyPointerMotionAbsolute",
             g.g_variant_new("(oa{sv}udd)", session, nullptr, target.node, 1.0, 1.0));
      x_ = target.width / target.pixel_width;
      y_ = x_;
      placed_ = true;
    }
    notify("NotifyPointerMotion",
           g.g_variant_new("(oa{sv}dd)", session, nullptr, x - x_, y - y_));
    x_ = x;
    y_ = y;
  }

  static void notify(const char* method, Variant* arguments) {
    call(kPortalName, kPortalPath, kRemoteDesktop, method, arguments);
  }

  static constexpr int kFirstButton = 0x110;

  std::mutex mutex_;
  std::condition_variable added_;
  std::condition_variable idle_;
  std::deque<InputEvent> queue_;
  bool busy_ = false;
  // The rest belongs to the sender's thread.
  bool misreads_scale_ = false;
  bool reverses_scroll_ = false;
  std::string session_;
  std::set<int> held_;
  bool placed_ = false;
  double x_ = 0;
  double y_ = 0;
};

// Ends input for a session, letting go of whatever is still down.
void stop_input(const std::string& session) {
  const Target target = current_target();
  if (target.session != session) return;
  if (target.devices != 0) InputSender::shared().release_all();
  State& s = state();
  std::lock_guard<std::mutex> lock(s.mutex);
  if (s.target.session == session) s.target = {};
}

// ---- one shared screen ----

class PortalCapture final : public mc::ScreenCapture {
 public:
  PortalCapture(bool for_assistance, const std::atomic<bool>& cancelled)
      : for_assistance_(for_assistance), cancelled_(cancelled) {}

  ~PortalCapture() override {
    stop_input(session_);
    {
      State& s = state();
      std::lock_guard<std::mutex> lock(s.mutex);
      s.sessions.erase(session_);
      // A start that failed leaves the share it was meant to replace.
      if (!started_ && s.target.session.empty() && s.sessions.count(replaced_.session) != 0) {
        s.target = replaced_;
      }
    }
    feed_->stop();
    video_.reset();
    if (!session_.empty()) close_object(session_, kSession);
  }

  bool start(Offer offer, int width, int height, int fps, mc::ScreenFrame on_frame,
             std::function<void()> on_ended, std::string* error) {
    const Libraries& g = lib();
    offer.input = offer.input && for_assistance_;
    deadline_ = Clock::now() + std::chrono::seconds(60);
    finish_until_ = Clock::now() + std::chrono::seconds(1);
    *error = "screen capture unavailable";

    // A session that also carries input is made and started by the interface for
    // remote control; the screen is then added to it.
    const char* owner = offer.input ? kRemoteDesktop : kScreenCast;
    if (!create_session(owner)) return false;
    if (offer.input && !select_devices()) return false;
    if (!select_screen(offer)) return false;
    // This is the step that can show a dialog. Only with a remembered permission is
    // it as quick as the others.
    if (!restoring_) {
      if (cancelled_) return false;
      finish_until_ = Clock::now();
    }

    const std::string token = new_token();
    Options options;
    options.add("handle_token", token.c_str());
    const Answer answer = request(
        owner, "Start", token,
        g.g_variant_new("(osa{sv})", session_.c_str(), "", options.get()));
    if (!answer.arrived || answer.code != 0) {
      *error = "permission";
      return false;
    }
    Target target = read_target(offer, answer.results.get());
    if (target.node == 0) return false;
    // Keys held in the share this replaces would stay down there.
    if (current_target().devices != 0) InputSender::shared().release_all();
    {
      State& s = state();
      std::lock_guard<std::mutex> lock(s.mutex);
      replaced_ = std::exchange(s.target, target);
    }

    void* descriptors = nullptr;
    const VariantPtr reply =
        call(kPortalName, kPortalPath, kScreenCast, "OpenPipeWireRemote",
             g.g_variant_new("(oa{sv})", session_.c_str(), nullptr), &descriptors);
    if (reply == nullptr || descriptors == nullptr) return false;
    int index = 0;
    g.g_variant_get(reply.get(), "(h)", &index);
    const int fd = g.g_unix_fd_list_get(descriptors, index, nullptr);
    g.g_object_unref(descriptors);
    if (fd < 0) return false;
    video_ = std::make_unique<VideoStream>(feed_, session_, width, height);
    if (!video_->start(fd, target.node, fps) ||
        !feed_->wait_ready(Clock::now() + std::chrono::seconds(5), cancelled_)) {
      return false;
    }
    feed_->start(fps, std::move(on_frame),
                 [session = session_, on_ended = std::move(on_ended)] {
                   stop_input(session);
                   on_ended();
                 });
    started_ = true;
    error->clear();
    return true;
  }

 private:
  // Calls a method that answers with a signal, because it may ask the user first.
  // The signal's path follows from our bus name and `token`.
  Answer request(const char* interface, const char* method, const std::string& token,
                 Variant* arguments) {
    State& s = state();
    std::string sender = lib().g_dbus_connection_get_unique_name(s.bus) + 1;
    std::replace(sender.begin(), sender.end(), '.', '_');
    const std::string path =
        std::string(kPortalPath) + "/request/" + sender + "/" + token;
    {
      std::lock_guard<std::mutex> lock(s.mutex);
      s.requests[path];
    }
    const bool called =
        call(kPortalName, kPortalPath, interface, method, arguments) != nullptr;
    Answer answer;
    {
      std::unique_lock<std::mutex> lock(s.mutex);
      const auto entry = s.requests.find(path);
      while (called && !entry->second.arrived && Clock::now() < deadline_ &&
             !(cancelled_ && Clock::now() >= finish_until_)) {
        s.answered.wait_for(lock, std::chrono::milliseconds(50));
      }
      answer = std::move(entry->second);
      s.requests.erase(entry);
    }
    // Takes an unanswered dialog off the screen.
    if (called && !answer.arrived) close_object(path, kRequest);
    return answer;
  }

  bool create_session(const char* interface) {
    const std::string token = new_token();
    Options options;
    options.add("handle_token", token.c_str());
    options.add("session_handle_token", token.c_str());
    const Answer answer = request(interface, "CreateSession", token,
                                  lib().g_variant_new("(a{sv})", options.get()));
    const char* path = nullptr;
    if (!answer.arrived || answer.code != 0 ||
        !lib().g_variant_lookup(answer.results.get(), "session_handle", "&s", &path)) {
      return false;
    }
    session_ = path;
    State& s = state();
    std::lock_guard<std::mutex> lock(s.mutex);
    s.sessions[session_] = feed_;
    return true;
  }

  // Asks the portal to remember the permission, so that a trusted contact can
  // connect while nobody is here to answer the dialog.
  bool select_remembered(const char* interface, const char* method,
                         const std::function<void(Options*)>& describe) {
    if (cancelled_) return false;
    const std::string saved = take_token();
    // From here on the portal has forgotten the permission, and stores it again only
    // when the start is complete.
    restoring_ = !saved.empty();
    const auto select = [&](const std::string& restore) {
      const std::string token = new_token();
      Options options;
      options.add("handle_token", token.c_str());
      options.add("persist_mode", kPersistUntilRevoked);
      if (!restore.empty()) options.add("restore_token", restore.c_str());
      describe(&options);
      const Answer answer =
          request(interface, method, token,
                  lib().g_variant_new("(oa{sv})", session_.c_str(), options.get()));
      return answer.arrived && answer.code == 0;
    };
    // The portal rejects the whole call when the token is damaged.
    return (!saved.empty() && select(saved)) || select("");
  }

  bool select_devices() {
    return select_remembered(kRemoteDesktop, "SelectDevices", [](Options* options) {
      options->add("types", kInput);
    });
  }

  bool select_screen(const Offer& offer) {
    const auto describe = [&](Options* options) {
      options->add("types", kMonitor);
      if (offer.cursor) options->add("cursor_mode", kCursorEmbedded);
    };
    if (for_assistance_ && !offer.input) {
      return select_remembered(kScreenCast, "SelectSources", describe);
    }
    // With input, the permission is remembered with the devices.
    const std::string token = new_token();
    Options options;
    options.add("handle_token", token.c_str());
    describe(&options);
    const Answer answer =
        request(kScreenCast, "SelectSources", token,
                lib().g_variant_new("(oa{sv})", session_.c_str(), options.get()));
    return answer.arrived && answer.code == 0;
  }

  Target read_target(const Offer& offer, Variant* results) const {
    const Libraries& g = lib();
    Target target;
    target.session = session_;
    target.asked_input = offer.input;
    g.g_variant_lookup(results, "devices", "u", &target.devices);
    // GNOME's dialog leaves input off by default and still offers to remember
    // the answer. Remembering that would rule out control for good, because the
    // dialog would never come back.
    const char* restore = nullptr;
    if (for_assistance_ && (!offer.input || (target.devices & kInput) == kInput) &&
        g.g_variant_lookup(results, "restore_token", "&s", &restore)) {
      save_token(restore);
    }
    const VariantPtr streams(g.g_variant_lookup_value(results, "streams", "a(ua{sv})"));
    if (streams == nullptr || g.g_variant_n_children(streams.get()) == 0) return target;
    Variant* properties = nullptr;
    g.g_variant_get_child(streams.get(), 0, "(u@a{sv})", &target.node, &properties);
    const VariantPtr owned(properties);
    int32_t width = 0;
    int32_t height = 0;
    if (g.g_variant_lookup(properties, "size", "(ii)", &width, &height)) {
      target.width = width;
      target.height = height;
    }
    return target;
  }

  const std::shared_ptr<Feed> feed_ = std::make_shared<Feed>();
  std::unique_ptr<VideoStream> video_;
  std::string session_;
  Target replaced_;
  bool started_ = false;
  Clock::time_point deadline_;
  // Cancelling waits this long for an answer that needs no dialog. A session given
  // up while the portal makes it would stay open, and a remembered permission given
  // up half way would be lost.
  Clock::time_point finish_until_;
  bool restoring_ = false;
  const bool for_assistance_;
  // Only used while starting; the caller's flag may be gone later.
  const std::atomic<bool>& cancelled_;
};

}  // namespace

namespace mc {
namespace portal {

bool available() { return offered().screen; }

bool can_control() {
  // The user can share the screen and still refuse input.
  const Target target = current_target();
  if (target.asked_input) return (target.devices & kInput) == kInput;
  return offered().input;
}

int displays(mc_display* out, int capacity) {
  if (capacity < 1 || !available()) return 0;
  const Target target = current_target();
  out[0] = {};
  out[0].id = 1;
  out[0].width = target.width;
  out[0].height = target.height;
  out[0].pixel_width = target.pixel_width;
  out[0].pixel_height = target.pixel_height;
  out[0].primary = 1;
  return 1;
}

std::unique_ptr<ScreenCapture> start_screen_capture(int64_t, int width, int height, int fps,
                                                    bool for_assistance, ScreenFrame on_frame,
                                                    std::function<void()> on_ended,
                                                    const std::atomic<bool>& cancelled,
                                                    std::string* error) {
  const Offer offer = offered();
  if (!offer.screen) {
    *error = "unsupported";
    return nullptr;
  }
  auto capture = std::make_unique<PortalCapture>(for_assistance, cancelled);
  if (!capture->start(offer, width, height, fps, std::move(on_frame), std::move(on_ended),
                      error)) {
    return nullptr;
  }
  return capture;
}

void input_move(double x, double y) {
  if (!accepts(kPointer)) return;
  InputSender::shared().add({InputEvent::kMove, 0, false, x, y});
}

void input_button(int button, bool down, double x, double y) {
  // Left, right, middle, back, forward as evdev numbers them.
  static constexpr int kButtons[] = {0x110, 0x111, 0x112, 0x113, 0x114};
  if (!accepts(kPointer) || button < 0 || button > 4) return;
  InputSender::shared().add({InputEvent::kButton, kButtons[button], down, x, y});
}

void input_scroll(double dx, double dy) {
  if (!accepts(kPointer)) return;
  // Wayland counts 10 for a wheel click, which is about 50 logical pixels.
  InputSender::shared().add({InputEvent::kScroll, 0, false, dx / 5, dy / 5});
}

void input_key(int code, bool down) {
  if (!accepts(kKeyboard) || code < 8) return;
  InputSender::shared().add({InputEvent::kKey, code - 8, down, 0, 0});
}

}  // namespace portal
}  // namespace mc
