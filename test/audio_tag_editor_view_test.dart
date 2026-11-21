import 'dart:io';
import 'dart:typed_data';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teigi/app.dart';
import 'package:teigi/core/ffmpeg/engine/desktop_ffmpeg_engine.dart';
import 'package:teigi/core/ffmpeg/engine/ffmpeg_engine.dart';
import 'package:teigi/core/models/app_settings.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_tag_editor_view.dart';
import 'package:teigi/features/tools/tools_page.dart';
import 'package:teigi/providers/ffmpeg_provider.dart';
import 'package:teigi/providers/settings_provider.dart';

class _FakeFfmpegNotifier extends FfmpegStatusNotifier {
  @override
  Future<FfmpegEngineStatus> build() async {
    return const FfmpegEngineStatus(
      isReady: true,
      version: 'test-0.0',
      resolvedExecutablePath: 'ffmpeg',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('teigi_widget_audio_test_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('Navigation from ToolsPage to AudioTagEditorView and back (CHECK 2)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
          ffmpegStatusProvider.overrideWith(
            () => _FakeFfmpegNotifier(),
          ),
          ffmpegEngineProvider.overrideWithValue(DesktopFfmpegEngine()),
        ],
        child: const TeigiApp(),
      ),
    );
    await tester.pump();

    // 1. Go to Tools page
    router.go('/tools');
    await tester.pumpAndSettle();

    expect(find.byType(ToolsPage), findsOneWidget);
    expect(find.text('工具箱'), findsWidgets);
    expect(find.text('NCM 解密'), findsOneWidget);
    expect(find.text('音频标签'), findsOneWidget);

    // 2. Tap Audio Tag Editor card
    await tester.tap(find.text('音频标签'));
    await tester.pumpAndSettle();

    expect(find.byType(AudioTagEditorView), findsOneWidget);
    expect(find.text('MP3 · FLAC · M4A · OGG'), findsOneWidget);

    // 3. Tap back button
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    expect(find.byType(ToolsPage), findsOneWidget);
  });

  testWidgets('AudioTagEditorView desktop drop and real metadata fields display (CHECK 2 & CHECK 3)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    // Use committed playable audio fixtures
    final mp3Fixture = File('test/fixtures/audio_tags/sample.mp3');
    final flacFixture = File('test/fixtures/audio_tags/sample.flac');

    final mp3File = File('${tempDir.path}/track1.mp3')
      ..writeAsBytesSync(mp3Fixture.readAsBytesSync());

    final flacFile = File('${tempDir.path}/track2.flac')
      ..writeAsBytesSync(flacFixture.readAsBytesSync());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
          ffmpegStatusProvider.overrideWith(
            () => _FakeFfmpegNotifier(),
          ),
          ffmpegEngineProvider.overrideWithValue(DesktopFfmpegEngine()),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify DropTarget exists
    final dropTargetFinder = find.byType(DropTarget);
    expect(dropTargetFinder, findsWidgets);
    final dropTarget = tester.widget<DropTarget>(dropTargetFinder.first);

    // Simulate drop done within real async context for isolate execution
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [
            DropItemFile(mp3File.path),
            DropItemFile(flacFile.path),
          ],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpAndSettle();

    // Verify multiple imported files are displayed (in list and inspector)
    expect(find.text('Playable MP3 Title'), findsNWidgets(2));
    expect(find.text('Playable FLAC Title'), findsOneWidget);
    expect(find.text('2 个音频文件'), findsOneWidget);

    // Verify metadata inspector fields for the currently selected MP3 track
    expect(find.text('Playable MP3 Artist'), findsWidgets);
    expect(find.text('Playable MP3 Album'), findsOneWidget);
    expect(find.text('1/10'), findsOneWidget);
    expect(find.textContaining('Playable MP3 Lyrics Line 1'), findsOneWidget);

    // Verify cover art image is rendered
    expect(find.byType(Image), findsWidgets);

    // Select the second (FLAC) track
    await tester.tap(find.text('Playable FLAC Title'));
    await tester.pumpAndSettle();

    expect(find.text('Playable FLAC Artist'), findsWidgets);
    expect(find.text('Playable FLAC Album'), findsOneWidget);
    expect(find.textContaining('Playable FLAC Lyrics Line 1'), findsOneWidget);

    // Clear list
    await tester.tap(find.text('清空列表'));
    await tester.pumpAndSettle();

    expect(find.text('MP3 · FLAC · M4A · OGG'), findsOneWidget);
    expect(find.text('Playable MP3 Title'), findsNothing);
  });

  testWidgets('AudioTagEditorView narrow layout rendering (width < 800) without overflow (CHECK 2)', (tester) async {
    // Narrow viewport (mobile 390x844)
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'en'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    final m4aFixture = File('test/fixtures/audio_tags/sample.m4a');
    final m4aFile = File('${tempDir.path}/track.m4a')
      ..writeAsBytesSync(m4aFixture.readAsBytesSync());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
          ffmpegStatusProvider.overrideWith(
            () => _FakeFfmpegNotifier(),
          ),
          ffmpegEngineProvider.overrideWithValue(DesktopFfmpegEngine()),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify empty state rendered cleanly
    expect(find.text('Add Audio Files'), findsWidgets);

    // Simulate drop in narrow mode
    final dropTargetFinder = find.byType(DropTarget);
    final dropTarget = tester.widget<DropTarget>(dropTargetFinder.first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(m4aFile.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpAndSettle();

    // Verify narrow layout renders ExpansionTile with real fields and no overflow
    expect(find.text('Playable M4A Title'), findsNWidgets(2));
    expect(find.text('Playable M4A Artist'), findsWidgets);
    expect(find.text('Playable M4A Album'), findsOneWidget);
    expect(find.text('3/10'), findsOneWidget);
    expect(find.textContaining('Playable M4A Lyrics Line 1'), findsOneWidget);
  });

  testWidgets('AudioTagEditorView displays error on malformed/empty files (CHECK 2)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    final emptyFile = File('${tempDir.path}/corrupt.mp3')..writeAsBytesSync(Uint8List(0));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
          ffmpegStatusProvider.overrideWith(
            () => _FakeFfmpegNotifier(),
          ),
          ffmpegEngineProvider.overrideWithValue(DesktopFfmpegEngine()),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropTargetFinder = find.byType(DropTarget);
    final dropTarget = tester.widget<DropTarget>(dropTargetFinder.first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(emptyFile.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpAndSettle();

    // Expect ERR badge and error message
    expect(find.text('ERR'), findsOneWidget);
    expect(find.textContaining('Empty audio file'), findsOneWidget);
  });
}
