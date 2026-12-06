import 'dart:io';
import 'dart:typed_data';
import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/lyrics_conversion.dart';
import 'package:teigi/core/models/app_settings.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_match_dialog.dart';
import 'package:teigi/shared/widgets/morphing_loading_indicator.dart';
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

class _PendingMatcher extends TestMockMatcher {
  final Future<List<AudioMatchCandidate>> result;

  _PendingMatcher(this.result) : super(candidates: const []);

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) => result;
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
    testWidgets(
      'mouse drag and resolved wheel input reach and select the final source chip',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);

        final sources = List.generate(14, (i) => 'Source ${i + 1}');
        final matcher = TestMockMatcher(
          candidates: sources
              .map(
                (source) => AudioMatchCandidate(
                  id: source,
                  title: 'Track $source',
                  source: source,
                  metadataProvenance: const ContentProvenance.openMetadata(),
                  coverPermission: const ContentProvenance.openMetadata(),
                  lyricsPermission: const ContentProvenance.openMetadata(),
                ),
              )
              .toList(),
        );
        final dialog = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );
        await tester.pumpWidget(
          await _wrapWithApp(
            SingleChildScrollView(child: SizedBox(height: 1000, child: dialog)),
            language: 'en',
          ),
        );
        await tester.pumpAndSettle();

        final strip = find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        );
        final stripRect = tester.getRect(strip);
        final stripScrollable = find
            .descendant(of: strip, matching: find.byType(Scrollable))
            .first;
        final stripState = tester.state<ScrollableState>(stripScrollable);
        final list = find.byType(ListView).first;
        final listScrollable = find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first;
        final listPixels = tester
            .state<ScrollableState>(listScrollable)
            .position
            .pixels;
        final ancestorScrollable = find
            .ancestor(of: strip, matching: find.byType(Scrollable))
            .first;
        final ancestorState = tester.state<ScrollableState>(ancestorScrollable);
        final ancestorPixels = ancestorState.position.pixels;

        await tester.drag(
          strip,
          const Offset(-140, 0),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(stripState.position.pixels, greaterThan(0));
        final afterTouchPan = stripState.position.pixels;

        await tester.drag(
          strip,
          const Offset(-180, 0),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(stripState.position.pixels, greaterThan(afterTouchPan));
        final afterDrag = stripState.position.pixels;
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: stripRect.center,
            scrollDelta: const Offset(160, 0),
            device: 1,
          ),
        );
        await tester.pumpAndSettle();
        expect(stripState.position.pixels, greaterThan(afterDrag));

        for (var i = 0; i < 12; i++) {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: stripRect.center,
              scrollDelta: const Offset(0, 220),
              device: 1,
            ),
          );
          await tester.pump(const Duration(milliseconds: 8));
        }
        await tester.pumpAndSettle();
        expect(stripState.position.pixels, stripState.position.maxScrollExtent);
        expect(ancestorState.position.pixels, ancestorPixels);
        expect(
          tester.state<ScrollableState>(listScrollable).position.pixels,
          listPixels,
        );

        final lastChip = find.byKey(const ValueKey('filter_chip_Source 14'));
        expect(
          tester.getRect(lastChip).right,
          lessThanOrEqualTo(stripRect.right),
        );
        await tester.tap(lastChip);
        await tester.pumpAndSettle();
        expect(tester.widget<FilterChip>(lastChip).selected, isTrue);
        expect(
          tester
              .widget<FilterChip>(find.byKey(const ValueKey('filter_chip_all')))
              .selected,
          isFalse,
        );
        expect(ancestorState.position.pixels, ancestorPixels);
        expect(
          tester.state<ScrollableState>(listScrollable).position.pixels,
          listPixels,
        );
      },
    );

    testWidgets(
      'mounted search indicator paints repeating spring contours and stops on success',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);

        final pending = Completer<List<AudioMatchCandidate>>();
        await tester.pumpWidget(
          await _wrapWithApp(
            AudioMatchDialog(
              currentMetadata: const AudioMetadata(
                path: '/test.mp3',
                format: 'mp3',
                fileSize: 1000,
                title: 'Sample',
              ),
              fileName: 'sample.mp3',
              matcher: _PendingMatcher(pending.future),
            ),
            language: 'en',
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('Searching...'), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) => widget is MorphingLoadingIndicator && widget.size == 28,
          ),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);

        final indicator = find.byWidgetPredicate(
          (widget) => widget is MorphingLoadingIndicator && widget.size == 28,
        );
        final bounds = tester.getRect(indicator);
        final frames = <({int shape, double progress, String path})>[];
        MorphingLoadingIndicator.debugOnPaintedFrame = (frame) {
          if (frame.size != 28) return;
          final path = frame.path;
          final metric = path.computeMetrics().single;
          frames.add((
            shape: frame.shapeIndex,
            progress: frame.progress,
            path: List.generate(16, (i) {
              final point = metric
                  .getTangentForOffset(metric.length * i / 16)!
                  .position;
              return '${point.dx.toStringAsFixed(2)},${point.dy.toStringAsFixed(2)}';
            }).join('|'),
          ));
        };
        addTearDown(() => MorphingLoadingIndicator.debugOnPaintedFrame = null);
        for (var i = 0; i < 900; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(tester.getRect(indicator), bounds);
        expect(frames.length, greaterThan(30));
        expect(
          frames.map((frame) => frame.path).toSet().length,
          greaterThan(12),
        );
        expect(bounds.size, const Size(28, 28));
        final midpoints = frames
            .where((frame) => frame.progress >= .4 && frame.progress <= .6)
            .toList();
        final midpointOrder = midpoints.map((frame) => frame.shape).toList();
        var expectedStage = 0;
        for (final stage in midpointOrder) {
          if (expectedStage < 4 && stage == expectedStage) {
            expectedStage++;
          } else if (expectedStage == 4 && stage == 0) {
            expectedStage++;
            break;
          }
        }
        expect(
          expectedStage,
          5,
          reason: 'Expected 0,1,2,3,0 spring midpoint order',
        );
        for (var stage = 0; stage < 4; stage++) {
          final stageFrames = frames
              .where(
                (frame) =>
                    frame.shape == stage &&
                    frame.progress >= .25 &&
                    frame.progress <= .75,
              )
              .toList();
          expect(stageFrames.length, greaterThan(4));
          expect(
            stageFrames.map((frame) => frame.path).toSet().length,
            greaterThan(2),
            reason: 'Stage $stage must paint changing intermediate contours',
          );
          expect(
            midpoints.where((frame) => frame.shape == stage).length,
            greaterThanOrEqualTo(2),
            reason: 'Stage $stage must repeat in a later cycle',
          );
        }
        expect(
          midpoints.map((frame) => frame.path).toSet().length,
          greaterThanOrEqualTo(4),
          reason: 'Expected four distinguishable painted midpoint contours',
        );
        expect(tester.takeException(), isNull);

        pending.complete(const []);
        await tester.pumpAndSettle();
        expect(find.byType(MorphingLoadingIndicator), findsNothing);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'search status is concise in all locales and failure stops motion',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        var paintedFrames = 0;
        MorphingLoadingIndicator.debugOnPaintedFrame = (_) => paintedFrames++;
        addTearDown(() => MorphingLoadingIndicator.debugOnPaintedFrame = null);

        for (final localizedStatus in const {
          'en': 'Searching...',
          'ja': '検索中...',
          'zh': '正在搜索...',
        }.entries) {
          final pending = Completer<List<AudioMatchCandidate>>();
          await tester.pumpWidget(
            await _wrapWithApp(
              AudioMatchDialog(
                key: ValueKey('search-status-${localizedStatus.key}'),
                currentMetadata: const AudioMetadata(
                  path: '/test.mp3',
                  format: 'mp3',
                  fileSize: 1000,
                  title: 'Sample',
                ),
                fileName: 'sample.mp3',
                matcher: _PendingMatcher(pending.future),
              ),
              language: localizedStatus.key,
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(find.text(localizedStatus.value), findsOneWidget);
          expect(find.byType(MorphingLoadingIndicator), findsNWidgets(2));
          final framesAtCompletion = paintedFrames;
          pending.complete(const []);
          await tester.pumpAndSettle();
          expect(find.byType(MorphingLoadingIndicator), findsNothing);
          await tester.pump(const Duration(seconds: 1));
          expect(paintedFrames, framesAtCompletion);
        }

        final failed = Completer<List<AudioMatchCandidate>>();
        await tester.pumpWidget(
          await _wrapWithApp(
            AudioMatchDialog(
              key: const ValueKey('search-status-failure'),
              currentMetadata: const AudioMetadata(
                path: '/test.mp3',
                format: 'mp3',
                fileSize: 1000,
                title: 'Sample',
              ),
              fileName: 'sample.mp3',
              matcher: _PendingMatcher(failed.future),
            ),
            language: 'en',
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('Searching...'), findsOneWidget);
        expect(find.byType(MorphingLoadingIndicator), findsNWidgets(2));
        final framesAtFailure = paintedFrames;
        failed.completeError(Exception('search failed'));
        await tester.pumpAndSettle();
        expect(find.byType(MorphingLoadingIndicator), findsNothing);
        await tester.pump(const Duration(seconds: 1));
        expect(paintedFrames, framesAtFailure);
        expect(tester.takeException(), isNull);
      },
    );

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
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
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
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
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

    testWidgets(
      'source chips reflect returned sources using pure-text FilterChip with no Image/Icon/logo in subtree',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final qqCandidate = AudioMatchCandidate(
          id: 'qq_1',
          title: 'QQ Track Song',
          artist: 'QQ Artist',
          album: 'QQ Album',
          year: '2021',
          trackNumber: '1',
          coverUrl: 'https://example.com/qq.jpg',
          lyrics: 'QQ lyrics',
          source: 'QQ Music',
          score: 0.95,
          confidence: MatchConfidence.high,
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );

        final kuwoCandidate = AudioMatchCandidate(
          id: 'kuwo_1',
          title: 'Kuwo Melody Song',
          artist: 'Kuwo Artist',
          album: 'Kuwo Album',
          year: '2020',
          trackNumber: '2',
          coverUrl: 'https://example.com/kuwo.jpg',
          lyrics: 'Kuwo lyrics',
          source: 'Kuwo Music',
          score: 0.88,
          confidence: MatchConfidence.medium,
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );

        final neteaseCandidate = AudioMatchCandidate(
          id: 'netease_1',
          title: 'NetEase Harmony Song',
          artist: 'NetEase Artist',
          album: 'NetEase Album',
          year: '2019',
          trackNumber: '3',
          coverUrl: 'https://example.com/netease.jpg',
          lyrics: 'NetEase lyrics',
          source: 'NetEase Cloud Music',
          score: 0.82,
          confidence: MatchConfidence.medium,
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );

        final lrclibCandidate = AudioMatchCandidate(
          id: 'lrclib_1',
          title: 'LRCLIB Acoustic Song',
          artist: 'LRCLIB Artist',
          album: 'LRCLIB Album',
          year: '2018',
          trackNumber: '4',
          coverUrl: 'https://example.com/lrclib.jpg',
          lyrics: 'LRCLIB lyrics',
          source: 'LRCLIB',
          score: 0.75,
          confidence: MatchConfidence.low,
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );

        final matcher = TestMockMatcher(
          candidates: [
            qqCandidate,
            kuwoCandidate,
            neteaseCandidate,
            lrclibCandidate,
          ],
        );

        final dialog = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );

        await tester.pumpWidget(await _wrapWithApp(dialog, language: 'en'));
        await tester.pumpAndSettle();

        final filterChips = find.byType(FilterChip);
        expect(filterChips, findsNWidgets(5));

        expect(find.text('Apple Music'), findsNothing);
        expect(find.text('MusicBrainz'), findsNothing);

        final expectedLabels = [
          'All',
          'QQ Music',
          'Kuwo Music',
          'NetEase Cloud Music',
          'LRCLIB',
        ];
        for (final label in expectedLabels) {
          final chip = find.ancestor(
            of: find.text(label),
            matching: find.byType(FilterChip),
          );
          expect(chip, findsOneWidget);

          expect(
            find.descendant(of: chip, matching: find.byType(Icon)),
            findsNothing,
          );
          expect(
            find.descendant(of: chip, matching: find.byType(Image)),
            findsNothing,
          );
          expect(
            find.descendant(of: chip, matching: find.byType(IconButton)),
            findsNothing,
          );
        }
      },
    );

    testWidgets(
      'filters candidate list immediately for at least three sources and All restores all',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final qq1 = AudioMatchCandidate(
          id: 'qq_1',
          title: 'QQ Track Alpha',
          artist: 'QQ Artist',
          album: 'QQ Album',
          year: '2021',
          source: 'QQ Music',
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );
        final kuwo = AudioMatchCandidate(
          id: 'kuwo_1',
          title: 'Kuwo Melody Song',
          artist: 'Kuwo Artist',
          album: 'Kuwo Album',
          year: '2020',
          source: 'Kuwo Music',
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );
        final netease = AudioMatchCandidate(
          id: 'netease_1',
          title: 'NetEase Harmony Song',
          artist: 'NetEase Artist',
          album: 'NetEase Album',
          year: '2019',
          source: 'NetEase Cloud Music',
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );

        final matcher = TestMockMatcher(candidates: [qq1, kuwo, netease]);

        final dialog = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );

        await tester.pumpWidget(await _wrapWithApp(dialog, language: 'en'));
        await tester.pumpAndSettle();

        Finder inList(String text) => find.descendant(
          of: find.byType(ListView),
          matching: find.text(text),
        );

        expect(inList('QQ Track Alpha'), findsOneWidget);
        expect(inList('Kuwo Melody Song'), findsOneWidget);
        expect(inList('NetEase Harmony Song'), findsOneWidget);

        // Source 1: QQ Music
        await tester.tap(find.byKey(const ValueKey('filter_chip_QQ Music')));
        await tester.pumpAndSettle();

        expect(inList('QQ Track Alpha'), findsOneWidget);
        expect(inList('Kuwo Melody Song'), findsNothing);
        expect(inList('NetEase Harmony Song'), findsNothing);

        // Source 2: Kuwo Music
        await tester.tap(find.byKey(const ValueKey('filter_chip_Kuwo Music')));
        await tester.pumpAndSettle();

        expect(inList('QQ Track Alpha'), findsNothing);
        expect(inList('Kuwo Melody Song'), findsOneWidget);
        expect(inList('NetEase Harmony Song'), findsNothing);

        // Source 3: NetEase Cloud Music
        final neteaseChip = find.byKey(
          const ValueKey('filter_chip_NetEase Cloud Music'),
        );
        await tester.ensureVisible(neteaseChip);
        await tester.tap(neteaseChip);
        await tester.pumpAndSettle();

        expect(inList('QQ Track Alpha'), findsNothing);
        expect(inList('Kuwo Melody Song'), findsNothing);
        expect(inList('NetEase Harmony Song'), findsOneWidget);

        // All restores
        final allChip = find.byKey(const ValueKey('filter_chip_all'));
        await tester.ensureVisible(allChip);
        await tester.tap(allChip);
        await tester.pumpAndSettle();

        expect(inList('QQ Track Alpha'), findsOneWidget);
        expect(inList('Kuwo Melody Song'), findsOneWidget);
        expect(inList('NetEase Harmony Song'), findsOneWidget);

        // Deselecting active chip also restores all
        final kuwoChip = find.byKey(const ValueKey('filter_chip_Kuwo Music'));
        await tester.ensureVisible(kuwoChip);
        await tester.tap(kuwoChip);
        await tester.pumpAndSettle();
        expect(inList('Kuwo Melody Song'), findsOneWidget);
        expect(inList('QQ Track Alpha'), findsNothing);

        await tester.ensureVisible(kuwoChip);
        await tester.tap(kuwoChip);
        await tester.pumpAndSettle();
        expect(inList('QQ Track Alpha'), findsOneWidget);
        expect(inList('Kuwo Melody Song'), findsOneWidget);
      },
    );

    testWidgets(
      'preserves candidate selection, field toggles, and apply behavior when filtering',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final qq = AudioMatchCandidate(
          id: 'qq_1',
          title: 'QQ Track Alpha',
          artist: 'QQ Artist',
          album: 'QQ Album',
          year: '2021',
          source: 'QQ Music',
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );
        final kuwo = AudioMatchCandidate(
          id: 'kuwo_1',
          title: 'Kuwo Melody Song',
          artist: 'Kuwo Artist',
          album: 'Kuwo Album',
          year: '2020',
          source: 'Kuwo Music',
          metadataProvenance: const ContentProvenance.openMetadata(),
          coverPermission: const ContentProvenance.openMetadata(),
          lyricsPermission: const ContentProvenance.openMetadata(),
        );

        final matcher = TestMockMatcher(candidates: [qq, kuwo]);

        AudioMatchResult? result;
        final dialog = Builder(
          builder: (ctx) => FilledButton(
            onPressed: () async {
              result = await AudioMatchDialog.show(
                ctx,
                currentMetadata: const AudioMetadata(
                  path: '/test.mp3',
                  format: 'mp3',
                  fileSize: 1000,
                  title: 'Sample',
                ),
                fileName: 'sample.mp3',
                matcher: matcher,
              );
            },
            child: const Text('Open'),
          ),
        );

        await tester.pumpWidget(await _wrapWithApp(dialog, language: 'en'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.text('Kuwo Melody Song'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Deselect All'));
        await tester.tap(find.text('Deselect All'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('filter_chip_Kuwo Music')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('filter_chip_all')));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Apply to Draft'));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.candidate.id, equals('kuwo_1'));
        expect(result!.selection.applyTitle, isFalse);
        expect(result!.selection.applyArtist, isFalse);
      },
    );

    testWidgets(
      'horizontally scrollable row renders without overflow on desktop and 390x844 mobile',
      (tester) async {
        final sources = [
          'QQ Music',
          'Kuwo Music',
          'NetEase Cloud Music',
          'LRCLIB',
          'MusicBrainz',
          'Apple Music',
        ];
        final candidates = sources
            .map(
              (s) => AudioMatchCandidate(
                id: 'c_$s',
                title: 'Song from $s',
                source: s,
                metadataProvenance: const ContentProvenance.openMetadata(),
                coverPermission: const ContentProvenance.openMetadata(),
                lyricsPermission: const ContentProvenance.openMetadata(),
              ),
            )
            .toList();

        final matcher = TestMockMatcher(candidates: candidates);

        // 1. Desktop layout (1280x800)
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final dialogDesktop = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );

        await tester.pumpWidget(
          await _wrapWithApp(dialogDesktop, language: 'en'),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final horizontalScrollFinder = find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        );
        expect(horizontalScrollFinder, findsOneWidget);
        await tester.drag(horizontalScrollFinder, const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 2. Mobile layout (390x844)
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        final dialogMobile = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );

        await tester.pumpWidget(
          await _wrapWithApp(dialogMobile, language: 'en'),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final mobileScrollFinder = find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        );
        expect(mobileScrollFinder, findsOneWidget);
        await tester.drag(mobileScrollFinder, const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'localized labels render on All chip in English, Japanese, and Simplified Chinese',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final matcher = TestMockMatcher(
          candidates: [
            AudioMatchCandidate(
              id: 'c1',
              title: 'Track',
              source: 'MusicBrainz',
              metadataProvenance: const ContentProvenance.openMetadata(),
              coverPermission: const ContentProvenance.openMetadata(),
              lyricsPermission: const ContentProvenance.openMetadata(),
            ),
          ],
        );

        // English
        final dialogEn = AudioMatchDialog(
          currentMetadata: const AudioMetadata(
            path: '/test.mp3',
            format: 'mp3',
            fileSize: 1000,
            title: 'Sample',
          ),
          fileName: 'sample.mp3',
          matcher: matcher,
        );
        await tester.pumpWidget(await _wrapWithApp(dialogEn, language: 'en'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('filter_chip_all')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('filter_chip_all')),
            matching: find.text('All'),
          ),
          findsOneWidget,
        );

        // Japanese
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
        expect(find.byKey(const ValueKey('filter_chip_all')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('filter_chip_all')),
            matching: find.text('すべて'),
          ),
          findsOneWidget,
        );

        // Simplified Chinese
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
        expect(find.byKey(const ValueKey('filter_chip_all')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('filter_chip_all')),
            matching: find.text('全部'),
          ),
          findsOneWidget,
        );
      },
    );
  });

  testWidgets('script preview is applied to the selected draft candidate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final candidate = AudioMatchCandidate(
      id: 'lyrics-script',
      title: 'Sample',
      lyrics: '[00:01.00]头发',
      wordLyrics: '[00:01.00]<00:01.00>头发',
      ttmlLyrics:
          '<tt xmlns="urn:ttml"><body><p begin="00:01.000">头发 <span begin="00:01.500" end="00:02.000">发展</span></p></body></tt>',
      translatedLyrics: '[00:01.00]头发',
      source: 'LRCLIB',
      metadataProvenance: const ContentProvenance.openMetadata(),
      coverPermission: const ContentProvenance.openMetadata(),
      lyricsPermission: const ContentProvenance.openMetadata(),
    );
    final matcher = TestMockMatcher(candidates: [candidate]);
    AudioMatchResult? result;

    await tester.pumpWidget(
      await _wrapWithApp(
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async {
                result = await showDialog<AudioMatchResult>(
                  context: context,
                  builder: (_) => AudioMatchDialog(
                    currentMetadata: const AudioMetadata(
                      path: '/test.mp3',
                      format: 'mp3',
                      fileSize: 1000,
                      title: 'Sample',
                    ),
                    fileName: 'sample.mp3',
                    matcher: matcher,
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    Future<void> waitForPreview(Finder expected, {bool absent = false}) async {
      const timeout = Duration(seconds: 5);
      const interval = Duration(milliseconds: 50);
      var elapsed = Duration.zero;
      bool ready() => expected.evaluate().isEmpty == absent;
      while (!ready() && elapsed < timeout) {
        await tester.runAsync(() => Future<void>.delayed(interval));
        await tester.pump();
        elapsed += interval;
      }
      expect(ready(), isTrue, reason: 'Preview was not ready within $timeout');
    }

    final formatControl = find.byType(DropdownButtonFormField<LyricsFormat>);
    await tester.ensureVisible(formatControl);
    await tester.tap(formatControl);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Word by word').last);
    await tester.pumpAndSettle();
    await waitForPreview(find.textContaining('<00:01.00>头发'));

    await tester.tap(formatControl);
    await tester.pumpAndSettle();
    await tester.tap(find.text('TTML').last);
    await tester.pumpAndSettle();
    await waitForPreview(
      find.textContaining('begin="00:01.500" end="00:02.000"'),
    );

    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();
    await waitForPreview(
      find.textContaining('<br/><span data-teigi-bilingual="true">'),
    );

    final layoutControl = find.byType(DropdownButtonFormField<BilingualLayout>);
    await tester.ensureVisible(layoutControl);
    await tester.tap(layoutControl);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Merged on one line').last);
    await tester.pumpAndSettle();
    await waitForPreview(
      find.textContaining(' data-teigi-bilingual="true">头发</span>'),
    );
    await waitForPreview(find.textContaining('<br/>'), absent: true);
    expect(
      find.textContaining(' data-teigi-bilingual="true">头发</span>'),
      findsOneWidget,
    );

    final scriptControl = find.byType(DropdownButtonFormField<ChineseScript>);
    await tester.ensureVisible(scriptControl);
    await tester.tap(scriptControl);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Traditional Chinese').last);
    await tester.pumpAndSettle();
    await waitForPreview(find.textContaining('\u982d\u9aee'));
    final visibleText = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .whereType<String>()
        .join(' | ');
    expect(
      find.textContaining('\u982d\u9aee'),
      findsOneWidget,
      reason: visibleText,
    );
    final preview = tester.widget<Text>(find.textContaining('<tt xmlns='));
    final previewLyrics = preview.data!;
    await tester.tap(find.text('Apply to Draft'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.candidate.id, 'lyrics-script');
    expect(result!.candidate.lyrics, previewLyrics);
    final appliedDraft = result!.selection.applyTo(
      const AudioMetadata(
        path: '/test.mp3',
        format: 'mp3',
        fileSize: 1000,
        title: 'Sample',
      ),
      result!.candidate,
    );
    expect(appliedDraft.lyrics, previewLyrics);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mounted TTML selection falls back to line lyrics when malformed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final candidate = AudioMatchCandidate(
      id: 'malformed-ttml',
      title: 'Fallback sample',
      lyrics: '[00:02.00]line fallback',
      ttmlLyrics: '<tt><body><p begin="00:01.000">broken</body></tt>',
      source: 'Fixture',
      metadataProvenance: const ContentProvenance.openMetadata(),
      coverPermission: const ContentProvenance.openMetadata(),
      lyricsPermission: const ContentProvenance.openMetadata(),
    );
    final matcher = TestMockMatcher(candidates: [candidate]);
    await tester.pumpWidget(
      await _wrapWithApp(
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AudioMatchDialog(
                  currentMetadata: const AudioMetadata(
                    path: '/test.mp3',
                    format: 'mp3',
                    fileSize: 1000,
                    title: 'Sample',
                  ),
                  fileName: 'sample.mp3',
                  matcher: matcher,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final formatControl = find.byType(DropdownButtonFormField<LyricsFormat>);
    await tester.ensureVisible(formatControl);
    await tester.tap(formatControl);
    await tester.pumpAndSettle();
    await tester.tap(find.text('TTML').last);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    expect(find.text('[00:02.00]line fallback'), findsOneWidget);
    expect(find.textContaining('<tt>'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
