# Mithka desktop calls

Call media, screen capture and remote input for macOS, Windows and Linux.

| File | What it does |
| --- | --- |
| `src/engine.cpp` | Drives ntgcalls on a worker thread; events, frames, sources |
| `src/platform_macos.mm` | Permissions, ScreenCaptureKit, echo cancellation, input |
| `src/platform_windows.cpp` | Displays, GDI screen capture, input |
| `src/platform_linux.cpp` | Displays and input on X11 |
| `src/platform_linux_portal.cpp` | Screen sharing and input on Wayland |
| `src/ntgcalls/ntgcalls.h` | The engine's generated C API, including our additions |
| `hook/build.dart` | Compiles the above and bundles the engine when present |

The Dart build hook compiles this layer from source. The engine itself is a
git-ignored file in `native-libs/ntgcalls/<system>-<processor>/`, put there by
`scripts/build-ntgcalls.sh`. Without it the app builds and runs, and
`MithkaCallEngine.isAvailable` is false.

## The patches

`scripts/build-ntgcalls.sh` applies `patches/*.patch` in name order and builds the
engine. Mithka only ships that build. The published engine must not be used on
Linux or Windows: it takes every block from the microphone for a full 10 ms, so
a shorter one is read past its end and unrelated memory goes to the other person.

| Patch | Why |
| --- | --- |
| `data-messages` | Lets the app use the call's encrypted data channel |
| `echo-cancellation` | Keeps the other person from hearing themselves |
| `pulse-audio`, `windows-audio` | Exact blocks, short delay, no crash when a device or sound server goes away |
| `pulse-audio` | Never sends what the speaker plays when there is no microphone |
| `shared-cursor` | Draws the mouse pointer into a shared X11 screen |
| `x11-capture` | Makes sharing an X11 screen work at all |

**Data messages.** A 1:1 call already opens an end-to-end encrypted data channel
for its own state messages, but upstream offers applications no way to use it.
The patch adds `ntg_send_data_message` and `ntg_on_data_message_callback`. It
passes on messages whose `@type` the engine does not know, never logs their
content because they can carry keystrokes, and refuses to send the engine's own
types. Telegram's other apps ignore unknown types. Remote assistance needs this;
`MithkaCallEngine.supportsDataMessages` tells the app whether it is there.

**Echo cancellation.** While the microphone and the incoming audio are both real
devices, what the speaker is about to play and what the microphone recorded go
through WebRTC's audio processing: echo cancellation, a high-pass filter and
moderate noise suppression. External and file audio are not touched, so macOS,
where our own layer does this, behaves as before.

- It finds the echo up to about 500 ms late, so playback must stay well below
  that. The two audio patches see to it.
- When both talk, a voice as loud as the echo loses about 8 dB, and one much
  quieter than the echo is mostly lost.
- Automatic gain is off. It made what was left of the echo 15 dB louder.
- It is not perfect: in 1 of 12 test calls on Linux, with virtual sound devices,
  some echo stayed clearly audible.

## Things that are easy to get wrong

- Incoming audio is the `microphone` stream in playback mode. Setting `speaker`
  is accepted and stays silent.
- External streams default to *encoded* data; set the PCM or I420 format.
- In a 1:1 call a shared screen arrives on the camera stream. The peer's state
  message says which it is.
- List protocol versions newest first. Each side picks the first one it shares
  with the other, and Telegram's apps list theirs that way.
- All windows of the app share one process. Only the primary window may create
  an engine.

## Known limits

- **Linux without PulseAudio's client library** falls back to plain ALSA, which
  the patches do not cover. One hiccup of the sound card there can end the
  microphone or the speaker for the rest of the call. Desktops with PulseAudio
  or PipeWire are not affected.
- **Linux with the microphone unplugged** sends silence. The sound server switches
  to recording the speaker's own output, and the peer would hear everything it
  plays, so `pulse-audio` passes on sound only from a source that is not one. The
  microphone works again once it is back, but on PipeWire a call that started
  without one stays silent.
- **Wayland** lets the user pick the screen in a dialog of the desktop. Only remote
  assistance asks for input there, and only its answer is remembered, so a trusted
  contact can connect to an empty room after one visit. KDE Plasma 5.27 never
  remembers it, GNOME refuses new sessions while the screen is locked, and
  desktops without the RemoteDesktop portal, such as sway, can only be watched.
- **GNOME** does not say when the shared monitor is switched off; the peer keeps
  seeing the last picture. The same goes for any Wayland desktop while its dialog
  is open because assistance starts during an ordinary share.
- **sway** sends the first picture only once something on the screen changes.
- **A sound server that restarts** during a call leaves the call without sound.
- **Windows** ignores our input for windows with administrator rights, elevation
  prompts and the lock screen.

## Updating the engine

Change `scripts/ntgcalls-manifest.json`, rebase the patches, regenerate
`src/ntgcalls/ntgcalls.h` from the patched source (`targets/c/ntgcalls.h`), and
run `flutter test test/native/desktop_call_engine_test.dart`, which connects two
real engines to each other. Structs cross the boundary by value, so `mc_bind`
only accepts the major version this code was written against.

ntgcalls is licensed under the LGPL 3.0 (`src/ntgcalls/LICENSE`) and is loaded as
a separate library.
