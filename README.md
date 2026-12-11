<div align="center">

<img src="assets/images/logo.png" width="96" height="96" alt="绿果移动版">

# 绿果移动版 lvguo-mobile

**[`lvguo-core`](https://github.com/Amor5207/lvguo-core) 的官方衍生作品 · 基于 Flutter 与 `lvguo-core` 构建的跨端短剧客户端**

[![Derivative](https://img.shields.io/badge/derivative%20of-lvguo--core-16a34a?style=flat-square)](https://github.com/Amor5207/lvguo-core)
[![Flutter](https://img.shields.io/badge/Flutter-Android%20%7C%20iOS%20%7C%20iPadOS-02569B?style=flat-square)](https://flutter.dev)
[![Release](https://img.shields.io/github/v/release/10268697/lvguo-mobile?style=flat-square&color=22c55e)](https://github.com/10268697/lvguo-mobile/releases)
[![License](https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square)](LICENSE)

[重要说明](#重要说明请务必阅读) · [界面预览](#界面预览) · [功能特性](#功能特性) · [本地构建](#本地构建) · [开源协议](#开源协议与免责声明)

</div>

> [!IMPORTANT]
> ## 重要说明（请务必阅读）
>
> **本项目是 [`lvguo-core`](https://github.com/Amor5207/lvguo-core) 的衍生作品，原本仅是作者自用的移动端客户端。**
>
> 鉴于近期在 `lvguo-core` 里有不少朋友在问 Android 端，作者便把自己平时用的这个版本稍微整理完善了一下，决定开源出来，希望能帮到有需要的人。但在此必须把话说在前面：
>
> - **本仓库不提供长期维护**：作者**只修复自己在使用中遇到的 Bug，以及自己用着不爽的地方**。
> - **不处理任何 Issue 与 PR**：不会回复、跟进或合并任何 Issue / Pull Request，如有功能需求、界面调整或适配诉求，请直接 Fork 后自行修改完善。
> - **鼓励自行构建上层应用，拥抱 Vibe Coding**：作者本人是一名后端开发，非常讨厌写 UI，也没有什么审美；再加上每个人的审美偏好和操作习惯本就千差万别，很难做到让所有人满意。在如今的 AI 时代，借助 AI 与 `lvguo-core` 亲手做一个完全符合自己习惯的 App 已经并非难事——**拥抱 Vibe Coding 吧！**
>
> **一点背景与感谢**：这个项目最初只是写着玩的。一开始作者甚至不知道手机端看短剧是有广告的，只是觉得缺少 TV 端和 PC 端，所以最初压根没打算做其他端；后来维护这些上层客户端确实把作者搞得焦头烂额，甚至一度不想管了。但看到有这么多人真正在使用、在支持，作者还是坚持了下来。非常感谢大家一路以来的支持！如今把这份自用代码整理开源，作者实在没有精力继续维护它了，也衷心期待有能力、有精力的开发者能够基于此做出更好的产品。

---

## 界面预览

<div align="center">
  <img src="docs/screenshots/01_home.jpg" width="28%" alt="首页">
  <img src="docs/screenshots/02_rank.jpg" width="28%" alt="榜单">
  <img src="docs/screenshots/03_browse.jpg" width="28%" alt="分类">
</div>

## 直接下载体验

Android（`arm64-v8a`）预编译安装包已直接附在 [GitHub Releases](https://github.com/10268697/lvguo-mobile/releases) 中，下载安装即可使用。

## 功能特性

- **纯本地核心直连**：通过后台 Isolate 调用 `liblvguo_core.so`（Android）或 `LvguoCore.xcframework`（iOS / iPadOS），内建本地 CENC 流式解密服务，无需自建后端服务器，支持 `lvguo-core` 动态核心热更新与版本检查。
- **手机与平板 / iPad 自适应布局**：采用液态玻璃（Liquid Glass）浅 / 深双主题视觉语言，手机端采用悬浮胶囊底栏与沉浸式竖屏体验，平板 / iPad 自动切换宽屏侧边导航与多列网格。
- **便捷原生授权登录**：
  - **扫码 + 一键跳转授权**：保留二维码与「保存图片」，同时支持一键调起红果短剧 App 完成授权并自动回传同步；
  - **手机号登录 + 短信二次验证一键发送**：触发短信二次验证时支持一键打开系统短信并自动预填号码与内容。
- **离线缓存与离线优先播放**：接入 `lvguo-core` 原生多线程断点下载引擎，支持单集与批量选集缓存，播放已缓存剧集优先读取本地文件。
- **沉浸式刷剧与全功能播放**：支持预载滑切、自动连播、清屏模式、画中画（PiP）、横屏全屏播放与快捷倍速/画质/弹幕调节、完整 6 项弹幕参数调节及评论互动。

## 架构说明

```text
Flutter UI（Android 手机 / 平板 · iOS / iPadOS）
  ├─ 后台 Isolate (dart:ffi) ──► liblvguo_core.so / LvguoCore.xcframework
  ├─ 原生视频播放器 (ExoPlayer / AVPlayer) ──► http://127.0.0.1:<port>/media/:vid.mp4 或本地离线文件
  └─ Platform Channel ──► 红果短剧授权跳转 / 系统短信预填 / 画中画 / APK 更新安装
```

## 本地构建

### 1. 准备 `lvguo-core` 原生核心库

从 [lvguo-core Releases](https://github.com/Amor5207/lvguo-core/releases) 下载对应版本的原生核心动态库：

- Android 64 位（唯一支持架构）：`lvguo-core-android-arm64-v8a.so` → `android/app/src/main/jniLibs/arm64-v8a/liblvguo_core.so`

> 本 fork 只发布 `arm64-v8a`（v8a）单架构，不再保留 `armeabi-v7a`，`build.gradle.kts` 已用 `abiFilters` + `packaging.jniLibs.excludes` 固定。

### 2. 构建 Android APK

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64
```

产物位于 `build/app/outputs/flutter-apk/app-release.apk`。

### 3. iOS 与 iPadOS 构建

1. 从 [lvguo-core Releases](https://github.com/Amor5207/lvguo-core/releases) 下载 `lvguo-core-ios-xcframework.zip`，解压至 `ios/Frameworks/LvguoCore.xcframework`。
2. 在 macOS 上执行 `flutter pub get && flutter build ios --release --no-codesign`。

## 本 Fork 的发版与更新源

> 以下内容仅适用于 `10268697/lvguo-mobile` 这个 fork，上游原作者仓库不提供这些流程。

### 发版（CI 自动编译）

版本号唯一来源是 `pubspec.yaml` 的 `version: <版本名>+<版本号>`，例如 `1.0.0+1`。

- 打 tag 触发：`git tag v1.0.1 && git push origin v1.0.1`
- 或在 Actions 页面手动 `Run workflow`（可临时覆盖版本名 / 版本号 / 更新说明，Release tag 自动取 `v<版本名>`）

CI（[`.github/workflows/android-release.yml`](.github/workflows/android-release.yml)）会：同步上游最新 `lvguo-core` 核心 → 编译签名 `arm64-v8a` APK → 生成 `version.json` → 创建 Release。

需要在仓库 `Settings → Secrets and variables → Actions` 配置（与 `lvguo-Android` 同名）：

| Secret | 说明 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | keystore 文件 base64（`base64 -w0 release.keystore`） |
| `LVGUO_KEY_ALIAS` | 密钥别名 |
| `LVGUO_STORE_PASSWORD` | keystore 密码 |
| `LVGUO_KEY_PASSWORD` | 密钥密码 |

本地构建时若没有设置 `LVGUO_KEYSTORE` 等环境变量，会自动回退 debug 签名。

### 更新源

| 类型 | 来源 |
| --- | --- |
| App 本体更新 | 本仓库 Release 的 `version.json`（`releases/latest/download/version.json`），客户端比较 `versionCode` 判断是否有新版 |
| Core 热更新 | 主通道：官方 `https://update.pengfei.ink/api/v1/core/check?target=android-arm64-v8a&version=<当前版本>&abiVersion=1`，由 core 内建 updater 下载落 `core_hot/`；兜底通道：`lib/core/core_fallback_updater.dart` 查上游 `Amor5207/lvguo-core` 最新 `core-v*` Release 的 `core-manifest.json`，校验 sha256/ELF 后落同一目录。两条通道都是重启生效 |
| 发版内置 Core | CI 每次构建都会用上游最新 `core-v*` 核心覆盖 `jniLibs`（`tool/sync_upstream_core.py`），因此 APK 自带的一定不旧于官方通道；即使热更不可用也能播 |

关于 core 通道需要知道的两点：

1. 上游 `hosts/android-tv` 与手机端**共用同一个 `target`（`android-arm64-v8a`）和同一份清单**，即 TV 端与手机端走的是同一个 `core/check` 接口，发布也只需发一次。
2. 官方通道由作者服务端发布，`core-v*` 上 GitHub Release 后**不保证立刻**同步到 `update.pengfei.ink`（当前 GitHub 已发 1.2.4，通道仍是 1.2.3）。所以本 fork 的策略是：**发版时自行把上游最新核心打进 APK**，官方通道只作为“不换包也能吃到后续小版本”的兜底。

兜底逻辑的取舍：

- core 内建 updater 固定 `redirect(Policy::none())`，**无法跟随 GitHub Release 的 302 跳转**，所以 GitHub 兜底只能由宿主侧 Dart 实现。
- 触发条件：官方通道返回“无更新”或检查异常时才会走 GitHub；官方已暂存了更新则直接跳过，避免两条通道互抢 `core_hot`。
- 判定条件：只有上游版本 **严格新于** 当前生效版本、且不旧于官方已暂存版本时才下载；`core_hot/` 里已存在无版本记录的核心时（视为官方暂存）不覆盖。
- 写入前校验 size、sha256 与 ELF 魔数，写完才落 `version.txt`，启动时按 `version.txt` 与包内基线版本比较，只有更新的才加载。

## 开源协议与免责声明

本项目为 [`lvguo-core`](https://github.com/Amor5207/lvguo-core) 的衍生作品，基于 [GNU General Public License v3.0](LICENSE) 开源，仅供个人学习、研究与技术交流使用。
