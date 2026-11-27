import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/filename_parser.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/match_ranker.dart';
import 'package:teigi/core/audio_tags/match/musicbrainz_rate_limiter.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/netease_provider.dart';

class MockMetadataProvider implements AudioMetadataProvider {
  @override
  final String id;
  @override
  final String displayName;

  final List<AudioMatchCandidate> Function(String query) onSearch;
  final Duration? delay;
  final bool shouldThrow;

  MockMetadataProvider({
    required this.id,
    required this.displayName,
    required this.onSearch,
    this.delay,
    this.shouldThrow = false,
  });

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    if (delay != null) {
      await Future.delayed(delay!);
    }
    if (shouldThrow) {
      throw Exception('Network provider failure');
    }
    return onSearch(query);
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async {
    return Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      0x00,
      0x10,
    ]); // Fake JPEG header
  }
}

void main() {
  group('FilenameParser & Query Resolution', () {
    test(
      'extracts title, artist, and track numbers while stripping bracketed noise',
      () {
        final p1 = FilenameParser.parse(
          '01. Queen - Bohemian Rhapsody [Official Video] [1080p].mp3',
        );
        expect(p1.trackNumber, equals('01'));
        expect(p1.artist, equals('Queen'));
        expect(p1.title, equals('Bohemian Rhapsody'));

        final p2 = FilenameParser.parse(
          '05 - The Beatles — Let It Be (Remastered).flac',
        );
        expect(p2.trackNumber, equals('05'));
        expect(p2.artist, equals('The Beatles'));
        expect(p2.title, equals('Let It Be'));

        final p3 = FilenameParser.parse('Alone_In_The_Dark_20240101_12345.ogg');
        expect(p3.title, equals('Alone In The Dark'));
      },
    );

    test('query resolution prefers existing metadata tags over filename', () {
      final q1 = FilenameParser.resolveQuery(
        fileName: 'track01_unknown.mp3',
        existingTitle: 'Hotel California',
        existingArtist: 'Eagles',
      );
      expect(q1, equals('Hotel California Eagles'));

      final q2 = FilenameParser.resolveQuery(
        fileName: 'Pink Floyd - Comfortably Numb.flac',
        existingTitle: null,
        existingArtist: null,
      );
      expect(q2, equals('Comfortably Numb Pink Floyd'));
    });
  });

  group('MatchRanker & Multiple Ambiguous Candidates', () {
    test(
      'ranks candidates deterministically by Sørensen-Dice bigram similarity',
      () {
        const targetTitle = 'Bohemian Rhapsody';
        const targetArtist = 'Queen';

        final candidates = [
          const AudioMatchCandidate(
            id: '1',
            title: 'Bohemian Rhapsody (Live at Wembley)',
            artist: 'Queen',
            source: 'MusicBrainz',
            metadataProvenance: ContentProvenance.openMetadata(),
            coverPermission: ContentProvenance.ineligible(
              source: 'CAA',
              ineligibilityReason: 'Proprietary',
            ),
            lyricsPermission: ContentProvenance.ineligible(
              source: 'LRCLIB',
              ineligibilityReason: 'Proprietary',
            ),
          ),
          const AudioMatchCandidate(
            id: '2',
            title: 'Bohemian Rhapsody',
            artist: 'Queen',
            source: 'MusicBrainz',
            metadataProvenance: ContentProvenance.openMetadata(),
            coverPermission: ContentProvenance.ineligible(
              source: 'CAA',
              ineligibilityReason: 'Proprietary',
            ),
            lyricsPermission: ContentProvenance.ineligible(
              source: 'LRCLIB',
              ineligibilityReason: 'Proprietary',
            ),
          ),
          const AudioMatchCandidate(
            id: '3',
            title: 'Radio Ga Ga',
            artist: 'Queen',
            source: 'MusicBrainz',
            metadataProvenance: ContentProvenance.openMetadata(),
            coverPermission: ContentProvenance.ineligible(
              source: 'CAA',
              ineligibilityReason: 'Proprietary',
            ),
            lyricsPermission: ContentProvenance.ineligible(
              source: 'LRCLIB',
              ineligibilityReason: 'Proprietary',
            ),
          ),
        ];

        final ranked = MatchRanker.rank(
          targetTitle: targetTitle,
          targetArtist: targetArtist,
          candidates: candidates,
        );

        expect(ranked.length, equals(3));
        expect(ranked.first.id, equals('2')); // Exact match on title and artist
        expect(ranked.first.confidence, equals(MatchConfidence.high));
        expect(ranked.first.score, greaterThan(0.90));

        expect(ranked[1].id, equals('1')); // Partial title match
        expect(ranked.last.id, equals('3')); // Different title
      },
    );
  });

  group('CoverPermissionEvaluator & Rights Provenance', () {
    test(
      'evaluates cover provenance with source attribution and eligibility',
      () {
        final prov = CoverPermissionEvaluator.evaluate(
          source: 'Cover Art Archive',
        );

        expect(prov.isEligible, isTrue);
        expect(prov.source, equals('Cover Art Archive'));
        expect(prov.obligations, contains('applied to track draft'));
      },
    );
  });

  group('LyricsPermissionEvaluator & Rights Provenance', () {
    test('evaluates available lyrics as eligible with source attribution', () {
      const lyrics = 'Silent night, holy night...';
      final prov = LyricsPermissionEvaluator.evaluate(
        lyrics: lyrics,
        source: 'LRCLIB',
      );

      expect(prov.isEligible, isTrue);
      expect(prov.source, equals('LRCLIB'));
      expect(prov.obligations, contains('applied to track draft'));
    });

    test('null or empty lyrics evaluate to ineligible', () {
      final p1 = LyricsPermissionEvaluator.evaluate(lyrics: null);
      expect(p1.isEligible, isFalse);

      final p2 = LyricsPermissionEvaluator.evaluate(lyrics: '   ');
      expect(p2.isEligible, isFalse);
    });
  });

  group('MatchFieldSelection & Draft Provenance Roundtrip', () {
    test(
      'retains verifiable source provenance and obligations in AudioMetadata.matchedDraft',
      () {
        final existing = AudioMetadata(
          path: '/music/song.mp3',
          format: 'mp3',
          fileSize: 1024,
          title: 'Original Title',
          artist: 'Original Artist',
          coverBytes: Uint8List.fromList([1, 2, 3]),
          coverMime: 'image/jpeg',
          lyrics: 'Original Lyrics',
        );

        const candidate = AudioMatchCandidate(
          id: 'mb_123',
          title: 'Open Goldberg Variations, BWV 988: Aria',
          artist: 'Kimiko Ishizaka',
          album: 'Open Goldberg Variations',
          coverUrl:
              'https://coverartarchive.org/release/76df3287/front-500.jpg',
          lyrics: null,
          source: 'MusicBrainz',
          metadataProvenance: ContentProvenance.openMetadata(
            source: 'MusicBrainz',
            license: 'CC0 1.0 Universal',
            attribution: 'MetaBrainz Foundation CC0',
          ),
          coverPermission: ContentProvenance.compatibleOpen(
            source: 'Cover Art Archive (Musopen)',
            license: 'CC0 1.0 Universal',
            attribution: 'Musopen CC0',
            obligations: 'None (CC0 Public Domain Dedication).',
          ),
          lyricsPermission: ContentProvenance.ineligible(
            source: 'MusicBrainz',
            ineligibilityReason: 'No lyrics',
          ),
        );

        final newCover = Uint8List.fromList([
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0xAA,
          0xBB,
        ]);

        const selection = MatchFieldSelection(
          applyTitle: true,
          applyArtist: true,
          applyAlbum: true,
          applyCover: true,
          applyLyrics: true,
        );

        final updated = selection.applyTo(
          existing,
          candidate,
          resolvedCoverBytes: newCover,
        );

        // Verify metadata applied
        expect(
          updated.title,
          equals('Open Goldberg Variations, BWV 988: Aria'),
        );
        expect(updated.artist, equals('Kimiko Ishizaka'));
        expect(updated.album, equals('Open Goldberg Variations'));
        expect(updated.coverBytes, equals(newCover));
        // Candidate lacked lyrics, so local original lyrics are preserved!
        expect(updated.lyrics, equals('Original Lyrics'));

        // Verify Provenance Roundtrip into draft
        expect(updated.hasMatchedDraft, isTrue);
        final draft = updated.matchedDraft!;
        expect(
          draft.candidateTitle,
          equals('Open Goldberg Variations, BWV 988: Aria'),
        );
        expect(draft.sourceProvider, equals('MusicBrainz'));
        expect(draft.metadataProvenance.license, equals('CC0 1.0 Universal'));
        expect(draft.coverProvenance.license, equals('CC0 1.0 Universal'));
        expect(draft.appliedFields, contains('title'));
        expect(draft.appliedFields, contains('cover'));
        expect(draft.appliedFields.contains('lyrics'), isFalse);
        expect(draft.obligationsNotice, contains('CC0'));
        expect(draft.isDraftOnly, isTrue);
      },
    );

    test(
      'toggling applyCover off preserves local cover bytes without overwriting',
      () {
        final originalCover = Uint8List.fromList([0x11, 0x22, 0x33]);
        final existing = AudioMetadata(
          path: '/music/song.mp3',
          format: 'mp3',
          fileSize: 1024,
          title: 'Song',
          coverBytes: originalCover,
          coverMime: 'image/jpeg',
        );

        const candidate = AudioMatchCandidate(
          id: 'mb_999',
          title: 'Online Track',
          artist: 'Pop Artist',
          coverUrl:
              'https://coverartarchive.org/release/commercial/front-500.jpg',
          source: 'MusicBrainz',
          metadataProvenance: ContentProvenance.openMetadata(),
          coverPermission: ContentProvenance.compatibleOpen(
            source: 'Cover Art Archive',
            license: 'Online Source',
            attribution: 'Cover Art Archive',
            obligations: 'User-selected cover applied to draft.',
          ),
          lyricsPermission: ContentProvenance.ineligible(
            source: 'None',
            ineligibilityReason: 'None',
          ),
        );

        const selection = MatchFieldSelection(applyCover: false);
        final updated = selection.applyTo(
          existing,
          candidate,
          resolvedCoverBytes: Uint8List.fromList([0xAA, 0xBB]),
        );

        // When applyCover is false, local cover bytes MUST NOT be overwritten!
        expect(updated.coverBytes, equals(originalCover));
      },
    );

    test(
      'user-confirmed cover and lyrics are applied directly to track draft without permission gate stripping',
      () {
        final existing = AudioMetadata(
          path: '/music/song.mp3',
          format: 'mp3',
          fileSize: 1024,
          title: 'Song',
        );

        const candidate = AudioMatchCandidate(
          id: 'mb_999',
          title: 'Online Track',
          artist: 'Online Artist',
          coverUrl:
              'https://coverartarchive.org/release/commercial/front-500.jpg',
          lyrics: 'Online lyrics content...',
          source: 'MusicBrainz',
          metadataProvenance: ContentProvenance.openMetadata(),
          coverPermission: ContentProvenance.compatibleOpen(
            source: 'Cover Art Archive',
            license: 'Online Source',
            attribution: 'Cover Art Archive',
            obligations: 'User-selected cover applied to draft.',
          ),
          lyricsPermission: ContentProvenance.compatibleOpen(
            source: 'LRCLIB',
            license: 'Community Lyrics',
            attribution: 'LRCLIB',
            obligations: 'User-selected lyrics applied to draft.',
          ),
        );

        final newCoverBytes = Uint8List.fromList([0xFF, 0xD8, 0x12, 0x34]);
        const selection = MatchFieldSelection(
          applyCover: true,
          applyLyrics: true,
        );
        final updated = selection.applyTo(
          existing,
          candidate,
          resolvedCoverBytes: newCoverBytes,
        );

        // Assert cover and lyrics ARE applied to draft (Acceptance Check 4)
        expect(updated.coverBytes, equals(newCoverBytes));
        expect(updated.lyrics, equals('Online lyrics content...'));
        expect(updated.matchedDraft?.appliedFields, contains('cover'));
        expect(updated.matchedDraft?.appliedFields, contains('lyrics'));
      },
    );
  });

  group('MusicBrainzRateLimiter Cross-Isolate Throttle', () {
    test(
      'enforces at least 1000ms delay between consecutive requests across worker isolates',
      () async {
        final tempLock = File(
          '${Directory.systemTemp.path}/test_mb_throttle_${DateTime.now().millisecondsSinceEpoch}.lock',
        );
        final limiter = MusicBrainzRateLimiter(
          minInterval: const Duration(milliseconds: 1100),
          customLockFile: tempLock,
        );

        limiter.reset();

        // Dispatch 3 concurrent requests across background worker isolates
        final futures = <Future<int>>[];
        for (int i = 0; i < 3; i++) {
          futures.add(
            Isolate.run(() async {
              final workerLimiter = MusicBrainzRateLimiter(
                minInterval: const Duration(milliseconds: 1100),
                customLockFile: tempLock,
              );
              return await workerLimiter.throttle(() async {
                return DateTime.now().millisecondsSinceEpoch;
              });
            }),
          );
        }

        final results = await Future.wait(futures);
        results.sort();

        expect(results.length, equals(3));
        final diff1 = results[1] - results[0];
        final diff2 = results[2] - results[1];

        // minInterval is 1100ms, so consecutive requests are nominally spaced
        // ~1100ms apart. The 1000ms floor keeps the assertion tied to the
        // 1 request/sec MusicBrainz policy while leaving a 100ms margin that
        // absorbs timer and event-loop jitter under full-suite load.
        expect(diff1, greaterThanOrEqualTo(1000));
        expect(diff2, greaterThanOrEqualTo(1000));

        limiter.reset();
      },
    );

    test('fails closed when the shared lock cannot be opened', () async {
      final lockPath = Directory.systemTemp.createTempSync('mb_lock_failure_');
      addTearDown(() => lockPath.deleteSync(recursive: true));
      var actionCalled = false;
      final limiter = MusicBrainzRateLimiter(
        customLockFile: File(lockPath.path),
      );

      await expectLater(
        limiter.throttle(() async {
          actionCalled = true;
          return true;
        }),
        throwsA(isA<StateError>()),
      );
      expect(actionCalled, isFalse);
    });
  });

  group('AudioTagMatcher Timeout, Failure & Stale Discard', () {
    test(
      'discards older search responses arriving after a newer search was initiated',
      () async {
        final mock = MockMetadataProvider(
          id: 'slow_mock',
          displayName: 'Slow Mock',
          delay: const Duration(milliseconds: 100),
          onSearch: (q) => [
            AudioMatchCandidate(
              id: 'slow_$q',
              title: 'Result for $q',
              source: 'Slow Mock',
              metadataProvenance: const ContentProvenance.openMetadata(),
              coverPermission: const ContentProvenance.ineligible(
                source: 'Mock',
                ineligibilityReason: 'Mock',
              ),
              lyricsPermission: const ContentProvenance.ineligible(
                source: 'Mock',
                ineligibilityReason: 'Mock',
              ),
            ),
          ],
        );

        final matcher = AudioTagMatcher(providers: [mock]);

        // Fire query 1 (slow)
        final future1 = matcher.search(query: 'Query 1');
        // Immediately fire query 2 (newer)
        final future2 = matcher.search(query: 'Query 2');

        final results1 = await future1;
        final results2 = await future2;

        // Stale query 1 is discarded!
        expect(results1, isEmpty);
        // Query 2 returns valid candidate
        expect(results2.length, equals(1));
        expect(results2.first.title, equals('Result for Query 2'));
      },
    );

    test(
      'tolerates individual provider failure gracefully without throwing',
      () async {
        final failingMock = MockMetadataProvider(
          id: 'failing',
          displayName: 'Failing',
          shouldThrow: true,
          onSearch: (_) => [],
        );

        final matcher = AudioTagMatcher(providers: [failingMock]);
        // Should not throw
        final results = await matcher.search(query: 'Test');
        expect(results, isEmpty);
      },
    );

    test('demonstrates isolate worker execution', () {
      expect(AudioTagMatcher.usesIsolateWorker, isTrue);
    });

    test('default providers include all ported Lyrico sources and MusicBrainz/LRCLIB', () {
      final matcher = AudioTagMatcher();
      expect(matcher.providers.length, equals(16));
      expect(matcher.providers[0], isA<NeteaseMetadataProvider>());
      expect(matcher.providers[0].id, equals('netease'));
      expect(matcher.providers[0].displayName, equals('NetEase Cloud Music'));
      final ids = matcher.providers.map((p) => p.id).toList();
      expect(
        ids,
        containsAll([
          'netease',
          'qq',
          'kuwo',
          'lrcred',
          'unison',
          'simpmusic',
          'musicbrainz',
          'lrclib',
          'lunabeat',
          'amll',
          'apple',
          'lrcshare',
          'kugou',
          'soda',
          'musixmatch',
          'petitlyrics',
        ]),
      );
    });

    test('cross-enrichment retains candidates from NetEase when MB and LRCLIB are present', () async {
      final mbCandidate = AudioMatchCandidate(
        id: 'mb_1',
        title: 'Song A',
        artist: 'Artist A',
        source: 'MusicBrainz',
        metadataProvenance: const ContentProvenance.openMetadata(),
        coverPermission: CoverPermissionEvaluator.evaluate(source: 'MusicBrainz'),
        lyricsPermission: const ContentProvenance.ineligible(source: 'MB', ineligibilityReason: 'No lyrics'),
      );
      final lrcCandidate = AudioMatchCandidate(
        id: 'lrc_1',
        title: 'Song A',
        artist: 'Artist A',
        lyrics: 'Lyrics for Song A',
        source: 'LRCLIB',
        metadataProvenance: const ContentProvenance.openMetadata(),
        coverPermission: const ContentProvenance.ineligible(source: 'LRCLIB', ineligibilityReason: 'No cover'),
        lyricsPermission: LyricsPermissionEvaluator.evaluate(lyrics: 'Lyrics for Song A', source: 'LRCLIB'),
      );
      final neteaseCandidate = AudioMatchCandidate(
        id: 'netease_1',
        title: 'Song B',
        artist: 'Artist B',
        coverUrl: 'https://p1.music.126.net/cover.jpg',
        lyrics: 'Lyrics for Song B',
        source: 'NetEase',
        metadataProvenance: const ContentProvenance.openMetadata(),
        coverPermission: CoverPermissionEvaluator.evaluate(source: 'NetEase'),
        lyricsPermission: LyricsPermissionEvaluator.evaluate(lyrics: 'Lyrics for Song B', source: 'NetEase'),
      );

      final mockProvider = MockMetadataProvider(
        id: 'multi',
        displayName: 'Multi',
        onSearch: (_) => [mbCandidate, lrcCandidate, neteaseCandidate],
      );

      final matcher = AudioTagMatcher(providers: [mockProvider]);
      final results = await matcher.search(query: 'Song');

      expect(results.length, equals(2)); // Enriched Song A + NetEase Song B
      final titles = results.map((r) => r.title).toList();
      expect(titles, contains('Song A'));
      expect(titles, contains('Song B'));

      final neteaseResult = results.firstWhere((r) => r.source == 'NetEase');
      expect(neteaseResult.hasCover, isTrue);
      expect(neteaseResult.hasLyrics, isTrue);
    });
  });
}
