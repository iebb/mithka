#include "mithka_call.h"

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <shared_mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "ntgcalls/ntgcalls.h"
#include "platform.h"

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#else
#include <dlfcn.h>
#endif

namespace {

constexpr int kSampleRate = 48000;
constexpr int kFrameSamples = kSampleRate / 100;
constexpr int kMaxScreenWidth = 1920;
constexpr int kMaxScreenHeight = 1080;
constexpr int kScreenFps = 30;
constexpr size_t kMaxEarlySignaling = 128;

#define MC_NTG_SYMBOLS(X)            \
  X(ntg_get_version)                 \
  X(ntg_last_error)                  \
  X(ntg_instance_create)             \
  X(ntg_instance_destroy)            \
  X(ntg_media_devices_free)          \
  X(ntg_protocol_free)               \
  X(ntg_string_free)                 \
  X(ntg_create_p2p_call)             \
  X(ntg_skip_exchange)               \
  X(ntg_connect_p2p)                 \
  X(ntg_create_call)                 \
  X(ntg_connect)                     \
  X(ntg_add_incoming_video)          \
  X(ntg_remove_incoming_video)       \
  X(ntg_set_stream_sources)          \
  X(ntg_mute)                        \
  X(ntg_unmute)                      \
  X(ntg_stop)                        \
  X(ntg_get_media_devices)           \
  X(ntg_get_protocol)                \
  X(ntg_send_signaling_data)         \
  X(ntg_send_external_frame)         \
  X(ntg_on_stream_end_callback)      \
  X(ntg_on_connection_change_callback) \
  X(ntg_on_frames_callback)          \
  X(ntg_on_signaling_data_callback)  \
  X(ntg_on_remote_source_change_callback)

struct Api {
#define MC_FIELD(name) decltype(&::name) name = nullptr;
  MC_NTG_SYMBOLS(MC_FIELD)
#undef MC_FIELD
  // Only in builds carrying patches/ntgcalls-data-messages.patch.
  decltype(&::ntg_send_data_message) ntg_send_data_message = nullptr;
  decltype(&::ntg_on_data_message_callback) ntg_on_data_message_callback = nullptr;
  bool ready = false;
};
Api api;

#if defined(_WIN32)
using Library = HMODULE;
Library library_of(const void* address) {
  HMODULE module = nullptr;
  GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                         GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                     static_cast<LPCWSTR>(address), &module);
  return module;
}
void* symbol(Library library, const char* name) {
  return reinterpret_cast<void*>(GetProcAddress(library, name));
}
#else
using Library = void*;
Library library_of(const void* address) {
  Dl_info info{};
  if (dladdr(address, &info) == 0 || info.dli_fname == nullptr) return nullptr;
  return dlopen(info.dli_fname, RTLD_NOW | RTLD_NOLOAD);
}
void* symbol(Library library, const char* name) { return dlsym(library, name); }
#endif

std::string last_error() {
  const char* text = api.ntg_last_error();
  return text == nullptr || *text == 0 ? "engine error" : text;
}

// I420 with limited-range BT.601, which is what WebRTC's own renderers assume.
void i420_to_rgba(const uint8_t* source, int width, int height, uint8_t* out) {
  const int chroma_width = (width + 1) / 2;
  const int chroma_height = (height + 1) / 2;
  const uint8_t* y_plane = source;
  const uint8_t* u_plane = y_plane + static_cast<size_t>(width) * height;
  const uint8_t* v_plane = u_plane + static_cast<size_t>(chroma_width) * chroma_height;
  const auto clamp = [](int value) {
    return static_cast<uint8_t>(std::min(255, std::max(0, value)));
  };
  for (int row = 0; row < height; row++) {
    const uint8_t* y = y_plane + static_cast<size_t>(row) * width;
    const uint8_t* u = u_plane + static_cast<size_t>(row / 2) * chroma_width;
    const uint8_t* v = v_plane + static_cast<size_t>(row / 2) * chroma_width;
    uint8_t* pixel = out + static_cast<size_t>(row) * width * 4;
    for (int column = 0; column < width; column++) {
      const int luma = (y[column] - 16) * 298 + 128;
      const int blue = u[column >> 1] - 128;
      const int red = v[column >> 1] - 128;
      pixel[column * 4] = clamp((luma + 409 * red) >> 8);
      pixel[column * 4 + 1] = clamp((luma - 100 * blue - 208 * red) >> 8);
      pixel[column * 4 + 2] = clamp((luma + 516 * blue) >> 8);
      pixel[column * 4 + 3] = 255;
    }
  }
}

size_t i420_size(int width, int height) {
  return static_cast<size_t>(width) * height +
         2 * static_cast<size_t>((width + 1) / 2) * ((height + 1) / 2);
}

struct DeviceMetadata {
  std::string microphone;
  std::string speaker;
  std::vector<std::string> cameras;
};

