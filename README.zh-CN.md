# Mithka

[English](README.md) · 简体中文 · [日本語](README.ja.md) · [mithka.ieb.app](https://mithka.ieb.app)

[![Stable release](https://img.shields.io/github/v/release/iebb/mithka?label=stable)](https://github.com/iebb/mithka/releases/latest)
[![Quality](https://github.com/iebb/mithka/actions/workflows/quality.yml/badge.svg?branch=master&event=push)](https://github.com/iebb/mithka/actions/workflows/quality.yml)
[![Platform builds](https://github.com/iebb/mithka/actions/workflows/platform-builds.yml/badge.svg?branch=master&event=push)](https://github.com/iebb/mithka/actions/workflows/platform-builds.yml)
[![BSD 3-Clause](https://img.shields.io/github/license/iebb/mithka)](LICENSE)

![Mithka — 独立开发的 Telegram 客户端](docs/images/mithka-github-banner.png)

Mithka 是一款独立开发的 Telegram 客户端，支持手机、平板和电脑。
你可以并排查看会话列表和聊天内容，把视频放进独立窗口，或在展开 [iPhone Duo](docs/iphone-duo.md) 后使用双栏布局。

## 下载

| 平台 | 正式版 | 测试版与每夜构建 |
| --- | --- | --- |
| <img src="docs/images/platforms/android.svg" alt="" width="18" height="18" align="center"> Android | [Google Play](https://play.google.com/store/apps/details?id=ad.neko.mithka) · [APK](https://github.com/iebb/mithka/releases/latest) | [公开测试](https://play.google.com/apps/testing/ad.neko.mithka) · [APK](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/ios.svg" alt="" width="18" height="18" align="center"> iPhone · iPad | [App Store](https://apps.apple.com/us/app/mithka/id6783830742) | [TestFlight](https://testflight.apple.com/join/tVC8WkbW) |
| <img src="docs/images/platforms/macos.svg" alt="" width="18" height="18" align="center"> macOS 12+ | [Mac App Store](https://apps.apple.com/us/app/mithka/id6783830742?platform=mac) · [ZIP](https://github.com/iebb/mithka/releases/latest) | [TestFlight](https://testflight.apple.com/join/tVC8WkbW) · [ZIP](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/windows.svg" alt="" width="18" height="18" align="center"> Windows · x64 / ARM64 | [EXE · ZIP](https://github.com/iebb/mithka/releases/latest) | [每夜构建](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/linux.svg" alt="" width="18" height="18" align="center"> Linux · x64 / ARM64 | [AppImage · tar.gz](https://github.com/iebb/mithka/releases/latest) | [每夜构建](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/harmonyos.svg" alt="" width="18" height="18" align="center"> HarmonyOS NEXT | [AppGallery](https://appgallery.huawei.com/app/detail?id=ad.neko.mithka) · [HAP](https://github.com/iebb/mithka/releases/latest) | [每夜构建](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |

macOS 推荐从 **Mac App Store** 安装，方便自动更新。Windows 提供安装包和便携 ZIP。
Linux 提供 AppImage 和 tar.gz。在 Ubuntu 上播放视频时，请安装
`gstreamer1.0-plugins-base`、`gstreamer1.0-plugins-good` 和 `gstreamer1.0-libav`。

GitHub 上的 Mac ZIP 使用临时签名，未经 Apple 公证。

![Mithka 桌面、iPad 和 iPhone Duo 布局示意图](docs/images/mithka-github-devices.png)

*布局示意图，会话内容均为虚构。*

## 日常使用

- **管理会话。** 切换账号、整理分组，在论坛话题之间快速跳转。
- **编辑消息。** 引用部分原文、设置文字格式、定时发送，或录制圆形视频消息。
- **边看边聊。** 使用 [Cineplay](https://github.com/iebb/cineplay) 边加载边播放，拖动进度条预览画面，在支持的设备上开启画中画。
- **浏览动态。** 查看故事和频道更新，翻译消息或汇总未读内容。

## 从源码构建

准备[指定版本的 Flutter](.fvmrc)、Python 3 和目标平台的开发工具。在新克隆的仓库中执行以下命令。
如需登录，请从 [my.telegram.org](https://my.telegram.org) 获取自己的 API 凭据，
填入 Git 忽略的 `lib/config/secrets.dart`。仅运行测试时可保留示例值。

```sh
cp lib/config/secrets_example.dart lib/config/secrets.dart
flutter pub get
```

按目标平台选择一条命令。Linux 和 Windows 还需按照[原生依赖说明](NATIVE.md)将动态库放入应用目录。鸿蒙请参阅[构建指南](ohos/README.md)。

```sh
./scripts/build-tdjson-android.sh arm64-v8a
./scripts/build-tdjson-ios.sh
./scripts/build-tdjson-desktop.sh macos native-libs/libtdjson.dylib
./scripts/build-tdjson-desktop.sh linux native-libs/libtdjson.so x64
./scripts/build-tdjson-desktop.sh windows native-libs/tdjson.dll x64
```

执行 `python3 scripts/analyze_flutter.py` 和 `flutter test` 检查源码。

[原生依赖](NATIVE.md) · [鸿蒙](ohos/README.md) · [测试](test/README.md) · [本地化](docs/localization.md) · [贡献指南](AGENTS.md)

<details>
<summary>为什么叫“Mithka”？</summary>

这个名字源于企鹅吉祥物与两个微小质量单位之间的文字游戏：

- 企鹅吉祥物引出 **pengram**：🐧 + *gram*。读作 *penta-gram* 时约为 **5 克**。
- 一 **mithqāl**（مثقال，传统质量单位）等于 **4.6875 克**。

**Mithka** 源自 *mithqāl*——在想象中的天平上，它恰巧比 5 克的（Tele）gram 企鹅还要轻巧一点。

</details>

## 许可证与商标

Mithka 基于 [BSD 3-Clause License](LICENSE) 开源。

TDLib 以及 `third_party/` 目录下的组件分别遵循各自的开源许可证。Mithka 不随应用分发任何第三方应用的专有资源或商标。

Mithka 是独立开发的非官方项目，与 Telegram 不存在任何隶属、认可或其他关联。
“Telegram”商标归其权利人所有。

Mithka 同样与腾讯或 QQ 不存在任何隶属、认可、赞助或其他关联。项目不使用、包含、
复制或再分发任何 QQ 专有资源。“腾讯”“QQ”及其相关商标和资源均归各自所有者所有。

从源码构建时，Mithka 使用你自行提供的 Telegram API 凭据通过 TDLib 连接
Telegram。请遵守 Telegram 的[服务条款](https://telegram.org/tos)与
[API 条款](https://core.telegram.org/api/terms)。
