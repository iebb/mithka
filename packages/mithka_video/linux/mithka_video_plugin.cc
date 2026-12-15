#include "include/mithka_video/mithka_video_plugin.h"
#include <gst/app/gstappsink.h>
#include <gst/video/video.h>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <vector>

// Only the raster thread writes the returned storage. The GTK main loop
// replaces immutable samples and owns the pipeline, bus, and method channel.
typedef struct _PlayerTexture {
  FlPixelBufferTexture parent;
  GstSample* sample;
  GMutex lock;
  std::vector<uint8_t>* pixels;
} PlayerTexture;
typedef struct { FlPixelBufferTextureClass parent; } PlayerTextureClass;
G_DEFINE_TYPE(PlayerTexture, player_texture, fl_pixel_buffer_texture_get_type())

static gboolean copy_pixels(FlPixelBufferTexture* raw, const uint8_t** out,
                            uint32_t* width, uint32_t* height, GError**) {
  auto* texture = reinterpret_cast<PlayerTexture*>(raw);
  g_mutex_lock(&texture->lock);
  auto* sample = texture->sample ? gst_sample_ref(texture->sample) : nullptr;
  g_mutex_unlock(&texture->lock);
  if (!sample) return FALSE;
  GstVideoInfo info;
  GstVideoFrame frame;
  if (!gst_video_info_from_caps(&info, gst_sample_get_caps(sample)) ||
      info.width <= 0 || info.height <= 0 || info.width > 8192 || info.height > 8192 ||
      !gst_video_frame_map(&frame, &info, gst_sample_get_buffer(sample), GST_MAP_READ)) {
    gst_sample_unref(sample);
    return FALSE;
  }
  *width = info.width;
  *height = info.height;
  const size_t row = info.width * 4;
  texture->pixels->resize(row * info.height);
  auto* data = static_cast<uint8_t*>(GST_VIDEO_FRAME_PLANE_DATA(&frame, 0));
  for (int y = 0; y < info.height; ++y) {
    memcpy(texture->pixels->data() + row * y, data + y * GST_VIDEO_FRAME_PLANE_STRIDE(&frame, 0), row);
  }
  *out = texture->pixels->data();
  gst_video_frame_unmap(&frame);
  gst_sample_unref(sample);
  return TRUE;
}

static void player_texture_init(PlayerTexture* self) {
  self->pixels = new std::vector<uint8_t>();
  g_mutex_init(&self->lock);
}
static void player_texture_class_init(PlayerTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = copy_pixels;
  G_OBJECT_CLASS(klass)->finalize = [](GObject* object) {
    auto* texture = reinterpret_cast<PlayerTexture*>(object);
    if (texture->sample) gst_sample_unref(texture->sample);
    delete texture->pixels;
    g_mutex_clear(&texture->lock);
    G_OBJECT_CLASS(player_texture_parent_class)->finalize(object);
  };
}

namespace {
struct Player {
  FlTextureRegistrar* registrar;
  FlMethodChannel* channel;
  GstElement* pipeline = nullptr;
  GstAppSink* sink = nullptr;
  GstBus* bus = nullptr;
  PlayerTexture* texture = nullptr;
  int64_t id = -1;
  guint timer = 0;
  bool ready = false, loop = false, failed = false;
  double speed = 1.0;