DeviceMetadata read_devices() {
  DeviceMetadata result;
#if defined(__APPLE__)
  // An empty id follows the system's default device.
  result.microphone = R"({"is_microphone":true,"uid":""})";
  result.speaker = R"({"is_microphone":false,"uid":""})";
#elif defined(__linux__)
  // PulseAudio and PipeWire resolve these names to the current default.
  result.microphone = R"({"is_microphone":true,"id":"@DEFAULT_SOURCE@"})";
  result.speaker = R"({"is_microphone":false,"id":"@DEFAULT_SINK@"})";
#endif
  ntg_media_devices devices{};
  if (api.ntg_get_media_devices(&devices) != NTG_OK) return result;
#if !defined(__APPLE__)
  const auto pick = [](const ntg_device_info* list, size_t count, std::string* out) {
    for (size_t i = 0; i < count; i++) {
      const std::string metadata = list[i].metadata == nullptr ? "" : list[i].metadata;
#if defined(_WIN32)
      // The list starts with the entry that follows the default device.
      if (i == 0) *out = metadata;
#else
      // Without a sound server the engine lists raw ALSA devices, which have no
      // alias for the default; take the first.
      if (metadata.find("\"hw:") != std::string::npos) {
        *out = metadata;
        return;
      }
#endif
    }
  };
  pick(devices.microphone, devices.microphone_len, &result.microphone);
  pick(devices.speaker, devices.speaker_len, &result.speaker);
#endif
  for (size_t i = 0; i < devices.camera_len; i++) {
    if (devices.camera[i].metadata != nullptr) {
      result.cameras.emplace_back(devices.camera[i].metadata);
    }
  }
  api.ntg_media_devices_free(&devices);
  return result;
}

std::pair<int, int> fit_screen(int width, int height) {
  if (width <= 0 || height <= 0) return {kMaxScreenWidth, kMaxScreenHeight};
  const double scale = std::min({1.0, static_cast<double>(kMaxScreenWidth) / width,
                                 static_cast<double>(kMaxScreenHeight) / height});
  return {std::max(2, static_cast<int>(width * scale) & ~1),
          std::max(2, static_cast<int>(height * scale) & ~1)};
}

struct Server {
  int64_t id;
  std::string ipv4, ipv6, username, password;
  std::vector<uint8_t> peer_tag;
  uint16_t port;
  bool turn, stun, tcp;
};

struct Frame {
  uint8_t* rgba = nullptr;
  int width = 0;
  int height = 0;
  int rotation = 0;
};

}  // namespace

struct mc_engine {
  explicit mc_engine(mc_event_cb cb) : callback(cb) {
    std::thread([this] { run(); }).detach();
  }

  // ---- worker ----
  std::mutex queue_mutex;
  std::condition_variable queue_ready;
  std::deque<std::function<void()>> queue;
  bool closing = false;

  void post(std::function<void()> task) {
    {
      std::lock_guard<std::mutex> lock(queue_mutex);
      if (closing) return;
      queue.push_back(std::move(task));
    }
    queue_ready.notify_one();
  }

  void run();

  // ---- events ----
  std::mutex callback_mutex;
  mc_event_cb callback;

  void emit(int32_t type, int64_t a = 0, int64_t b = 0, const void* data = nullptr,
            size_t length = 0) {
    std::lock_guard<std::mutex> lock(callback_mutex);
    if (callback == nullptr) return;
    uint8_t* copy = nullptr;
    if (data != nullptr && length > 0) {
      copy = static_cast<uint8_t*>(std::malloc(length));
      if (copy == nullptr) return;
      std::memcpy(copy, data, length);
    }
    callback(type, a, b, copy, static_cast<int64_t>(length));
  }

  void result(int64_t request, bool ok, const std::string& text = "") {
    if (request == 0) return;
    emit(MC_EVENT_RESULT, request, ok ? 0 : 1, text.data(), text.size());
  }

  // ---- call state, worker thread only unless noted ----
  // Shared by callers on other threads, exclusive while the instance dies.
  std::shared_mutex instance_mutex;
  ntg_instance* ntg = nullptr;
  std::atomic<int64_t> call{0};
  int64_t next_call = 1;
  bool group = false;
  std::vector<std::vector<uint8_t>> early_signaling;

  bool microphone_open = true;
  bool muted = false;
  bool camera_enabled = false;
  int camera_index = 0;

  // What a capture's own thread may tell. It is heard only while its share is the
  // one that counts: not before it has taken over, and not once it is replaced.
  struct CaptureVoice {
    std::atomic<bool> live{false};
    std::atomic<bool> ended{false};
    std::atomic<bool> told{false};
  };
  struct SharedScreen {
    int64_t display = -1;
    bool is_test = false;
    std::pair<int, int> size{0, 0};
    std::shared_ptr<CaptureVoice> voice = std::make_shared<CaptureVoice>();
    // Null where the engine's own capturer is used.
    std::unique_ptr<mc::ScreenCapture> capture;
  };
  SharedScreen screen;
  void tell_ended(CaptureVoice& voice) {
    if (voice.live && voice.ended && !voice.told.exchange(true)) {
      emit(MC_EVENT_CAPTURE_ENDED, NTG_STREAM_DEVICE_SCREEN);
    }
  }

  // Starting a capture can wait for the user to answer a system dialog. That
  // happens on a thread of its own, because muting or ending the call must not
  // wait for it.
  struct ScreenStart {
    int64_t request;
    SharedScreen screen;
    std::atomic<bool> cancelled{false};
    std::string error;
    std::thread thread;
  };
  std::shared_ptr<ScreenStart> screen_start;
  void start_screen(int64_t request, const mc_display& display, bool for_assistance);
  void finish_screen(const std::shared_ptr<ScreenStart>& start);
  void cancel_screen_start();
  void stop_screen();

  std::mutex voice_mutex;  // any thread
  std::shared_ptr<mc::VoiceIO> voice;

  bool ensure_instance();
  bool begin_call();
  void end_call();
  bool apply_capture(std::string* error);
  bool apply_playback(std::string* error);
  bool apply_sources(std::string* error);
  void sync_voice();
  void apply_muted() {
    bool changed = false;
    if (muted) {
      api.ntg_mute(ntg, call, &changed);
    } else {
      api.ntg_unmute(ntg, call, &changed);
    }
  }
  void push_screen(const uint8_t* i420, int width, int height);

