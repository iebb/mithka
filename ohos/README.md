# Mithka HarmonyOS (ohos) 宿主工程

mithka 的 HarmonyOS NEXT 宿主工程，由鸿蒙 Flutter fork 的 `flutter create --platforms ohos` 生成并定制。Dart 侧构建由 `flutter build hap` 驱动，本目录只包含工程结构与应用配置。

## 环境要求

- 鸿蒙 Flutter fork（openharmony-sig/flutter_flutter）3.44.9+ohos 及以上，需在 PATH 中
- DevEco Studio command-line-tools，SDK API 26 及以上（`DEVECO_SDK_HOME` 指向其 sdk 目录）——这是未打补丁的引擎 embedding 所需的 SDK；CI 使用已验证的 API 22 镜像与受控的 embedding HAR 兼容补丁（见 .github/workflows/release.yml 的 `Patch the engine embedding HAR` 步骤）作为同一可支持组合，本地无需补丁时请升级至 API 26
- hvigor / ohpm / node（command-line-tools 自带，加入 PATH）

版本低于要求时的典型症状：hvigor 编译 ArkTS 报 `Namespace 'autoFillManager' has no exported member 'AutoFillType'`——这是引擎 embedding 依赖 API 26 类型，升级 command-line-tools 至 API 26 即可；CI 的 API 22 路径通过 pinned 的 embedding HAR 补丁（本地类型别名 + 仅在 API 26 以下 early-return 的辅助）使同一源码在 API 22 SDK 上可编译，行为保持一致。

## 构建

```sh
# 1. 启用 OHOS 插件覆盖层，并暂存经 pubspec.lock 校验、补上 TargetPlatform.ohos 分支的依赖副本
bash scripts/enable-ohos-plugins.sh apply
python3 scripts/patch-ohos-packages.py
flutter pub get

# 2. 安装 TDLib 原生库（每次检出后一次；从未签名，产物为 unsigned HAP）
./scripts/build-hap.sh

# 3. 构建 HAP
flutter build hap --target-platform ohos-arm64 --release --dart-define=MITHKA_OHOS=true
```

构建结束后用 `bash scripts/enable-ohos-plugins.sh revert` 恢复 pubspec 文件。

产物路径：`ohos/entry/build/default/outputs/default/entry-default-signed.hap`（未配置签名时为 unsigned 产物，CI 直接使用）。

首次构建前 flutter 工具会在 `ohos/` 下自动生成 `package.json`、`node_modules/`、`oh_modules/` 等本地文件，均已被 .gitignore 忽略。

## 目录说明

- `AppScope/`：应用级配置（bundleName、版本、图标、名称）
- `entry/`：入口 HAP 模块；`entry/libs/arm64-v8a/` 是 tdjson 安装目标
- `hvigorfile.ts` / `hvigor/` / `build-profile.json5`：hvigor 构建配置

## 启动图标

`artwork/mithka-launcher.svg` 是企鹅图标的矢量原稿。更新原稿后，在仓库根目录重新生成应用、桌面和启动页共用的 PNG，并一同提交。

```sh
rsvg-convert -w 1024 -h 1024 ohos/artwork/mithka-launcher.svg \
  -o ohos/AppScope/resources/base/media/mithka_launcher.png
```

AppGallery 提交流程从待发布的 HAP 读取此图标，缩放为 216 × 216 像素后用于各语言和设备的商店页面。

## 真机回归检查

在英文界面的手机和平板上检查以下入口。CI 的 HarmonyOS 测试使用模拟通道，真机还需验证系统界面与权限。

- 在聊天输入框和账号导入页中，从其他应用复制文字后使用系统粘贴按钮，检查取消、替换选区和快捷键。聊天中粘贴位图只应添加预览。输入法自带的粘贴命令需要发布工作流中的 `patch-ohos-ime-paste.py` 补丁。
- 消息页的「+」菜单保留搜索和社区的顺序。扫码改用系统 Scan Kit，检查取消、相册识别、Telegram 链接，以及普通网址需确认后才能打开。
- 在设置中手动保存本机账号备份，再从添加账号页检查恢复和导入。确认已登录的账号不重复列出，删除一份备份不影响其他账号。安全存储不可用时隐藏入口。
- 「支持我们」改为打开当前应用的应用市场详情页、问题反馈和 Telegram 频道。检查手机和分栏布局都不显示订阅购买按钮。
- 有发布权限的账号可从相册或相机创建照片动态。检查取消编辑、发布和查看结果。无权限的账号仍隐藏发布入口。
