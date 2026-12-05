import 'dart:io';
import 'dart:typed_data';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teigi/app.dart';
import 'package:teigi/core/audio_tags/audio_metadata_reader.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/matched_draft_data.dart';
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

  testWidgets('Manual metadata field editing, lyrics editing, local cover replace/remove with per-track status (CHECK 2)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    final mp3Fixture = File('test/fixtures/audio_tags/sample.mp3');
    final mp3File = File('${tempDir.path}/track_edit.mp3')
      ..writeAsBytesSync(mp3Fixture.readAsBytesSync());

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
          files: [DropItemFile(mp3File.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpAndSettle();

    final state = tester.state<AudioTagEditorViewState>(find.byType(AudioTagEditorView));
    expect(state.items.length, 1);
    final track = state.items.first;

    // 1. Initial status: Ready (就绪)
    expect(find.text('就绪'), findsWidgets);
    expect(track.isDirty, isFalse);

    // 2. Manual field editing: Title, Artist, Album, Year
    final titleFieldFinder = find.widgetWithText(TextField, 'Playable MP3 Title');
    expect(titleFieldFinder, findsOneWidget);
    await tester.enterText(titleFieldFinder, 'Manual Edited Title');
    await tester.pumpAndSettle();

    expect(track.isDirty, isTrue);
    expect(find.text('未保存'), findsWidgets);
    expect(track.metadata.title, 'Manual Edited Title');

    final artistFieldFinder = find.widgetWithText(TextField, 'Playable MP3 Artist');
    await tester.enterText(artistFieldFinder, 'Manual Edited Artist');
    await tester.pumpAndSettle();
    expect(track.metadata.artist, 'Manual Edited Artist');

    // 3. Lyrics editing
    final lyricsFinder = find.widgetWithText(TextField, track.metadata.lyrics!);
    expect(lyricsFinder, findsOneWidget);
    await tester.enterText(lyricsFinder, 'New Manual Lyrics Line 1\nLine 2');
    await tester.pumpAndSettle();
    expect(track.metadata.lyrics, 'New Manual Lyrics Line 1\nLine 2');

    // 4. Local cover replace
    final coverPng = File('test/fixtures/audio_tags/cover.png').readAsBytesSync();
    state.setTrackCover(track, coverPng);
    await tester.pumpAndSettle();
    expect(track.metadata.hasCover, isTrue);
    expect(track.metadata.coverBytes?.length, coverPng.length);
    expect(track.isDirty, isTrue);

    // 5. Local cover remove
    final removeCoverFinder = find.byTooltip('移除封面');
    expect(removeCoverFinder, findsOneWidget);
    await tester.tap(removeCoverFinder);
    await tester.pumpAndSettle();
    expect(track.metadata.hasCover, isFalse);
    expect(track.metadata.coverBytes, isNull);
    expect(find.text('无封面'), findsOneWidget);

    // 6. Clear lyrics
    final clearLyricsFinder = find.text('清空歌词');
    expect(clearLyricsFinder, findsOneWidget);
    await tester.tap(clearLyricsFinder);
    await tester.pumpAndSettle();
    expect(track.metadata.hasLyrics, isFalse);

    // 7. Revert changes
    final revertFinder = find.text('放弃更改');
    expect(revertFinder, findsOneWidget);
    await tester.tap(revertFinder);
    await tester.pumpAndSettle();

    expect(track.isDirty, isFalse);
    expect(track.metadata.title, 'Playable MP3 Title');
    expect(track.metadata.artist, 'Playable MP3 Artist');
    expect(track.metadata.hasCover, isTrue);
    expect(find.text('就绪'), findsWidgets);
  });

  testWidgets('Per-track save persists edited fields, cover and lyrics without re-encoding (CHECK 2)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    final mp3Fixture = File('test/fixtures/audio_tags/sample.mp3');
    final mp3File = File('${tempDir.path}/track_save.mp3')
      ..writeAsBytesSync(mp3Fixture.readAsBytesSync());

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
          files: [DropItemFile(mp3File.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpAndSettle();

    final state = tester.state<AudioTagEditorViewState>(find.byType(AudioTagEditorView));
    final track = state.items.first;

    // Edit fields
    final titleFinder = find.widgetWithText(TextField, 'Playable MP3 Title');
    await tester.enterText(titleFinder, 'Saved Custom Title');
    final artistFinder = find.widgetWithText(TextField, 'Playable MP3 Artist');
    await tester.enterText(artistFinder, 'Saved Custom Artist');
    final lyricsFinder = find.widgetWithText(TextField, track.metadata.lyrics!);
    await tester.enterText(lyricsFinder, 'Saved Custom Lyrics Line');
    await tester.pumpAndSettle();

    // Verify disk has NOT been modified before explicit save action
    final preSaveMeta = AudioMetadataReader.parseAudioFileSync(mp3File.path);
    expect(preSaveMeta.title, 'Playable MP3 Title');

    // Tap Save Track
    final saveButton = find.widgetWithText(FilledButton, '保存曲目');
    expect(saveButton, findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(saveButton);
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pumpAndSettle();

    // Verify status becomes Saved (已保存)
    expect(find.text('已保存'), findsWidgets);
    expect(track.isDirty, isFalse);

    // Verify file on physical disk was safely written and updated
    final postSaveMeta = AudioMetadataReader.parseAudioFileSync(mp3File.path);
    expect(postSaveMeta.title, 'Saved Custom Title');
    expect(postSaveMeta.artist, 'Saved Custom Artist');
    expect(postSaveMeta.lyrics, 'Saved Custom Lyrics Line');
    expect(postSaveMeta.hasCover, isTrue);
  });

  testWidgets('Batch save workflow saves all dirty tracks with safe writer and updates per-track status (CHECK 2)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    final mp3Fixture = File('test/fixtures/audio_tags/sample.mp3');
    final flacFixture = File('test/fixtures/audio_tags/sample.flac');

    final file1 = File('${tempDir.path}/batch1.mp3')..writeAsBytesSync(mp3Fixture.readAsBytesSync());
    final file2 = File('${tempDir.path}/batch2.flac')..writeAsBytesSync(flacFixture.readAsBytesSync());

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
          files: [DropItemFile(file1.path), DropItemFile(file2.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpAndSettle();

    final state = tester.state<AudioTagEditorViewState>(find.byType(AudioTagEditorView));
    expect(state.items.length, 2);

    // Edit track 1 (MP3)
    final title1 = find.widgetWithText(TextField, 'Playable MP3 Title');
    await tester.enterText(title1, 'Batch MP3 Title');
    await tester.pumpAndSettle();

    // Select and edit track 2 (FLAC)
    await tester.tap(find.text('Playable FLAC Title'));
    await tester.pumpAndSettle();

    final title2 = find.widgetWithText(TextField, 'Playable FLAC Title');
    await tester.enterText(title2, 'Batch FLAC Title');
    await tester.pumpAndSettle();

    // Verify batch save button shows count (2)
    expect(find.text('保存全部 (2)'), findsOneWidget);

    // Execute Batch Save
    final batchSaveButton = find.text('保存全部 (2)');
    await tester.runAsync(() async {
      await tester.tap(batchSaveButton);
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pumpAndSettle();

    // Verify both items have Saved status
    expect(state.items[0].status, TrackSaveStatus.saved);
    expect(state.items[1].status, TrackSaveStatus.saved);
    expect(state.dirtyCount, 0);

    // Verify disk files were updated
    final read1 = AudioMetadataReader.parseAudioFileSync(file1.path);
    final read2 = AudioMetadataReader.parseAudioFileSync(file2.path);
    expect(read1.title, 'Batch MP3 Title');
    expect(read2.title, 'Batch FLAC Title');
  });

  testWidgets('Matched online cover art and lyrics in draft can be saved to disk (CHECK 2)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    final m4aFixture = File('test/fixtures/audio_tags/sample.m4a');
    final m4aFile = File('${tempDir.path}/matched_save.m4a')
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

    final state = tester.state<AudioTagEditorViewState>(find.byType(AudioTagEditorView));
    final track = state.items.first;

    final coverPng = File('test/fixtures/audio_tags/cover.png').readAsBytesSync();
    const matchedLyrics = 'Matched Online Lyrics Line 1\nLine 2';

    // Simulate online match draft applied to track
    state.updateTrackMetadata(
      track,
      track.metadata.copyWith(
        title: 'Matched Online Title',
        artist: 'Matched Online Artist',
        album: 'Matched Online Album',
        lyrics: matchedLyrics,
        coverBytes: coverPng,
        coverMime: 'image/png',
        matchedDraft: MatchedDraftData(
          matchId: 'test_match_1',
          sourceProvider: 'MusicBrainz + LRCLIB',
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverProvenance: const ContentProvenance.openMetadata(),
          lyricsProvenance: const ContentProvenance.openMetadata(),
          matchedAt: DateTime(2026, 11, 21),
          candidateTitle: 'Matched Online Title',
          candidateArtist: 'Matched Online Artist',
          candidateAlbum: 'Matched Online Album',
          appliedFields: const {'title', 'artist', 'album', 'cover', 'lyrics'},
          obligationsNotice: 'Permitted non-commercial attribution',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify draft banner is visible
    expect(find.text('已匹配草稿（未保存）'), findsOneWidget);
    expect(track.isDirty, isTrue);

    // Save Track
    final saveButton = find.widgetWithText(FilledButton, '保存曲目');
    await tester.runAsync(() async {
      await tester.tap(saveButton);
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pumpAndSettle();

    expect(track.status, TrackSaveStatus.saved);

    // Verify file on disk contains matched online cover art and lyrics
    final reread = AudioMetadataReader.parseAudioFileSync(m4aFile.path);
    expect(reread.title, 'Matched Online Title');
    expect(reread.artist, 'Matched Online Artist');
    expect(reread.album, 'Matched Online Album');
    expect(reread.lyrics, matchedLyrics);
    expect(reread.hasCover, isTrue);
    expect(reread.coverBytes?.length, coverPng.length);
  });
}