  // ---- frames, any thread ----
  std::mutex frames_mutex;
  std::set<int64_t> watched;
  std::map<int64_t, Frame> frames;

  void show(int64_t slot, const ntg_frame& frame);
  void clear_frames() {
    std::lock_guard<std::mutex> lock(frames_mutex);
    for (auto& entry : frames) std::free(entry.second.rgba);
    frames.clear();
  }

  void on_frames(ntg_stream_mode mode, ntg_stream_device device,
                 const ntg_frame* list, size_t count);
};

namespace {
std::mutex registry_mutex;
std::set<mc_engine*> registry;
}  // namespace

void mc_engine::run() {
  for (;;) {
    std::function<void()> task;
    {
      std::unique_lock<std::mutex> lock(queue_mutex);
      queue_ready.wait(lock, [this] { return closing || !queue.empty(); });
      if (queue.empty()) break;
      task = std::move(queue.front());
      queue.pop_front();
    }
    task();
  }
  end_call();
  ntg_instance* dying = nullptr;
  {
    std::unique_lock<std::shared_mutex> lock(instance_mutex);
    dying = std::exchange(ntg, nullptr);
  }
  if (dying != nullptr) api.ntg_instance_destroy(dying);
  clear_frames();
  {
    std::lock_guard<std::mutex> lock(registry_mutex);
    registry.erase(this);
  }
  emit(MC_EVENT_CLOSED);
  delete this;
}

bool mc_engine::ensure_instance() {
  if (ntg != nullptr) return true;
  ntg_instance* created = api.ntg_instance_create();
  if (created == nullptr) return false;
  api.ntg_on_signaling_data_callback(
      created,
      [](ntg_instance*, int64_t id, const uint8_t* data, size_t length, void* user) {
        auto* self = static_cast<mc_engine*>(user);
        if (id == self->call) self->emit(MC_EVENT_SIGNALING, 0, 0, data, length);
      },
      this);
  api.ntg_on_connection_change_callback(
      created,
      [](ntg_instance*, int64_t id, ntg_connection_info info, void* user) {
        auto* self = static_cast<mc_engine*>(user);
        if (id == self->call) self->emit(MC_EVENT_STATE, info.state, info.kind);
      },
      this);
  api.ntg_on_remote_source_change_callback(
      created,
      [](ntg_instance*, int64_t id, ntg_remote_source source, void* user) {
        auto* self = static_cast<mc_engine*>(user);
        if (id == self->call) {
          self->emit(MC_EVENT_REMOTE_SOURCE, source.device, source.state);
        }
      },
      this);
  api.ntg_on_stream_end_callback(
      created,
      [](ntg_instance*, int64_t id, ntg_stream_type, ntg_stream_device device,
         void* user) {
        auto* self = static_cast<mc_engine*>(user);
        if (id == self->call) self->emit(MC_EVENT_CAPTURE_ENDED, device);
      },
      this);
  api.ntg_on_frames_callback(
      created,
      [](ntg_instance*, int64_t id, ntg_stream_mode mode, ntg_stream_device device,
         const ntg_frame* list, size_t count, void* user) {
        auto* self = static_cast<mc_engine*>(user);
        if (id == self->call) self->on_frames(mode, device, list, count);
      },
      this);
  if (api.ntg_on_data_message_callback != nullptr) {
    api.ntg_on_data_message_callback(
        created,
        [](ntg_instance*, int64_t id, const uint8_t* data, size_t length, void* user) {
          auto* self = static_cast<mc_engine*>(user);
          if (id == self->call) self->emit(MC_EVENT_DATA_MESSAGE, 0, 0, data, length);
        },
        this);
  }
  std::unique_lock<std::shared_mutex> lock(instance_mutex);
  ntg = created;
  return true;
}

bool mc_engine::begin_call() {
  end_call();
  if (!ensure_instance()) return false;
  call = next_call++;
  return true;
}

void mc_engine::end_call() {
  // Capture stops before the call does, so nothing is recorded past its end.
  stop_screen();
  {
    std::shared_ptr<mc::VoiceIO> stopping;
    {
      std::lock_guard<std::mutex> lock(voice_mutex);
      stopping = std::move(voice);
      voice = nullptr;
    }
  }
  const int64_t ending = call.exchange(0);
  if (ending != 0 && ntg != nullptr) api.ntg_stop(ntg, ending);
  group = false;
  early_signaling.clear();
  clear_frames();
}

void mc_engine::start_screen(int64_t request, const mc_display& display,
                             bool for_assistance) {
  auto start = std::make_shared<ScreenStart>();
  start->request = request;
  start->screen.display = display.id;
  start->screen.size = fit_screen(display.pixel_width, display.pixel_height);
  screen_start = start;
  start->thread = std::thread([this, start, for_assistance] {
    const auto voice = start->screen.voice;
    start->screen.capture = mc::start_screen_capture(
        start->screen.display, start->screen.size.first, start->screen.size.second, kScreenFps,
        for_assistance,
        [this, voice](const uint8_t* i420, int w, int h) {
          if (voice->live) push_screen(i420, w, h);
        },
        [this, voice] {
          voice->ended = true;
          tell_ended(*voice);
        },
        start->cancelled, &start->error);
    post([this, start] { finish_screen(start); });
  });
}

