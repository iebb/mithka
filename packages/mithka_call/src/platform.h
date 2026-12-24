// What each desktop system provides to the shared engine code.
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "mithka_call.h"

namespace mc {

// Whether this system can run the pinned engine at all.
bool platform_supported();

int permission(int kind);
void request_permission(int kind, std::function<void(bool)> done);
void open_permission_settings(int kind);

int displays(mc_display* out, int capacity);
// Whether the user picks the screen in a dialog of the system.
bool system_picks_screen();

// A capture that feeds frames itself. Destroying it stops the callbacks first.
class ScreenCapture {
 public:
  virtual ~ScreenCapture() = default;
};
using ScreenFrame = std::function<void(const uint8_t* i420, int width, int height)>;
// Returns null with an empty `error` where the engine's own capturer is used. Can
// wait for the user to answer a dialog; setting `cancelled` ends that early.
// `for_assistance` also asks for input there, and remembers the answer.
std::unique_ptr<ScreenCapture> start_screen_capture(
    int64_t display, int width, int height, int fps, bool for_assistance,
    ScreenFrame on_frame, std::function<void()> on_ended, const std::atomic<bool>& cancelled,
    std::string* error);

// Echo-cancelled microphone and speaker as one unit, 48 kHz mono.
class VoiceIO {
 public:
  virtual ~VoiceIO() = default;
  virtual void play(const int16_t* samples, size_t count) = 0;
};
// `on_samples` always receives 480 samples. Returns null where the engine's own
// audio devices are used.
std::unique_ptr<VoiceIO> start_voice_io(
    std::function<void(const int16_t* samples)> on_samples);

void input_move(double x, double y);
void input_button(int button, bool down, double x, double y);
void input_scroll(double dx, double dy);
void input_key(int code, bool down);

}  // namespace mc
