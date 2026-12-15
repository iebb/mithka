# Mithka sticker decoder

The Dart build hook compiles a portable decoder-only subset of [libvpx v1.17.0](https://github.com/webmproject/libvpx/tree/v1.17.0) from source. No precompiled media libraries or build-time downloads are used. The WebM parser, playback scheduler and FFI bridge are independent of any other player.

Source archive SHA-256 `1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a` from GitHub codeload. Generate the portable configuration with the options in `src/libvpx/vpx_config.c`, then run `make libvpx.a`. Keep the local sources and headers listed by the .c.d dependencies, VP8/VP9 public decoder headers, AUTHORS, LICENSE and PATENTS. The configuration header selects platform headers for Windows. The one-time initialization guards use the OS primitives even though decoder worker threads are disabled, as multiple isolates can use the library.