void mc_engine::finish_screen(const std::shared_ptr<ScreenStart>& start) {
  if (screen_start != start) return;  // Cancelled in the meantime.
  screen_start = nullptr;
  start->thread.join();
  if (!start->error.empty()) {
    result(start->request, false, start->error);
    return;
  }
  const bool replaces = screen.display >= 0 || screen.is_test;
  std::swap(screen, start->screen);
  std::string error;
  if (apply_capture(&error)) {
    start->screen.voice->live = false;
    start->screen = {};
    result(start->request, true);
    screen.voice->live = true;
    tell_ended(*screen.voice);
    return;
  }
  std::swap(screen, start->screen);
  start->screen = {};
  std::string ignored;
  if (!apply_capture(&ignored) && replaces) {
    screen = {};
    emit(MC_EVENT_CAPTURE_ENDED, NTG_STREAM_DEVICE_SCREEN);
  }
  result(start->request, false, error);
}

void mc_engine::cancel_screen_start() {
  if (screen_start == nullptr) return;
  screen_start->cancelled = true;
  screen_start->thread.join();
  // The queued finish_screen still holds this, so it would go on recording.
  screen_start->screen = {};
  result(screen_start->request, false, "cancelled");
  screen_start = nullptr;
}

void mc_engine::stop_screen() {
  cancel_screen_start();
  screen = {};
}

void mc_engine::sync_voice() {
  bool running;
  {
    std::lock_guard<std::mutex> lock(voice_mutex);
    running = voice != nullptr;
  }
  if (microphone_open == running) return;
  std::shared_ptr<mc::VoiceIO> next;
  if (microphone_open) {
    next = mc::start_voice_io([this](const int16_t* samples) {
      const int64_t id = call;
      if (id == 0) return;
      std::shared_lock<std::shared_mutex> lock(instance_mutex, std::try_to_lock);
      if (!lock.owns_lock() || ntg == nullptr) return;
      ntg_frame_data data{};
      data.codec = NTG_CODEC_PCM;
      api.ntg_send_external_frame(ntg, id, NTG_STREAM_DEVICE_MICROPHONE,
                                  reinterpret_cast<const uint8_t*>(samples),
                                  kFrameSamples * sizeof(int16_t), data);
    });
  }
  std::shared_ptr<mc::VoiceIO> previous;
  std::lock_guard<std::mutex> lock(voice_mutex);
  previous = std::exchange(voice, std::move(next));
}

bool mc_engine::apply_capture(std::string* error) {
  const DeviceMetadata devices = read_devices();
  ntg_format pcm = NTG_FORMAT_PCM;
  ntg_format i420 = NTG_FORMAT_I420;
  bool external_audio;
  {
    std::lock_guard<std::mutex> lock(voice_mutex);
    external_audio = voice != nullptr;
  }

  ntg_audio_description microphone{};
  std::string microphone_input = external_audio ? "" : devices.microphone;
  microphone.media_source =
      external_audio ? NTG_MEDIA_SOURCE_EXTERNAL : NTG_MEDIA_SOURCE_DEVICE;
  microphone.sample_rate = kSampleRate;
  microphone.channel_count = 1;
  microphone.input = microphone_input.data();
  microphone.keep_open = true;
  microphone.format = external_audio ? &pcm : nullptr;

  ntg_video_description camera{};
  std::string camera_input;
  if (!devices.cameras.empty()) {
    camera_input = devices.cameras[camera_index % devices.cameras.size()];
  }
  camera.media_source = NTG_MEDIA_SOURCE_DEVICE;
  camera.width = 1280;
  camera.height = 720;
  camera.fps = 30;
  camera.input = camera_input.data();
  camera.keep_open = true;

  ntg_video_description shared{};
  const bool sharing = screen.display >= 0 || screen.is_test;
  const bool external_screen = screen.capture != nullptr || screen.is_test;
  std::string screen_input =
      external_screen ? ""
                      : "{\"id\":" + std::to_string(screen.display) +
                            ",\"display_id\":" + std::to_string(screen.display) + "}";
  shared.media_source =
      external_screen ? NTG_MEDIA_SOURCE_EXTERNAL : NTG_MEDIA_SOURCE_DESKTOP;
  shared.width = static_cast<int16_t>(screen.size.first);
  shared.height = static_cast<int16_t>(screen.size.second);
  shared.fps = kScreenFps;
  shared.input = screen_input.data();
  shared.keep_open = true;
  shared.format = external_screen ? &i420 : nullptr;

  const bool has_microphone =
      microphone_open && (external_audio || !microphone_input.empty());
  ntg_media_description media{};
  media.microphone = has_microphone ? &microphone : nullptr;
  // The engine sends one picture per 1:1 call, so a shared screen wins.
  media.screen = sharing ? &shared : nullptr;
  media.camera =
      camera_enabled && !sharing && !camera_input.empty() ? &camera : nullptr;

  if (camera_enabled && !sharing && media.camera == nullptr) {
    camera_enabled = false;
    emit(MC_EVENT_CAPTURE_ENDED, NTG_STREAM_DEVICE_CAMERA);
  }
  if (api.ntg_set_stream_sources(ntg, call, NTG_STREAM_MODE_CAPTURE, media) == NTG_OK) {
    return true;
  }
  *error = last_error();

  // A device that will not open must not cost the whole call.
  if (media.camera != nullptr) {
    camera_enabled = false;
    media.camera = nullptr;
    emit(MC_EVENT_CAPTURE_ENDED, NTG_STREAM_DEVICE_CAMERA);
    if (api.ntg_set_stream_sources(ntg, call, NTG_STREAM_MODE_CAPTURE, media) == NTG_OK) {
      return true;
    }
  }
  if (media.microphone != nullptr) {
    media.microphone = nullptr;
    emit(MC_EVENT_CAPTURE_ENDED, NTG_STREAM_DEVICE_MICROPHONE);
    if (api.ntg_set_stream_sources(ntg, call, NTG_STREAM_MODE_CAPTURE, media) == NTG_OK) {
      return true;
    }
  }
  return false;
}

