// C surface of Mithka's desktop call layer, consumed over Dart FFI.
//
// ntgcalls is loaded separately and handed over at runtime (mc_bind), so this
// library builds and links without it. Every engine call runs on a worker
// thread; results and media arrive through one event callback.
#pragma once

#include <stdint.h>

#if defined(_WIN32)
#define MC_API extern "C" __declspec(dllexport)
#else
#define MC_API extern "C" __attribute__((visibility("default")))
#endif

enum mc_event {
  MC_EVENT_SIGNALING = 1,      // data: bytes for the peer
  MC_EVENT_STATE = 2,          // a: ntg_connection_state
  MC_EVENT_REMOTE_SOURCE = 3,  // a: ntg_stream_device, b: ntg_stream_status
  MC_EVENT_FRAME = 4,          // a: slot, ready for mc_frame_take
  MC_EVENT_DATA_MESSAGE = 5,   // data: application message
  MC_EVENT_RESULT = 6,         // a: request id, b: 0 on success, data: text
  MC_EVENT_CAPTURE_ENDED = 7,  // a: ntg_stream_device
  MC_EVENT_PERMISSION = 8,     // a: mc_permission_kind, b: 1 when granted
  MC_EVENT_CLOSED = 9,         // the engine is gone; the callback is released
};

enum mc_permission_kind {
  MC_PERMISSION_MICROPHONE = 0,
  MC_PERMISSION_CAMERA = 1,
  MC_PERMISSION_SCREEN = 2,
  MC_PERMISSION_INPUT = 3,
};

enum mc_permission_state {
  MC_PERMISSION_DENIED = 0,
  MC_PERMISSION_GRANTED = 1,
  MC_PERMISSION_UNDETERMINED = 2,
  MC_PERMISSION_UNSUPPORTED = 3,
};

// Slots below 16 are fixed; a group participant's camera uses
// MC_SLOT_GROUP + ssrc.
#define MC_SLOT_REMOTE 1
#define MC_SLOT_LOCAL_CAMERA 2
#define MC_SLOT_GROUP 0x100000000LL

// `data` is malloc'ed for the receiver, which releases it with mc_free.
typedef void (*mc_event_cb)(int32_t type, int64_t a, int64_t b, uint8_t* data,
                            int64_t length);

typedef struct mc_server {
  int64_t id;
  const char* ipv4;
  const char* ipv6;
  const char* username;
  const char* password;
  const uint8_t* peer_tag;
  int32_t peer_tag_length;
  int32_t port;
  int32_t turn;
  int32_t stun;
  int32_t tcp;
} mc_server;

typedef struct mc_display {
  int64_t id;
  double x;
  double y;
  double width;
  double height;
  int32_t pixel_width;
  int32_t pixel_height;
  int32_t primary;
  int32_t reserved;
} mc_display;

typedef struct mc_engine mc_engine;

// Resolves the engine from any address inside the loaded ntgcalls library.
// Returns 0 when it is missing, too old, or unsupported on this system.
MC_API int32_t mc_bind(const void* address_in_ntgcalls);
MC_API int32_t mc_supports_data_messages(void);
// Newest version first. Writes a comma-separated list.
MC_API int32_t mc_protocol(int32_t* min_layer, int32_t* max_layer,
                           char* versions, int32_t capacity);

MC_API mc_engine* mc_create(mc_event_cb callback);
// Drops every callback left by a previous isolate (hot restart).
MC_API void mc_detach_all(void);
// Returns at once; MC_EVENT_CLOSED is the last event.
MC_API void mc_destroy(mc_engine* engine);
MC_API void mc_free(void* pointer);

MC_API void mc_start_p2p(mc_engine* engine, int64_t request, const uint8_t* key,
                         int32_t key_length, int32_t outgoing,
                         const mc_server* servers, int32_t server_count,
                         const char* version, int32_t p2p_allowed,
                         const char* custom_parameters);
MC_API void mc_receive_signaling(mc_engine* engine, const uint8_t* data,
                                 int32_t length);
MC_API void mc_create_group(mc_engine* engine, int64_t request);
MC_API void mc_connect_group(mc_engine* engine, int64_t request,
                             const char* payload);
// MC_EVENT_RESULT carries the frame slot as decimal text.
MC_API void mc_add_group_video(mc_engine* engine, int64_t request,
                               int64_t user_id, const char* endpoint,
                               const char* const* semantics,
                               const uint32_t* sources,
                               const int32_t* source_counts,
                               int32_t group_count);
MC_API void mc_remove_group_video(mc_engine* engine, const char* endpoint);
MC_API void mc_stop(mc_engine* engine);

// Applied at once during a call and remembered for the next start.
MC_API void mc_set_microphone(mc_engine* engine, int32_t open);
MC_API void mc_set_muted(mc_engine* engine, int32_t muted);
MC_API void mc_set_camera(mc_engine* engine, int64_t request, int32_t enabled,
                          int32_t index);
MC_API int32_t mc_camera_count(void);
// Desktops that grant the screen in a dialog of their own only remember the answer
// for remote assistance, and only then ask for input as well.
#define MC_SHARE_OFF 0
#define MC_SHARE_ON 1
#define MC_SHARE_FOR_ASSISTANCE 2
// Ends only the wait for that dialog.
#define MC_SHARE_CANCEL_START 3
// A share that is already running goes on until the new one takes over, and stays
// when that fails. Fails with "cancelled" when another call ends the wait.
MC_API void mc_set_screen(mc_engine* engine, int64_t request, int64_t display,
                          int32_t share);
// Whether the user picks the screen in such a dialog.
MC_API int32_t mc_system_picks_screen(void);
// Feeds the shared-screen track without capturing anything. For tests.
MC_API void mc_push_test_screen(mc_engine* engine, const uint8_t* i420,
                                int32_t width, int32_t height);

// Returns 0 unless the peer's data channel accepted the message.
MC_API int32_t mc_send_data_message(mc_engine* engine, const uint8_t* data,
                                    int32_t length);

MC_API void mc_watch(mc_engine* engine, int64_t slot, int32_t watched);
// Moves the newest RGBA frame out; the caller releases it with mc_free.
MC_API uint8_t* mc_frame_take(mc_engine* engine, int64_t slot, int32_t* width,
                              int32_t* height, int32_t* rotation);

MC_API int32_t mc_permission(int32_t kind);
MC_API void mc_request_permission(mc_engine* engine, int32_t kind);
MC_API void mc_open_permission_settings(int32_t kind);

MC_API int32_t mc_displays(mc_display* out, int32_t capacity);

// Coordinates are in the display space reported by mc_displays. Key codes are
// the host platform's own: a macOS virtual key code, a Windows scan code, or an
// X11 key code.
MC_API void mc_input_move(double x, double y);
MC_API void mc_input_button(int32_t button, int32_t down, double x, double y);
MC_API void mc_input_scroll(double dx, double dy);
MC_API void mc_input_key(int32_t code, int32_t down);
// Releases everything mc_input_* still holds down.
MC_API void mc_input_release_all(void);
