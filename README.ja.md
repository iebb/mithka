# Mithka

[English](README.md) · [简体中文](README.zh-CN.md) · 日本語 · [mithka.ieb.app](https://mithka.ieb.app)

[![Stable release](https://img.shields.io/github/v/release/iebb/mithka?label=stable)](https://github.com/iebb/mithka/releases/latest)
[![Quality](https://github.com/iebb/mithka/actions/workflows/quality.yml/badge.svg?branch=master&event=push)](https://github.com/iebb/mithka/actions/workflows/quality.yml)
[![Platform builds](https://github.com/iebb/mithka/actions/workflows/platform-builds.yml/badge.svg?branch=master&event=push)](https://github.com/iebb/mithka/actions/workflows/platform-builds.yml)
[![BSD 3-Clause](https://img.shields.io/github/license/iebb/mithka)](LICENSE)

![Mithka — 独立系の Telegram クライアント](docs/images/mithka-github-banner.png)

Mithka はスマートフォン、タブレット、パソコンで使える独立開発の Telegram クライアントです。
チャット一覧と会話を並べたり、動画を別ウィンドウで再生したりできます。
[iPhone Duo](docs/iphone-duo.md) を開くと 2 ペイン表示が使えます。

## ダウンロード

| プラットフォーム | 安定版 | ベータ版とナイトリー |
| --- | --- | --- |
| <img src="docs/images/platforms/android.svg" alt="" width="18" height="18" align="center"> Android | [Google Play](https://play.google.com/store/apps/details?id=ad.neko.mithka) · [APK](https://github.com/iebb/mithka/releases/latest) | [オープンテスト](https://play.google.com/apps/testing/ad.neko.mithka) · [APK](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/ios.svg" alt="" width="18" height="18" align="center"> iPhone · iPad | [App Store](https://apps.apple.com/us/app/mithka/id6783830742) | [TestFlight](https://testflight.apple.com/join/tVC8WkbW) |
| <img src="docs/images/platforms/macos.svg" alt="" width="18" height="18" align="center"> macOS 12+ | [Mac App Store](https://apps.apple.com/us/app/mithka/id6783830742?platform=mac) · [ZIP](https://github.com/iebb/mithka/releases/latest) | [TestFlight](https://testflight.apple.com/join/tVC8WkbW) · [ZIP](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/windows.svg" alt="" width="18" height="18" align="center"> Windows · x64 / ARM64 | [EXE · ZIP](https://github.com/iebb/mithka/releases/latest) | [ナイトリー](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/linux.svg" alt="" width="18" height="18" align="center"> Linux · x64 / ARM64 | [AppImage · tar.gz](https://github.com/iebb/mithka/releases/latest) | [ナイトリー](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |
| <img src="docs/images/platforms/harmonyos.svg" alt="" width="18" height="18" align="center"> HarmonyOS NEXT | [AppGallery](https://appgallery.huawei.com/app/detail?id=ad.neko.mithka) · [HAP](https://github.com/iebb/mithka/releases/latest) | [ナイトリー](https://github.com/iebb/mithka/releases?q=prerelease%3Atrue) |

macOS では自動更新に対応する **Mac App Store** 版がおすすめです。Windows ではインストーラーとポータブル ZIP、Linux では AppImage と tar.gz を選べます。Ubuntu での動画再生には
`gstreamer1.0-plugins-base`、`gstreamer1.0-plugins-good`、`gstreamer1.0-libav` をインストールしてください。

GitHub の Mac 用 ZIP はアドホック署名で、Apple の公証を受けていません。

![Mithka のデスクトップ、iPad、iPhone Duo のレイアウトモックアップ](docs/images/mithka-github-devices.png)

*架空の会話を使ったレイアウトのイメージです。*

## 主な機能

- **チャットの整理**　アカウントの切り替え、フォルダー分け、フォーラムのトピック移動ができます。
- **メッセージの作成**　一部の引用、文字の装飾、送信予約、ビデオメッセージの録画に対応しています。
- **動画を見ながら会話**　[Cineplay](https://github.com/iebb/cineplay) でストリーミング再生やシーク時のプレビューができます。対応端末ではピクチャ・イン・ピクチャも使えます。
- **未読の確認**　ストーリーやチャンネルの投稿を閲覧し、メッセージの翻訳や未読の要約を利用できます。

## ソースからビルド

[指定バージョンの Flutter](.fvmrc)、Python 3、対象プラットフォームの開発環境を用意し、クローン直後のリポジトリで実行します。
ログインするには [my.telegram.org](https://my.telegram.org) で自分の API 認証情報を取得し、Git の管理対象外の `lib/config/secrets.dart` に記入します。テストにはサンプルの値を使えます。

```sh
cp lib/config/secrets_example.dart lib/config/secrets.dart
flutter pub get
```

対象のプラットフォームに合うコマンドを 1 つ実行します。Linux と Windows では[ネイティブ環境の手順](NATIVE.md)に従い、ライブラリをアプリ内に配置してください。HarmonyOS は[専用ガイド](ohos/README.md)を参照してください。

```sh
./scripts/build-tdjson-android.sh arm64-v8a
./scripts/build-tdjson-ios.sh
./scripts/build-tdjson-desktop.sh macos native-libs/libtdjson.dylib
./scripts/build-tdjson-desktop.sh linux native-libs/libtdjson.so x64
./scripts/build-tdjson-desktop.sh windows native-libs/tdjson.dll x64
```

コードの検証には `python3 scripts/analyze_flutter.py` と `flutter test` を使います。

[ネイティブ環境](NATIVE.md) · [HarmonyOS](ohos/README.md) · [テスト](test/README.md) · [翻訳](docs/localization.md) · [貢献ガイド](AGENTS.md)

<details>
<summary>名前の由来</summary>

この名前は、ペンギンのマスコットと 2 つのごく小さな質量の単位から着想を得た、
ちょっとした言葉遊びです。

- マスコットから連想されるのは **pengram** です: 🐧 + *gram*。これを *penta-gram* と読むと、
  およそ **5 g** になります。
- 伝統的な質量の単位である **mithqāl**（مثقال）は、1 つで **4.6875 g** です。

*mithqāl* に由来する **Mithka** は、空想の天秤の上で 5 グラムのペンギンより
わずかに軽い、羽のように軽い存在なのです。

</details>

## ライセンスと商標

Mithka は [BSD 3-Clause License](LICENSE) の下でライセンスされています。

TDLib と `third_party/` 以下のコンポーネントには、引き続きそれぞれの
ライセンスが適用されます。Mithka は、サードパーティのアプリケーションの独自アセットや商標を配布しません。

Mithka は独立した非公式のプロジェクトです。Telegram とは提携しておらず、
承認も受けておらず、関係もありません。「Telegram」はその権利者の
商標です。

Mithka は Tencent や QQ とも提携しておらず、承認、後援その他の関係も
ありません。QQ の独自アセットを使用、同梱、複製、再配布することはありません。
「Tencent」「QQ」および関連する商標とアセットは、それぞれの
所有者に帰属します。

ソースからビルドする場合、Mithka はご自身で用意した API 認証情報を使って
TDLib 経由で Telegram に接続します。Telegram の
[利用規約](https://telegram.org/tos)と
[API 利用規約](https://core.telegram.org/api/terms)に従ってご利用ください。
