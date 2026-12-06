# Teigi

**English** | [简体中文](README_zh.md)

A cross-platform media format conversion tool (Flutter + FFmpeg), supporting desktop (Windows / macOS / Linux) and Android.

## Features

- Drag in files / pick files / system share (Android Share Sheet), recommended target formats, batch selection and configuration
- Queue: progress, speed, ETA, retry, clear completed
- Custom target extension for any format, can be saved as a preset
- Material 3 adaptive layout (compact phone / medium tablet / wide desktop)
- Android foreground service for background transcoding and notification-bar real-time progress control (supports direct cancel)
- Simplified Chinese / Japanese / English

## Environment

- Flutter SDK (stable, Dart SDK ^3.12.2)
- Windows: Visual Studio 2022 (C++ desktop workload) + ffmpeg (in PATH, or in the install directory `data/ffmpeg`, or specified in settings)
- Android: JDK 17, Android SDK (minSdkVersion 24, i.e. Android 7.0+)

## Development and build

### Desktop

```bash
flutter pub get
flutter test
flutter build windows --release
```

### Android

```bash
# Debug build
flutter build apk --debug

# Release build (split artifacts per ABI recommended)
flutter build apk --release --split-per-abi
```

Build artifacts are in `build/app/outputs/flutter-apk/`:
- `app-arm64-v8a-release.apk` (mainstream 64-bit phones)
- `app-armeabi-v7a-release.apk` (older 32-bit devices)
- `app-x86_64-release.apk` (emulators / 64-bit x86 tablets)

## Distribution

```powershell
powershell -ExecutionPolicy Bypass -File tools/build_dist.ps1
```

Artifacts are in `build/outputdir/`:

| File | Description |
|------|------|
| `windows-{x64,arm64}-release.zip` | App only |
| `windows-{x64,arm64}-ffmpeg-release.zip` | App + ffmpeg in the build machine's PATH |
| `windows-{x64,arm64}-installer.exe` | Inno Setup installer (can omit / embed / download ffmpeg at install time) |

To build a single architecture:

```powershell
powershell -ExecutionPolicy Bypass -File tools/build_dist.ps1 -Arch x64
```

The installer requires [Inno Setup](https://jrsoftware.org/isinfo.php) installed locally.

The current Flutter `flutter build windows` **does not have** `--target-platform` and only compiles for the local CPU: on an x64 computer it produces x64 artifacts, on an ARM64 computer it produces arm64 artifacts. To produce the other architecture, run the script again on a Windows machine (or CI runner) of that architecture.

## Devices not supported by official builds

Android: official builds only run on devices that pass Google security certification.

Windows: the official builds of this software do not support Huawei devices. If you need to use it on a Huawei device, build the source code yourself.

Linux: the official builds of this software do not support some distributions. If you need to use it, build the source code yourself.

Devices that do not meet the above requirements will exit immediately when running an official build, with no explanation in the app. The source code contains no such check, and self-built versions have no such restriction.