bool mc_engine::apply_playback(std::string* error) {
  const DeviceMetadata devices = read_devices();
  ntg_format pcm = NTG_FORMAT_PCM;
  ntg_format i420 = NTG_FORMAT_I420;
  bool external_audio;
  {
    std::lock_guard<std::mutex> lock(voice_mutex);
    external_audio = voice != nullptr;
  }
  ntg_audio_description speaker{};
  std::string speaker_input = external_audio ? "" : devices.speaker;
  speaker.media_source =
      external_audio ? NTG_MEDIA_SOURCE_EXTERNAL : NTG_MEDIA_SOURCE_DEVICE;
  speaker.sample_rate = kSampleRate;
  speaker.channel_count = 1;
  speaker.input = speaker_input.data();
  speaker.keep_open = true;
  speaker.format = external_audio ? &pcm : nullptr;

  char empty[] = "";
  ntg_video_description video{};
  video.media_source = NTG_MEDIA_SOURCE_EXTERNAL;
  video.input = empty;
  video.keep_open = true;
  video.format = &i420;
  ntg_video_description presentation = video;

  ntg_media_description media{};
  // Incoming audio belongs to the "microphone" device in playback mode: only
  // that stream is connected to the peer's track.
  media.microphone = external_audio || !speaker_input.empty() ? &speaker : nullptr;
  media.camera = &video;
  media.screen = &presentation;
  if (api.ntg_set_stream_sources(ntg, call, NTG_STREAM_MODE_PLAYBACK, media) == NTG_OK) {
    return true;
  }
  *error = last_error();
  media.microphone = nullptr;
  return api.ntg_set_stream_sources(ntg, call, NTG_STREAM_MODE_PLAYBACK, media) == NTG_OK;
}

bool mc_engine::apply_sources(std::string* error) {
  sync_voice();
  return apply_capture(error) && apply_playback(error);
}

void mc_engine::push_screen(const uint8_t* i420, int width, int height) {
  const int64_t id = call;
  if (id == 0) return;
  std::shared_lock<std::shared_mutex> lock(instance_mutex, std::try_to_lock);
  if (!lock.owns_lock() || ntg == nullptr) return;
  ntg_frame_data data{};
  data.width = static_cast<uint16_t>(width);
  data.height = static_cast<uint16_t>(height);
  data.codec = NTG_CODEC_I420;
  data.keyframe = true;
  api.ntg_send_external_frame(ntg, id, NTG_STREAM_DEVICE_SCREEN, i420,
                              i420_size(width, height), data);
}

void mc_engine::show(int64_t slot, const ntg_frame& frame) {
  const int width = frame.frame_data.width;
  const int height = frame.frame_data.height;
  if (width <= 0 || height <= 0 || frame.data_len < i420_size(width, height)) return;
  {
    // Drop the frame while the last one is still waiting, so a busy UI slows
    // the picture down instead of building a queue.
    std::lock_guard<std::mutex> lock(frames_mutex);
    if (watched.count(slot) == 0 || frames.count(slot) != 0) return;
  }
  auto* rgba = static_cast<uint8_t*>(
      std::malloc(static_cast<size_t>(width) * height * 4));
  if (rgba == nullptr) return;
  i420_to_rgba(frame.data, width, height, rgba);
  {
    std::lock_guard<std::mutex> lock(frames_mutex);
    if (watched.count(slot) == 0 || frames.count(slot) != 0) {
      std::free(rgba);
      return;
    }
    frames[slot] = Frame{rgba, width, height,
                         static_cast<int>(frame.frame_data.rotation) * 90};
  }
  emit(MC_EVENT_FRAME, slot);
}

void mc_engine::on_frames(ntg_stream_mode mode, ntg_stream_device device,
                          const ntg_frame* list, size_t count) {
  if (mode == NTG_STREAM_MODE_CAPTURE) {
    if (device == NTG_STREAM_DEVICE_CAMERA && count > 0) show(MC_SLOT_LOCAL_CAMERA, list[0]);
    return;
  }
  if (device == NTG_STREAM_DEVICE_MICROPHONE || device == NTG_STREAM_DEVICE_SPEAKER) {
    std::shared_ptr<mc::VoiceIO> output;
    {
      std::lock_guard<std::mutex> lock(voice_mutex);
      output = voice;
    }
    if (output == nullptr) return;
    // A group call delivers one frame per speaker; mix them.
    std::vector<int32_t> mixed;
    for (size_t i = 0; i < count; i++) {
      const auto* samples = reinterpret_cast<const int16_t*>(list[i].data);
      const size_t length = list[i].data_len / sizeof(int16_t);
      if (mixed.size() < length) mixed.resize(length, 0);
      for (size_t j = 0; j < length; j++) mixed[j] += samples[j];
    }
    std::vector<int16_t> samples(mixed.size());
    for (size_t i = 0; i < mixed.size(); i++) {
      samples[i] = static_cast<int16_t>(std::min(32767, std::max(-32768, mixed[i])));
    }
    if (!samples.empty()) output->play(samples.data(), samples.size());
    return;
  }
  for (size_t i = 0; i < count; i++) {
    show(group ? MC_SLOT_GROUP + static_cast<uint32_t>(list[i].ssrc) : MC_SLOT_REMOTE,
         list[i]);
  }
}

// ---- exported functions ----

