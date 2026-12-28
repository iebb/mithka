# Mithka

English · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [mithka.ieb.app](https://mithka.ieb.app)

[![Stable release](https://img.shields.io/github/v/release/iebb/mithka?label=stable)](https://github.com/iebb/mithka/releases/latest)
[![Quality](https://github.com/iebb/mithka/actions/workflows/quality.yml/badge.svg?branch=master&event=push)](https://github.com/iebb/mithka/actions/workflows/quality.yml)
[![Platform builds](https://github.com/iebb/mithka/actions/workflows/platform-builds.yml/badge.svg?branch=master&event=push)](https://github.com/iebb/mithka/actions/workflows/platform-builds.yml)
[![BSD 3-Clause](https://img.shields.io/github/license/iebb/mithka)](LICENSE)

![Mithka — an independent Telegram client](docs/images/mithka-github-banner.png)

Mithka is an independent Telegram client for phones, tablets, and desktops.
Keep a conversation beside your chat list, open a video in its own window,
or see two panes when you unfold an [iPhone Duo](docs/iphone-duo.md).

## Download

| Platform | Stable | Beta and nightly |
| --- | --- | --- |
| <img src="docs/images/platforms/android.svg" alt="" width="18" height="18" align="center"> Android | [Google Play](https://play.google.com/store/apps/details?id=ad.neko.mithka) · [APK](https://github.com/iebb/mithka/releases/latest) | [Open testing](https://play.google.com/apps/testing/ad.neko.mithka) · [APK](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/ios.svg" alt="" width="18" height="18" align="center"> iPhone · iPad | [App Store](https://apps.apple.com/us/app/mithka/id6783830742) | [TestFlight](https://testflight.apple.com/join/tVC8WkbW) |
| <img src="docs/images/platforms/macos.svg" alt="" width="18" height="18" align="center"> macOS 12+ | [Mac App Store](https://apps.apple.com/us/app/mithka/id6783830742?platform=mac) · [ZIP](https://github.com/iebb/mithka/releases/latest) | [TestFlight](https://testflight.apple.com/join/tVC8WkbW) · [ZIP](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/windows.svg" alt="" width="18" height="18" align="center"> Windows · x64 / ARM64 | [EXE · ZIP](https://github.com/iebb/mithka/releases/latest) | [Nightly](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/linux.svg" alt="" width="18" height="18" align="center"> Linux · x64 / ARM64 | [AppImage · tar.gz](https://github.com/iebb/mithka/releases/latest) | [Nightly](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/harmonyos.svg" alt="" width="18" height="18" align="center"> HarmonyOS NEXT | [AppGallery](https://appgallery.huawei.com/app/detail?id=ad.neko.mithka) · [HAP](https://github.com/iebb/mithka/releases/latest) | [Nightly](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |

Choose the **Mac App Store** for automatic updates. On Windows, use the
installer for Start menu shortcuts or the ZIP for a portable copy. Linux
builds include an AppImage and a tarball. For video playback on Ubuntu, install
`gstreamer1.0-plugins-base`, `gstreamer1.0-plugins-good` and `gstreamer1.0-libav`.

The GitHub Mac ZIPs are ad-hoc signed and unnotarized.

![Mithka desktop, iPad, and iPhone Duo layout mockups](docs/images/mithka-github-devices.png)

*Layout previews with fictional conversations.*

## Everyday use

- **Organize chats.** Switch accounts, group conversations into folders and jump between forum topics.
- **Write and share.** Quote part of a message, format text, schedule a send or record a video note.
- **Watch while you chat.** Stream videos with [Cineplay](https://github.com/iebb/cineplay), scrub through preview frames and use picture-in-picture on supported devices.
- **Catch up.** Browse stories and channel posts, translate messages or summarize unread conversations.

## Build from source

Use the [pinned Flutter SDK](.fvmrc), Python 3 and the toolchain for your platform.
Start in a fresh checkout. For sign-in, get your own credentials from
[my.telegram.org](https://my.telegram.org) and fill in the ignored copy of
`lib/config/secrets.dart`. The example values are enough for tests.

```sh
cp lib/config/secrets_example.dart lib/config/secrets.dart
flutter pub get
```

Use the command for your platform. Linux and Windows builds also need the library in the app bundle as described in [Native setup](NATIVE.md). For HarmonyOS, follow the [HarmonyOS guide](ohos/README.md).

```sh
./scripts/build-tdjson-android.sh arm64-v8a
./scripts/build-tdjson-ios.sh
./scripts/build-tdjson-desktop.sh macos native-libs/libtdjson.dylib
./scripts/build-tdjson-desktop.sh linux native-libs/libtdjson.so x64
./scripts/build-tdjson-desktop.sh windows native-libs/tdjson.dll x64
```

Self-builds can point the updater at another public GitHub repository. Set
`MITHKA_UPDATE_REPOSITORY=owner/repo` in the build environment and pass
`--dart-define="MITHKA_UPDATE_REPOSITORY=$MITHKA_UPDATE_REPOSITORY"` to
`flutter build`. The AppImage and Windows installer use the same environment
variable. GitHub release builds read the `MITHKA_UPDATE_REPOSITORY` Actions
variable from the repository running the workflow. The default is `iebb/mithka`.

To test the checkout, run `python3 scripts/analyze_flutter.py` and `flutter test`.

[Native setup](NATIVE.md) · [HarmonyOS](ohos/README.md) · [Tests](test/README.md) · [Localization](docs/localization.md) · [Contributing](AGENTS.md)

<details>
<summary>Why “Mithka”?</summary>

The name is a small piece of wordplay inspired by the penguin mascot and two
tiny units of mass:

- The mascot suggests a **pengram**: 🐧 + *gram*. Read as *penta-gram*, that is
  roughly **5 g**.
- One **mithqāl** (مثقال), a traditional unit of mass, is **4.6875 g**.

Derived from *mithqāl*, **Mithka** is the featherweight sitting just lighter
than the 5-gram penguin on an imaginary balance scale.

</details>

## License and trademarks

Mithka is licensed under the [BSD 3-Clause License](LICENSE).

TDLib and components under `third_party/` remain governed by their respective
licenses. Mithka does not distribute proprietary assets or trademarks from
third-party applications.

Mithka is an independent, unofficial project. It is not affiliated with,
endorsed by, or connected to Telegram. “Telegram” is a trademark of its
respective owner.

Mithka is also not affiliated with, endorsed by, sponsored by, or otherwise
connected to Tencent or QQ. It does not use, include, copy, or redistribute
proprietary QQ assets. “Tencent,” “QQ,” and their related trademarks and
assets belong to their respective owners.

When building from source, Mithka connects to Telegram through TDLib using API
credentials that you provide. Use it in accordance with Telegram’s
[Terms of Service](https://telegram.org/tos) and
[API Terms](https://core.telegram.org/api/terms).
