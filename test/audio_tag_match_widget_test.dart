import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/models/app_settings.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_match_dialog.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_tag_editor_view.dart';
import 'package:teigi/i18n/strings.dart';
import 'package:teigi/providers/settings_provider.dart';
import 'package:teigi/theme/teigi_theme.dart';

class _TestMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _TestMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      const {'en', 'ja', 'zh'}.contains(locale.languageCode);

  @override
  Future<MaterialLocalizations> load(Locale locale) async =>
      const DefaultMaterialLocalizations();

  @override
  bool shouldReload(_TestMaterialLocalizationsDelegate old) => false;
}

class _TestCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _TestCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      const {'en', 'ja', 'zh'}.contains(locale.languageCode);

  @override
  Future<CupertinoLocalizations> load(Locale locale) async =>
      const DefaultCupertinoLocalizations();

  @override
  bool shouldReload(_TestCupertinoLocalizationsDelegate old) => false;
}

class TestMockMatcher extends AudioTagMatcher {
  final List<AudioMatchCandidate> candidates;
  final bool shouldFail;

  TestMockMatcher({required this.candidates, this.shouldFail = false})
    : super(providers: const []);

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    if (shouldFail) throw Exception('Simulated network error');
    return candidates;
  }

  @override
  Future<Uint8List?> fetchCover(
    String coverUrl, {
    String? sourceProviderId,
  }) async {
    return File('test/fixtures/audio_tags/cover.png').readAsBytesSync();
  }
}