MC_API int32_t mc_bind(const void* address) {
  if (api.ready) return 1;
  if (address == nullptr || !mc::platform_supported()) return 0;
  const Library library = library_of(address);
  if (library == nullptr) return 0;
  Api found;
  bool complete = true;
#define MC_LOAD(name)                                                         \
  found.name = reinterpret_cast<decltype(found.name)>(symbol(library, #name)); \
  complete = complete && found.name != nullptr;
  MC_NTG_SYMBOLS(MC_LOAD)
#undef MC_LOAD
  if (!complete) return 0;
  // Structs cross this boundary by value, so only the generation this file was
  // written against is safe to call.
  if (std::strncmp(found.ntg_get_version(), "4.", 2) != 0) return 0;
  found.ntg_send_data_message = reinterpret_cast<decltype(found.ntg_send_data_message)>(
      symbol(library, "ntg_send_data_message"));
  found.ntg_on_data_message_callback =
      reinterpret_cast<decltype(found.ntg_on_data_message_callback)>(
          symbol(library, "ntg_on_data_message_callback"));
  found.ready = true;
  api = found;
  return 1;
}

MC_API int32_t mc_supports_data_messages(void) {
  return api.ready && api.ntg_send_data_message != nullptr &&
                 api.ntg_on_data_message_callback != nullptr
             ? 1
             : 0;
}

MC_API int32_t mc_protocol(int32_t* min_layer, int32_t* max_layer, char* versions,
                           int32_t capacity) {
  if (!api.ready) return 0;
  ntg_protocol protocol{};
  if (api.ntg_get_protocol(&protocol) != NTG_OK) return 0;
  *min_layer = protocol.min_layer;
  *max_layer = protocol.max_layer;
  std::vector<std::string> list;
  for (size_t i = 0; i < protocol.library_versions_len; i++) {
    list.emplace_back(protocol.library_versions[i]);
  }
  api.ntg_protocol_free(&protocol);
  // Peers settle on the first shared entry of their own list, and Telegram's
  // apps list the newest first.
  std::sort(list.begin(), list.end(), [](const std::string& a, const std::string& b) {
    return std::atoi(a.c_str()) > std::atoi(b.c_str());
  });
  std::string joined;
  for (const auto& version : list) joined += (joined.empty() ? "" : ",") + version;
  if (static_cast<int32_t>(joined.size()) >= capacity) return 0;
  std::memcpy(versions, joined.c_str(), joined.size() + 1);
  return 1;
}

MC_API mc_engine* mc_create(mc_event_cb callback) {
  if (!api.ready || callback == nullptr) return nullptr;
  auto* engine = new mc_engine(callback);
  std::lock_guard<std::mutex> lock(registry_mutex);
  registry.insert(engine);
  return engine;
}

MC_API void mc_detach_all(void) {
  std::lock_guard<std::mutex> lock(registry_mutex);
  for (auto* engine : registry) {
    {
      std::lock_guard<std::mutex> callback_lock(engine->callback_mutex);
      engine->callback = nullptr;
    }
    {
      std::lock_guard<std::mutex> queue_lock(engine->queue_mutex);
      engine->closing = true;
    }
    engine->queue_ready.notify_one();
  }
}

MC_API void mc_destroy(mc_engine* engine) {
  {
    std::lock_guard<std::mutex> lock(engine->queue_mutex);
    engine->closing = true;
  }
  engine->queue_ready.notify_one();
}

MC_API void mc_free(void* pointer) { std::free(pointer); }

MC_API void mc_start_p2p(mc_engine* engine, int64_t request, const uint8_t* key,
                         int32_t key_length, int32_t outgoing, const mc_server* servers,
                         int32_t server_count, const char* version, int32_t p2p_allowed,
                         const char* custom_parameters) {
  std::vector<uint8_t> secret(key, key + key_length);
  std::vector<Server> list;
  const auto text = [](const char* value) { return std::string(value ? value : ""); };
  for (int32_t i = 0; i < server_count; i++) {
    const mc_server& s = servers[i];
    list.push_back({s.id, text(s.ipv4), text(s.ipv6), text(s.username), text(s.password),
                    std::vector<uint8_t>(s.peer_tag, s.peer_tag + s.peer_tag_length),
                    static_cast<uint16_t>(s.port), s.turn != 0, s.stun != 0, s.tcp != 0});
  }
  engine->post([=, secret = std::move(secret), list = std::move(list),
                version = text(version), custom = text(custom_parameters)]() mutable {
    // Signaling can overtake the key exchange; keep what already arrived.
    auto early = std::move(engine->early_signaling);
    if (!engine->begin_call()) {
      engine->result(request, false, "engine unavailable");
      return;
    }
    const int64_t id = engine->call;
    std::string error;
    const auto fail = [&](const std::string& reason) {
      engine->end_call();
      engine->result(request, false, reason);
    };
    if (api.ntg_create_p2p_call(engine->ntg, id) != NTG_OK) return fail(last_error());
    if (!engine->apply_sources(&error)) return fail(error);
    if (api.ntg_skip_exchange(engine->ntg, id, secret.data(), secret.size(),
                              outgoing != 0) != NTG_OK) {
      return fail(last_error());
    }
    std::vector<ntg_rtc_server> native;
    for (auto& s : list) {
      ntg_rtc_server server{};
      server.id = static_cast<uint64_t>(s.id);
      server.ipv4 = s.ipv4.data();
      server.ipv6 = s.ipv6.data();
      server.port = s.port;
      server.username = s.username.empty() ? nullptr : s.username.data();
      server.password = s.password.empty() ? nullptr : s.password.data();
      server.turn = s.turn;
      server.stun = s.stun;
      server.tcp = s.tcp;
      server.peer_tag = s.peer_tag.empty() ? nullptr : s.peer_tag.data();
      server.peer_tag_len = s.peer_tag.size();
      native.push_back(server);
    }
    const char* versions[] = {version.c_str()};
    if (api.ntg_connect_p2p(engine->ntg, id, native.data(), native.size(), versions, 1,
                            p2p_allowed != 0,
                            custom.empty() ? nullptr : custom.c_str()) != NTG_OK) {
      return fail(last_error());
    }
    for (const auto& data : early) {
      api.ntg_send_signaling_data(engine->ntg, id, data.data(), data.size());
    }
    engine->apply_muted();
    engine->result(request, true);
  });
}

MC_API void mc_receive_signaling(mc_engine* engine, const uint8_t* data, int32_t length) {
  std::vector<uint8_t> bytes(data, data + length);
  engine->post([engine, bytes = std::move(bytes)] {
    if (engine->call == 0) {
      if (engine->early_signaling.size() < kMaxEarlySignaling) {
        engine->early_signaling.push_back(bytes);
      }
      return;
    }
    api.ntg_send_signaling_data(engine->ntg, engine->call, bytes.data(), bytes.size());
  });
}

MC_API void mc_create_group(mc_engine* engine, int64_t request) {
  engine->post([=] {
    if (!engine->begin_call()) {
      engine->result(request, false, "engine unavailable");
      return;
    }
    engine->group = true;
    char* payload = nullptr;
    std::string error;
    if (api.ntg_create_call(engine->ntg, engine->call, &payload) != NTG_OK ||
        payload == nullptr) {
      error = last_error();
      engine->end_call();
      engine->result(request, false, error);
      return;
    }
    const std::string text = payload;
    api.ntg_string_free(payload);
    if (!engine->apply_sources(&error)) {
      engine->end_call();
      engine->result(request, false, error);
      return;
    }
    engine->result(request, true, text);
  });
}

MC_API void mc_connect_group(mc_engine* engine, int64_t request, const char* payload) {
  engine->post([=, text = std::string(payload)] {
    if (engine->call == 0 || !engine->group) {
      engine->result(request, false, "no pending group call");
      return;
    }
    const bool ok =
        api.ntg_connect(engine->ntg, engine->call, text.c_str(), false) == NTG_OK;
    if (ok) engine->apply_muted();
    engine->result(request, ok, ok ? "" : last_error());
  });
}

MC_API void mc_add_group_video(mc_engine* engine, int64_t request, int64_t user_id,
                               const char* endpoint, const char* const* semantics,
                               const uint32_t* sources, const int32_t* source_counts,
                               int32_t group_count) {
  std::vector<std::pair<std::string, std::vector<uint32_t>>> groups;
  for (int32_t i = 0; i < group_count; i++) {
    groups.emplace_back(semantics[i],
                        std::vector<uint32_t>(sources, sources + source_counts[i]));
    sources += source_counts[i];
  }
  engine->post([=, groups = std::move(groups), name = std::string(endpoint)]() mutable {
    if (engine->call == 0 || !engine->group) {
      engine->result(request, false, "no group call");
      return;
    }
    std::vector<ntg_ssrc_group> native;
    for (auto& group : groups) {
      native.push_back({group.first.data(), group.second.data(), group.second.size()});
    }
    uint32_t ssrc = 0;
    const bool ok = api.ntg_add_incoming_video(engine->ntg, engine->call, user_id,
                                               name.c_str(), native.data(), native.size(),
                                               &ssrc) == NTG_OK;
    engine->result(request, ok, ok ? std::to_string(MC_SLOT_GROUP + ssrc) : last_error());
  });
}

MC_API void mc_remove_group_video(mc_engine* engine, const char* endpoint) {
  engine->post([engine, name = std::string(endpoint)] {
    bool removed = false;
    if (engine->call != 0) {
      api.ntg_remove_incoming_video(engine->ntg, engine->call, name.c_str(), &removed);
    }
  });
}

MC_API void mc_stop(mc_engine* engine) {
  engine->post([engine] {
    engine->end_call();
    engine->microphone_open = true;
    engine->muted = false;
    engine->camera_enabled = false;
    engine->camera_index = 0;
  });
}

MC_API void mc_set_microphone(mc_engine* engine, int32_t open) {
  engine->post([=] {
    if (engine->microphone_open == (open != 0)) return;
    engine->microphone_open = open != 0;
    std::string error;
    if (engine->call != 0) engine->apply_sources(&error);
  });
}

MC_API void mc_set_muted(mc_engine* engine, int32_t muted) {
  engine->post([=] {
    engine->muted = muted != 0;
    if (engine->call != 0) engine->apply_muted();
  });
}

MC_API void mc_set_camera(mc_engine* engine, int64_t request, int32_t enabled,
                          int32_t index) {
  engine->post([=] {
    engine->camera_enabled = enabled != 0;
    engine->camera_index = std::max(0, index);
    std::string error;
    const bool ok = engine->call == 0 || engine->apply_capture(&error);
    engine->result(request, ok, error);
  });
}

MC_API int32_t mc_camera_count(void) {
  if (!api.ready) return 0;
  size_t count = 0;
#if defined(_WIN32)
  // The engine ends the process when it is asked for devices on a thread that
  // uses COM as the app's main thread does, which is where Dart runs.
  std::thread([&count] { count = read_devices().cameras.size(); }).join();
#else
  count = read_devices().cameras.size();
#endif
  return static_cast<int32_t>(count);
}

MC_API int32_t mc_system_picks_screen(void) { return mc::system_picks_screen() ? 1 : 0; }

MC_API void mc_set_screen(mc_engine* engine, int64_t request, int64_t display,
                          int32_t share) {
  engine->post([=] {
    if (engine->call == 0) {
      engine->result(request, false, "no call");
      return;
    }
    engine->cancel_screen_start();
    if (share == MC_SHARE_CANCEL_START) {
      engine->result(request, true);
      return;
    }
    if (share == MC_SHARE_OFF) {
      engine->stop_screen();
      std::string error;
      const bool ok = engine->apply_capture(&error);
      engine->result(request, ok, error);
      return;
    }
    mc_display list[16];
    const int count = mc::displays(list, 16);
    const mc_display* chosen = nullptr;
    for (int i = 0; i < count; i++) {
      if (list[i].id == display) chosen = &list[i];
    }
    if (chosen == nullptr) {
      engine->result(request, false, "display not found");
      return;
    }
    engine->start_screen(request, *chosen, share == MC_SHARE_FOR_ASSISTANCE);
  });
}

MC_API void mc_push_test_screen(mc_engine* engine, const uint8_t* i420, int32_t width,
                                int32_t height) {
  std::vector<uint8_t> pixels(i420, i420 + i420_size(width, height));
  engine->post([=, pixels = std::move(pixels)] {
    if (engine->call == 0) return;
    if (!engine->screen.is_test) {
      engine->screen.is_test = true;
      engine->screen.size = {width, height};
      std::string error;
      engine->apply_capture(&error);
    }
    engine->push_screen(pixels.data(), width, height);
  });
}

MC_API int32_t mc_send_data_message(mc_engine* engine, const uint8_t* data,
                                    int32_t length) {
  const int64_t id = engine->call;
  if (id == 0 || api.ntg_send_data_message == nullptr) return 0;
  std::shared_lock<std::shared_mutex> lock(engine->instance_mutex, std::try_to_lock);
  if (!lock.owns_lock() || engine->ntg == nullptr) return 0;
  return api.ntg_send_data_message(engine->ntg, id, data, static_cast<size_t>(length)) ==
                 NTG_OK
             ? 1
             : 0;
}

MC_API void mc_watch(mc_engine* engine, int64_t slot, int32_t watched) {
  std::lock_guard<std::mutex> lock(engine->frames_mutex);
  if (watched != 0) {
    engine->watched.insert(slot);
    return;
  }
  engine->watched.erase(slot);
  const auto frame = engine->frames.find(slot);
  if (frame != engine->frames.end()) {
    std::free(frame->second.rgba);
    engine->frames.erase(frame);
  }
}

MC_API uint8_t* mc_frame_take(mc_engine* engine, int64_t slot, int32_t* width,
                              int32_t* height, int32_t* rotation) {
  std::lock_guard<std::mutex> lock(engine->frames_mutex);
  const auto found = engine->frames.find(slot);
  if (found == engine->frames.end()) return nullptr;
  const Frame frame = found->second;
  engine->frames.erase(found);
  *width = frame.width;
  *height = frame.height;
  *rotation = frame.rotation;
  return frame.rgba;
}

MC_API int32_t mc_permission(int32_t kind) { return mc::permission(kind); }

MC_API void mc_request_permission(mc_engine* engine, int32_t kind) {
  // The answer can arrive long after the engine is gone, so it is looked up
  // again rather than captured.
  mc::request_permission(kind, [engine, kind](bool granted) {
    std::lock_guard<std::mutex> lock(registry_mutex);
    if (registry.count(engine) != 0) engine->emit(MC_EVENT_PERMISSION, kind, granted);
  });
}

MC_API void mc_open_permission_settings(int32_t kind) { mc::open_permission_settings(kind); }

MC_API int32_t mc_displays(mc_display* out, int32_t capacity) {
  return mc::displays(out, capacity);
}

namespace {
std::mutex input_mutex;
std::set<int> held_keys;
std::set<int> held_buttons;
double pointer_x = 0;
double pointer_y = 0;
}  // namespace

MC_API void mc_input_move(double x, double y) {
  std::lock_guard<std::mutex> lock(input_mutex);
  pointer_x = x;
  pointer_y = y;
  mc::input_move(x, y);
}

MC_API void mc_input_button(int32_t button, int32_t down, double x, double y) {
  std::lock_guard<std::mutex> lock(input_mutex);
  if (button < 0 || button > 4) return;
  if (down == 0 && held_buttons.erase(button) == 0) return;
  if (down != 0 && !held_buttons.insert(button).second) return;
  pointer_x = x;
  pointer_y = y;
  mc::input_button(button, down != 0, x, y);
}

MC_API void mc_input_scroll(double dx, double dy) {
  std::lock_guard<std::mutex> lock(input_mutex);
  mc::input_scroll(dx, dy);
}

MC_API void mc_input_key(int32_t code, int32_t down) {
  std::lock_guard<std::mutex> lock(input_mutex);
  // A repeat arrives as another "down"; a stray "up" is dropped.
  if (down == 0 && held_keys.erase(code) == 0) return;
  if (down != 0) held_keys.insert(code);
  mc::input_key(code, down != 0);
}

MC_API void mc_input_release_all(void) {
  std::lock_guard<std::mutex> lock(input_mutex);
  for (const int button : held_buttons) {
    mc::input_button(button, false, pointer_x, pointer_y);
  }
  for (const int code : held_keys) mc::input_key(code, false);
  held_buttons.clear();
  held_keys.clear();
}