  Player(FlTextureRegistrar* reg, FlMethodChannel* ch) : registrar(reg), channel(ch) {}
  ~Player() {
    if (timer) g_source_remove(timer);
    if (pipeline) {
      gst_element_set_state(pipeline, GST_STATE_NULL);
      gst_object_unref(pipeline);
    }
    if (bus) gst_object_unref(bus);
    if (sink) gst_object_unref(sink);
    if (id >= 0) fl_texture_registrar_unregister_texture(registrar, FL_TEXTURE(texture));
    if (texture) g_object_unref(texture);
  }
  bool open(const char* uri) {
    pipeline = gst_element_factory_make("playbin", nullptr);
    sink = GST_APP_SINK(gst_element_factory_make("appsink", nullptr));
    if (sink) gst_object_ref_sink(sink);
    if (!pipeline || !sink) return false;
    auto* caps = gst_caps_new_simple("video/x-raw", "format", G_TYPE_STRING, "RGBA", nullptr);
    gst_app_sink_set_caps(sink, caps);
    gst_caps_unref(caps);
    g_object_set(sink, "max-buffers", 1u, "drop", TRUE, "sync", TRUE, "wait-on-eos", FALSE, nullptr);
    g_object_set(pipeline, "video-sink", sink, "uri", uri, nullptr);
    bus = gst_element_get_bus(pipeline);
    texture = static_cast<PlayerTexture*>(g_object_new(player_texture_get_type(), nullptr));
    if (!fl_texture_registrar_register_texture(registrar, FL_TEXTURE(texture))) return false;
    id = fl_texture_get_id(FL_TEXTURE(texture));
    if (gst_element_set_state(pipeline, GST_STATE_PAUSED) == GST_STATE_CHANGE_FAILURE) return false;
    timer = g_timeout_add(16, [](gpointer p) -> gboolean {
      static_cast<Player*>(p)->poll();
      return G_SOURCE_CONTINUE;
    }, this);
    return true;
  }
  void notify(const char* event, int64_t duration = 0, int w = 0, int h = 0) {
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "id", fl_value_new_int(id));
    fl_value_set_string_take(args, "duration", fl_value_new_int(duration));
    fl_value_set_string_take(args, "width", fl_value_new_int(w));
    fl_value_set_string_take(args, "height", fl_value_new_int(h));
    fl_method_channel_invoke_method(channel, event, args, nullptr, nullptr, nullptr);
  }
  gint64 position() {
    gint64 pos = 0;
    return gst_element_query_position(pipeline, GST_FORMAT_TIME, &pos) ? pos : 0;
  }
  void seek(gint64 pos) {
    gst_element_seek(pipeline, speed, GST_FORMAT_TIME,
        static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE),
        GST_SEEK_TYPE_SET, pos, GST_SEEK_TYPE_NONE, GST_CLOCK_TIME_NONE);
  }
  void poll() {
    if (failed) return;
    while (auto* msg = gst_bus_pop(bus)) {
      auto type = GST_MESSAGE_TYPE(msg);
      gst_message_unref(msg);
      if (type == GST_MESSAGE_ERROR) {
        failed = true;
        notify("error");
        return;
      }
      if (type == GST_MESSAGE_EOS) {
        if (loop) seek(0);
        else notify("completed");
      }
    }
    auto* sample = gst_app_sink_try_pull_sample(sink, 0);
    if (!sample) sample = gst_app_sink_try_pull_preroll(sink, 0);
    if (sample) {
      g_mutex_lock(&texture->lock);
      if (texture->sample) gst_sample_unref(texture->sample);
      texture->sample = sample;
      g_mutex_unlock(&texture->lock);
      fl_texture_registrar_mark_texture_frame_available(registrar, FL_TEXTURE(texture));
    }
    if (!ready) {
      GstState state;
      gst_element_get_state(pipeline, &state, nullptr, 0);
      if (state < GST_STATE_PAUSED) return;
      gint64 duration = 0;
      gst_element_query_duration(pipeline, GST_FORMAT_TIME, &duration);
      GstVideoInfo info;
      gst_video_info_init(&info);
      if (texture->sample) gst_video_info_from_caps(&info, gst_sample_get_caps(texture->sample));
      ready = true;
      notify("ready", duration > 0 ? duration / GST_MSECOND : 0, info.width, info.height);
    }
  }
};

struct Backend {
  FlTextureRegistrar* registrar;
  std::map<int64_t, std::unique_ptr<Player>> players;
  ~Backend() {
    players.clear();
    g_object_unref(registrar);
  }
};
void handle(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data) {
  auto* backend = static_cast<Backend*>(user_data);
  const std::string method(fl_method_call_get_name(call));
  auto* args = fl_method_call_get_args(call);
  g_autoptr(FlValue) result = nullptr;
  if (method == "init") {
    backend->players.clear();
  } else if (method == "create") {
    auto player = std::make_unique<Player>(backend->registrar, channel);
    if (!gst_init_check(nullptr, nullptr, nullptr) || !player->open(fl_value_get_string(args))) {
      fl_method_call_respond_error(call, "create", "GStreamer playback unavailable", nullptr, nullptr);
      return;
    }
    const auto id = player->id;
    result = fl_value_new_int(id);
    backend->players.emplace(id, std::move(player));
  } else {
    const auto id = fl_value_get_int(fl_value_get_list_value(args, 0));
    auto it = backend->players.find(id);
    if (it != backend->players.end()) {
      auto& p = *it->second;
      auto value = [&]() { return fl_value_get_list_value(args, 1); };
      if (method == "dispose") backend->players.erase(it);
      else if (method == "play") gst_element_set_state(p.pipeline, GST_STATE_PLAYING);
      else if (method == "pause") gst_element_set_state(p.pipeline, GST_STATE_PAUSED);
      else if (method == "loop") p.loop = fl_value_get_bool(value());
      else if (method == "position") result = fl_value_new_int(p.position() / GST_MSECOND);
      else if (method == "volume") g_object_set(p.pipeline, "volume", fl_value_get_float(value()), nullptr);
      else if (method == "seek") p.seek(fl_value_get_int(value()) * GST_MSECOND);
      else if (method == "rate") { p.speed = fl_value_get_float(value()); p.seek(p.position()); }
    }
  }
  fl_method_call_respond_success(call, result, nullptr);
}
}  // namespace

void mithka_video_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "mithka/video", FL_METHOD_CODEC(codec));
  auto* backend = new Backend();
  backend->registrar = FL_TEXTURE_REGISTRAR(g_object_ref(fl_plugin_registrar_get_texture_registrar(registrar)));
  fl_method_channel_set_method_call_handler(channel, handle, backend,
      [](gpointer data) { delete static_cast<Backend*>(data); });
}