Future<Widget> _wrapWithApp(
  Widget child, {
  String language = 'en',
  ThemeMode themeMode = ThemeMode.dark,
}) async {
  SharedPreferences.setMockInitialValues({'language': language});
  final prefs = await SharedPreferences.getInstance();
  final settings = await AppSettings.load(prefs);

  return ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      settingsProvider.overrideWith((ref) => SettingsNotifier(settings, prefs)),
    ],
    child: MaterialApp(
      theme: TeigiTheme.light(),
      darkTheme: TeigiTheme.dark(),
      themeMode: themeMode,
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ja'), Locale('zh')],
      localizationsDelegates: const [
        _TestMaterialLocalizationsDelegate(),
        _TestCupertinoLocalizationsDelegate(),
        DefaultWidgetsLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final eligibleCandidate = AudioMatchCandidate(
    id: 'mb_open_goldberg',
    title: 'Open Goldberg Variations, BWV 988: Aria',
    artist: 'Kimiko Ishizaka',
    album: 'Open Goldberg Variations',
    year: '2012',
    trackNumber: '1',
    coverUrl: 'https://coverartarchive.org/release/76df3287/front-500.jpg',
    lyrics: '''
Silent night, holy night,
All is calm, all is bright.
Round yon virgin mother and child,
Holy infant so tender and mild,
Sleep in heavenly peace.
''',
    source: 'MusicBrainz',
    score: 0.96,
    confidence: MatchConfidence.high,
    metadataProvenance: const ContentProvenance.openMetadata(
      source: 'MusicBrainz',
      license: 'CC0 1.0 Universal',
      attribution: 'MetaBrainz CC0',
    ),
    coverPermission: const ContentProvenance.compatibleOpen(
      source: 'Cover Art Archive (Musopen)',
      license: 'CC0 1.0 Universal',
      attribution: 'Musopen CC0 Dedication',
      obligations: 'None (CC0 Public Domain Dedication).',
    ),
    lyricsPermission: const ContentProvenance.publicDomain(
      source: 'LRCLIB',
      attribution:
          'Words: Joseph Mohr (1818), Translation: John Freeman Young (1859); Public Domain.',
    ),
  );

  final proprietaryCandidate = AudioMatchCandidate(
    id: 'mb_commercial',
    title: 'Modern Pop Song',
    artist: 'Commercial Artist',
    album: 'Studio Album',
    year: '2023',
    trackNumber: '2',
    coverUrl: 'https://coverartarchive.org/release/commercial/front-500.jpg',
    lyrics: 'Modern copyrighted lyrics text...',
    source: 'MusicBrainz',
    score: 0.70,
    confidence: MatchConfidence.medium,
    metadataProvenance: const ContentProvenance.openMetadata(),
    coverPermission: const ContentProvenance.ineligible(
      source: 'Cover Art Archive',
      ineligibilityReason: 'Cover image copyright retained by label',
    ),
    lyricsPermission: const ContentProvenance.ineligible(
      source: 'LRCLIB',
      ineligibilityReason: 'Modern copyrighted lyrics lack embedding license',
    ),
  );

  group('AudioTagMatch Dialog & Responsive Workspace', () {
    testWidgets('opens search results surface from Audio Tag Editor tool', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final matcher = TestMockMatcher(
        candidates: [eligibleCandidate, proprietaryCandidate],
      );

      final editor = AudioTagEditorView(matcher: matcher);
      await tester.pumpWidget(await _wrapWithApp(editor, language: 'en'));
      await tester.pumpAndSettle();

      // Import fixture audio file
      final state = tester.state(find.byType(AudioTagEditorView)) as dynamic;
      await tester.runAsync(
        () => state.importPaths(['test/fixtures/audio_tags/sample.mp3']),
      );
      await tester.pumpAndSettle();

      // Find "Match Online" button and tap it
      final matchBtn = find.text('Match Online');
      expect(matchBtn, findsOneWidget);
      await tester.tap(matchBtn);
      await tester.pumpAndSettle();

      // Verify AudioMatchDialog opened
      expect(find.byType(AudioMatchDialog), findsOneWidget);
      expect(find.text('Online Tag Matcher'), findsOneWidget);
      expect(find.text('Modern Pop Song'), findsOneWidget);
      expect(
        find.text('Open Goldberg Variations, BWV 988: Aria'),
        findsWidgets,
      );

      await tester.tap(find.text('Modern Pop Song').first);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);

      await tester.tap(
        find.text('Open Goldberg Variations, BWV 988: Aria').first,
      );
      await tester.pumpAndSettle();
    });

    testWidgets(
      'inspects candidate, checks field toggles and applies to current track draft',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final matcher = TestMockMatcher(candidates: [eligibleCandidate]);

        final editor = AudioTagEditorView(matcher: matcher);
        await tester.pumpWidget(await _wrapWithApp(editor, language: 'en'));
        await tester.pumpAndSettle();

        final state = tester.state(find.byType(AudioTagEditorView)) as dynamic;
        await tester.runAsync(
          () => state.importPaths(['test/fixtures/audio_tags/sample.mp3']),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Match Online'));
        await tester.pumpAndSettle();

        // Verify candidate previews
        expect(find.text('Cover Preview'), findsOneWidget);
        expect(find.text('Lyrics Preview'), findsOneWidget);
        expect(find.text('Eligible for Embedding'), findsWidgets);

        // Verify draft notice banner
        expect(
          find.textContaining(
            'Draft Only: Changes apply to in-memory draft only',
          ),
          findsOneWidget,
        );

        // Confirm apply to draft
        final applyBtn = find.text('Apply to Draft');
        expect(applyBtn, findsOneWidget);
        await tester.tap(applyBtn);
        await tester.pumpAndSettle();

        // Dialog closed
        expect(find.byType(AudioMatchDialog), findsNothing);

        // Verify draft provenance badge appears in AudioTagEditorView
        expect(find.text('Matched Draft (Unsaved)'), findsOneWidget);
        expect(
          find.textContaining('CC0 Public Domain Dedication'),
          findsOneWidget,
        );

        // Verify draft coverBytes and lyrics are applied in memory!
        final editorState =
            tester.state(find.byType(AudioTagEditorView)) as dynamic;
        expect(editorState.selectedTrack?.metadata.coverBytes, isNotNull);
        expect(
          editorState.selectedTrack?.metadata.lyrics,
          contains('Silent night'),
        );
      },
    );

    testWidgets(
      'candidate cover art and lyrics checkboxes are enabled and applied to draft upon user confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final matcher = TestMockMatcher(candidates: [proprietaryCandidate]);

        final editor = AudioTagEditorView(matcher: matcher);
        await tester.pumpWidget(await _wrapWithApp(editor, language: 'en'));
        await tester.pumpAndSettle();

        final state = tester.state(find.byType(AudioTagEditorView)) as dynamic;
        await tester.runAsync(
          () => state.importPaths(['test/fixtures/audio_tags/sample.mp3']),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Match Online'));
        await tester.pumpAndSettle();

        // Checkboxes for cover art and lyrics are enabled without lock icons
        expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);

        // Confirm apply to draft
        await tester.tap(find.text('Apply to Draft'));
        await tester.pumpAndSettle();

        expect(find.byType(AudioMatchDialog), findsNothing);

        // Assert cover and lyrics are applied to draft (Acceptance Check 4)
        expect(state.selectedTrack?.metadata.coverBytes, isNotNull);
        expect(
          state.selectedTrack?.metadata.lyrics,
          equals(proprietaryCandidate.lyrics),
        );
      },
    );

    testWidgets('error state renders error card with retry button', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final failingMatcher = TestMockMatcher(candidates: [], shouldFail: true);

      final editor = AudioTagEditorView(matcher: failingMatcher);
      await tester.pumpWidget(await _wrapWithApp(editor, language: 'en'));
      await tester.pumpAndSettle();

      final state = tester.state(find.byType(AudioTagEditorView)) as dynamic;
      await tester.runAsync(
        () => state.importPaths(['test/fixtures/audio_tags/sample.mp3']),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Match Online'));
      await tester.pumpAndSettle();

      // Error message and retry button
      expect(
        find.text('Network request failed or timed out. Tap to retry.'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
    });

    testWidgets('responsive mobile layout (390x844) renders without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final matcher = TestMockMatcher(candidates: [eligibleCandidate]);

      final dialog = AudioMatchDialog(
        currentMetadata: const AudioMetadata(
          path: '/test.mp3',
          format: 'mp3',
          fileSize: 1000,
          title: 'Sample',
        ),
        fileName: 'sample.mp3',
        totalTracksCount: 1,
        matcher: matcher,
      );

      await tester.pumpWidget(await _wrapWithApp(dialog, language: 'en'));
      await tester.pumpAndSettle();

      // Verify segmented button for Candidates / Inspect on mobile
      expect(find.byType(SegmentedButton<int>), findsOneWidget);
      expect(find.textContaining('Candidates'), findsOneWidget);
      expect(find.text('Inspect & Select'), findsOneWidget);

      // Zero RenderFlex overflows
      final layoutException = tester.takeException();
      expect(layoutException, isNull);
    });

    testWidgets(
      'renders cleanly in Japanese (ja) and Simplified Chinese (zh)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final matcher = TestMockMatcher(candidates: [eligibleCandidate]);

        // 1. Japanese (ja)
        final dialogJa = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );
        await tester.pumpWidget(await _wrapWithApp(dialogJa, language: 'ja'));
        await tester.pumpAndSettle();

        final jaContext = tester.element(find.byType(AudioMatchDialog));
        expect(Localizations.localeOf(jaContext).languageCode, 'ja');
        expect(L10n.resolveLanguage('ja'), 'ja');
        expect(L10n('ja').matchOnlineTitle, 'オンラインタグ照合');
        expect(L10n('ja').candidateListTitle, '候補一覧');
        expect(find.text('オンラインタグ照合'), findsOneWidget);
        expect(find.text('ドラフトに適用'), findsOneWidget);
        expect(find.text('キャンセル'), findsOneWidget);

        // 2. Simplified Chinese (zh)
        final dialogZh = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );
        await tester.pumpWidget(await _wrapWithApp(dialogZh, language: 'zh'));
        await tester.pumpAndSettle();

        final zhContext = tester.element(find.byType(AudioMatchDialog));
        expect(Localizations.localeOf(zhContext).languageCode, 'zh');
        expect(L10n.resolveLanguage('zh'), 'zh');
        expect(L10n('zh').matchOnlineTitle, '在线标签匹配');
        expect(L10n('zh').candidateListTitle, '候选结果');
        expect(find.text('在线标签匹配'), findsOneWidget);
        expect(find.text('应用到草稿'), findsOneWidget);
        expect(find.text('取消'), findsOneWidget);
      },
    );

    testWidgets('source evidence confirms zero disk writes to audio files', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final tempDir = Directory.systemTemp.createTempSync(
        'audio_match_disk_guard_',
      );
      final originalFixture = File('test/fixtures/audio_tags/sample.mp3');
      final testAudioFile = File('${tempDir.path}/sample.mp3');
      testAudioFile.writeAsBytesSync(originalFixture.readAsBytesSync());

      final bytesBefore = testAudioFile.readAsBytesSync();
      final modifiedBefore = testAudioFile.lastModifiedSync();

      final matcher = TestMockMatcher(candidates: [eligibleCandidate]);

      final editor = AudioTagEditorView(matcher: matcher);
      await tester.pumpWidget(await _wrapWithApp(editor, language: 'en'));
      await tester.pumpAndSettle();

      final state = tester.state(find.byType(AudioTagEditorView)) as dynamic;
      await tester.runAsync(() => state.importPaths([testAudioFile.path]));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Match Online'));
      await tester.pumpAndSettle();

      // Apply match to draft
      await tester.tap(find.text('Apply to Draft'));
      await tester.pumpAndSettle();

      // Assert physical file on disk is 100% byte-for-byte unchanged!
      final bytesAfter = testAudioFile.readAsBytesSync();
      final modifiedAfter = testAudioFile.lastModifiedSync();

      expect(
        bytesAfter,
        equals(bytesBefore),
        reason:
            'Physical audio file bytes must not be altered during T3 matching',
      );
      expect(
        modifiedAfter,
        equals(modifiedBefore),
        reason:
            'File timestamp must remain identical, proving zero disk writes',
      );

      tempDir.deleteSync(recursive: true);
    });
  });
}
