// Screen sharing and input on Wayland, through the desktop portal.
//
// Wayland gives no program the screen or the pointer directly: the user grants
// both in a dialog the desktop draws, and picks the screen there. So there is
// one display entry, whose size is only known once sharing has started.
#pragma once

#include "platform.h"

namespace mc {
namespace portal {

// Whether this session is Wayland and its portal can share a screen. Must not
// show any dialog.
bool available();

// Whether that portal can also pass on mouse and keyboard input. During remote
// assistance, whether the user allowed it.
bool can_control();

// One entry with a stable id. After sharing starts, its size is the logical
// size of the shared screen, which is the space input_* uses.
int displays(mc_display* out, int capacity);

// Shows the dialog and waits for the answer, or for `cancelled`. A refusal sets
// `error` to "permission". Only `for_assistance` asks for input, and only then is
// the answer remembered: an ordinary share always lets the user pick the screen.
std::unique_ptr<ScreenCapture> start_screen_capture(
    int64_t display, int width, int height, int fps, bool for_assistance,
    ScreenFrame on_frame, std::function<void()> on_ended, const std::atomic<bool>& cancelled,
    std::string* error);

void input_move(double x, double y);
void input_button(int button, bool down, double x, double y);
void input_scroll(double dx, double dy);
// An evdev key code plus 8, the same numbering X11 uses.
void input_key(int code, bool down);

}  // namespace portal
}  // namespace mc
