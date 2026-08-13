# Teigi

An efficient desktop media format conversion tool (Flutter).

## Features

- No preset format limits; supports custom target format (configuration can be saved as a quick format)
- Full queue management: batch import, drag-and-drop import, per-file or batch target format specification
- Real-time progress, remaining-time estimate, multi-concurrency, GPU acceleration (hardware encoder auto-detection)
- Configuration items shown dynamically based on the target format
- Material You design with adaptive windows (compact, medium, and wide layouts)
- Multilingual: Simplified Chinese / Japanese / English

## Tech stack

| Category | Technology |
|------|------|
| Framework | Flutter 3.22+ (desktop-first) |
| State management | Riverpod 2.x |
| Routing | go_router |
| File picker | file_picker / desktop_drop |
| Persistence | shared_preferences |
| Conversion core | ffmpeg (system PATH or custom path) |

## Requirements

- Flutter SDK (stable)
- Windows: Visual Studio 2022 (with C++ desktop workload)
- ffmpeg (findable via `where ffmpeg`, or specify the path in settings)
- Windows developer mode (plugin builds require symlink support)

## Development

```bash
flutter pub get
flutter test       # run all unit and widget tests
flutter build windows --debug
```

## Project structure

```
lib/
├── main.dart               # entry (window initialization + settings loading)
├── app.dart                # root widget + routing
├── core/
│   ├── ffmpeg/             # detection, command-line construction, progress parsing, hardware acceleration
│   ├── models/             # task/option/format/settings models
│   └── utils/              # output file naming
├── features/
│   ├── home/               # main screen (adaptive layout)
│   ├── queue/              # queue panel
│   ├── settings/           # settings page + about page
│   └── format_config/      # format selection and transcoding configuration
├── i18n/                   # localization (zh / ja / en)
├── providers/              # Riverpod state (settings/queue/engine/ffmpeg/quick formats)
├── theme/                  # Material 3 theme
└── widgets/                # common components
```

## Tests

```bash
flutter test
```

Covers: progress parsing, queue state transitions, file naming, app smoke tests, settings page navigation.
