import 'dart:io';
import 'dart:typed_data';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';
import 'package:teigi/core/models/app_settings.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_match_dialog.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_tag_editor_view.dart';
import 'package:teigi/providers/settings_provider.dart';

class _FakeProvider implements AudioMetadataProvider {
  final List<AudioMatchCandidate> candidates;

  _FakeProvider(this.candidates);

  @override
  String get id => 'musicbrainz';

  @override
  String get name => 'MusicBrainz';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
    Duration timeout = const Duration(seconds: 8),
    HttpClient? client,
  }) async {
    return candidates;
  }

  @override
  Future<Uint8List?> fetchCoverBytes(
    String url, {
    Duration timeout = const Duration(seconds: 8),
    int maxBytes = 5 * 1024 * 1024,
    HttpClient? client,
  }) async {
    final coverFile = File('test/fixtures/audio_tags/cover.png');
    return coverFile.readAsBytesSync();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AudioTagMatcher fakeMatcher;
  late Uint8List coverFixtureBytes;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('teigi_match_widget_test_');
    final coverFile = File('test/fixtures/audio_tags/cover.png');
    coverFixtureBytes = coverFile.readAsBytesSync();

    final sampleCandidates = [
      AudioMatchCandidate(
        id: 'cand_1',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Playable MP3 Title',
        artist: 'Playable MP3 Artist',
        album: 'Classical Masterpieces',
        year: '2023',
        trackNumber: '1',
        coverUrl: 'https://example.com/canon.jpg',
        coverBytes: coverFixtureBytes,
        lyrics: 'Instrumental classical piece\nComposed in D Major',
        score: 0.95,
        confidence: MatchConfidence.high,
        metadataProvenance: const ContentProvenance.openMetadata(),
        coverPermission: const ContentProvenance.publicDomain(
          source: 'Cover Art Archive',
          attribution: 'Public Domain',
        ),
        lyricsPermission: const ContentProvenance.publicDomain(
          source: 'LRCLIB',
          attribution: 'Public Domain',
        ),
      ),
      const AudioMatchCandidate(
        id: 'cand_ineligible',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Alternative Proprietary Title',
        artist: 'Alternative Artist',
        album: 'Best of Classics',
        year: '2020',
        trackNumber: '2',
        coverUrl: 'https://example.com/prop.jpg',
        lyrics: 'Proprietary copyrighted lyric snippet',
        score: 0.70,
        confidence: MatchConfidence.medium,
        coverPermission: ContentProvenance.ineligible(
          source: 'Cover Art Archive',
          ineligibilityReason: 'Artwork copyright retained by owner',
        ),
        lyricsPermission: ContentProvenance.ineligible(
          source: 'LRCLIB',
          ineligibilityReason: 'Modern lyrics lack embedding license',
        ),
      ),
    ];

    fakeMatcher = AudioTagMatcher(
      providers: [_FakeProvider(sampleCandidates)],
      offThread: false,
    );
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('Preview and applying matches in memory with no automatic disk write (CHECK 4)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = (await AppSettings.load(prefs)).copyWith(language: 'zh');

    // Create physical MP3 fixture
    final fixtureFile = File('test/fixtures/audio_tags/sample.mp3');
    final testMp3 = File('${tempDir.path}/sample_test.mp3')
      ..writeAsBytesSync(fixtureFile.readAsBytesSync());

    final initialBytes = testMp3.readAsBytesSync();
    final initialModified = testMp3.lastModifiedSync();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(matcher: fakeMatcher),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropTarget = tester.widget<DropTarget>(find.byType(DropTarget).first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(testMp3.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.text('Playable MP3 Title'), findsWidgets);

    // 1. Locate and tap "Match Online" button
    final matchButton = find.widgetWithText(FilledButton, '在线匹配');
    expect(matchButton, findsOneWidget);
    await tester.tap(matchButton);
    await tester.pumpAndSettle();

    // Verify AudioMatchDialog opened
    expect(find.byType(AudioMatchDialog), findsOneWidget);
    expect(find.text('搜索元数据'), findsOneWidget);

    // Candidate list shows results
    expect(find.text('Playable MP3 Title'), findsWidgets);
    expect(find.text('Classical Masterpieces'), findsWidgets);
    expect(find.text('高匹配'), findsWidgets);

    // Verify lyrics preview is displayed
    expect(find.textContaining('Instrumental classical piece'), findsOneWidget);

    // Verify permission badge is displayed
    expect(find.text('可嵌入（公有领域/开放授权）'), findsWidgets);

    // 2. Tap Apply Match button
    final applyButton = find.widgetWithText(FilledButton, '应用匹配');
    expect(applyButton, findsOneWidget);
    await tester.tap(applyButton);
    await tester.pumpAndSettle();

    // Dialog closed
    expect(find.byType(AudioMatchDialog), findsNothing);

    // Inspector now displays the updated in-memory metadata!
    expect(find.text('Classical Masterpieces'), findsWidgets);
    expect(find.text('已应用匹配元数据到当前文件'), findsOneWidget);

    // 3. SOURCE EVIDENCE: NO AUTOMATIC DISK WRITE
    // The physical file on disk must be 100% UNTOUCHED!
    final postApplyBytes = testMp3.readAsBytesSync();
    final postApplyModified = testMp3.lastModifiedSync();

    expect(postApplyBytes.length, equals(initialBytes.length));
    expect(postApplyBytes, equals(initialBytes),
        reason: 'Audio file bytes on disk must be byte-for-byte identical');
    expect(postApplyModified, equals(initialModified),
        reason: 'Audio file modification timestamp must be unchanged');
  });

  testWidgets('Permission gating disables checkboxes for ineligible cover and lyrics (CHECK 4)', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = (await AppSettings.load(prefs)).copyWith(language: 'zh');

    final fixtureFile = File('test/fixtures/audio_tags/sample.mp3');
    final testMp3 = File('${tempDir.path}/gating_test.mp3')
      ..writeAsBytesSync(fixtureFile.readAsBytesSync());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(matcher: fakeMatcher),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropTarget = tester.widget<DropTarget>(find.byType(DropTarget).first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(testMp3.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '在线匹配'));
    await tester.pumpAndSettle();

    // Select the second candidate (cand_ineligible)
    await tester.tap(find.text('Alternative Proprietary Title'));
    await tester.pumpAndSettle();

    // Verify ineligible permission badge is rendered
    expect(find.text('仅预览（专有版权/无嵌入授权）'), findsWidgets);

    // Verify that the FilterChip for cover and lyrics are disabled (onSelected is null)
    final coverChips = tester.widgetList<FilterChip>(find.byType(FilterChip)).where((c) {
      final labelText = (c.label as Text).data ?? '';
      return labelText.contains('封面');
    });
    expect(coverChips, isNotEmpty);
    expect(coverChips.first.onSelected, isNull, reason: 'Ineligible cover chip must be disabled');

    final lyricsChips = tester.widgetList<FilterChip>(find.byType(FilterChip)).where((c) {
      final labelText = (c.label as Text).data ?? '';
      return labelText.contains('歌词');
    });
    expect(lyricsChips, isNotEmpty);
    expect(lyricsChips.first.onSelected, isNull, reason: 'Ineligible lyrics chip must be disabled');
  });

  testWidgets('Narrow mobile layout (390x844) renders without overflow (CHECK 4)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = (await AppSettings.load(prefs)).copyWith(language: 'zh');

    final fixtureFile = File('test/fixtures/audio_tags/sample.mp3');
    final testMp3 = File('${tempDir.path}/mobile_test.mp3')
      ..writeAsBytesSync(fixtureFile.readAsBytesSync());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(matcher: fakeMatcher),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropTarget = tester.widget<DropTarget>(find.byType(DropTarget).first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(testMp3.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    // Open Match Dialog on narrow layout
    final matchButton = find.widgetWithText(FilledButton, '在线匹配');
    expect(matchButton, findsOneWidget);
    await tester.tap(matchButton);
    await tester.pumpAndSettle();

    // Verify dialog renders without RenderFlex overflow
    expect(find.byType(AudioMatchDialog), findsOneWidget);
    expect(find.text('Playable MP3 Title'), findsWidgets);

    // Apply match on narrow layout
    await tester.tap(find.widgetWithText(FilledButton, '应用匹配'));
    await tester.pumpAndSettle();

    expect(find.byType(AudioMatchDialog), findsNothing);
    expect(find.text('Classical Masterpieces'), findsWidgets);
  });

  testWidgets('Localization verification in zh (CHECK 4)', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = (await AppSettings.load(prefs)).copyWith(language: 'zh');

    final fixtureFile = File('test/fixtures/audio_tags/sample.mp3');
    final testMp3 = File('${tempDir.path}/lang_zh_test.mp3')
      ..writeAsBytesSync(fixtureFile.readAsBytesSync());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(matcher: fakeMatcher),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropTarget = tester.widget<DropTarget>(find.byType(DropTarget).first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(testMp3.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, '在线匹配'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '在线匹配'));
    await tester.pumpAndSettle();
    expect(find.text('搜索元数据'), findsOneWidget);
    expect(find.text('全部来源'), findsOneWidget);
    expect(find.text('应用匹配'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '应用匹配'));
    await tester.pumpAndSettle();
  });

  testWidgets('Localization verification in ja (CHECK 4)', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'ja'});
    final prefs = await SharedPreferences.getInstance();
    final settings = (await AppSettings.load(prefs)).copyWith(language: 'ja');

    final fixtureFile = File('test/fixtures/audio_tags/sample.mp3');
    final testMp3 = File('${tempDir.path}/lang_ja_test.mp3')
      ..writeAsBytesSync(fixtureFile.readAsBytesSync());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(matcher: fakeMatcher),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropTarget = tester.widget<DropTarget>(find.byType(DropTarget).first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(testMp3.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, 'オンライン検索'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'オンライン検索'));
    await tester.pumpAndSettle();
    expect(find.text('メタデータを検索'), findsOneWidget);
    expect(find.text('すべてのソース'), findsOneWidget);
    expect(find.text('適用'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '適用'));
    await tester.pumpAndSettle();
  });

  testWidgets('Localization verification in en (CHECK 4)', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'en'});
    final prefs = await SharedPreferences.getInstance();
    final settings = (await AppSettings.load(prefs)).copyWith(language: 'en');

    final fixtureFile = File('test/fixtures/audio_tags/sample.mp3');
    final testMp3 = File('${tempDir.path}/lang_en_test.mp3')
      ..writeAsBytesSync(fixtureFile.readAsBytesSync());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AudioTagEditorView(matcher: fakeMatcher),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropTarget = tester.widget<DropTarget>(find.byType(DropTarget).first);
    await tester.runAsync(() async {
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(testMp3.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, 'Match Online'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Match Online'));
    await tester.pumpAndSettle();
    expect(find.text('Search Metadata'), findsOneWidget);
    expect(find.text('All Sources'), findsOneWidget);
    expect(find.text('Apply Match'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply Match'));
    await tester.pumpAndSettle();
  });
}
