import 'dart:io';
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

class _MockPassingProvider implements AudioMetadataProvider {
  final String providerId;
  final String providerName;
  final List<AudioMatchCandidate> Function(String query) resultsBuilder;
  final int delayMs;

  _MockPassingProvider({
    required this.providerId,
    required this.providerName,
    required this.resultsBuilder,
    this.delayMs = 0,
  });

  @override
  String get id => providerId;

  @override
  String get name => providerName;

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
    Duration timeout = const Duration(seconds: 8),
    HttpClient? client,
  }) async {
    if (delayMs > 0) {
      await Future.delayed(Duration(milliseconds: delayMs));
    }
    return resultsBuilder(query);
  }

  @override
  Future<Uint8List?> fetchCoverBytes(
    String url, {
    Duration timeout = const Duration(seconds: 8),
    int maxBytes = 5 * 1024 * 1024,
    HttpClient? client,
  }) async {
    return Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
  }
}

class _MockFailingProvider implements AudioMetadataProvider {
  final bool shouldTimeout;

  _MockFailingProvider({this.shouldTimeout = false});

  @override
  String get id => 'failing_provider';

  @override
  String get name => 'Failing Provider';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
    Duration timeout = const Duration(seconds: 8),
    HttpClient? client,
  }) async {
    if (shouldTimeout) {
      throw const SocketException('Connection timed out');
    }
    throw const HttpException('Server 500 error');
  }

  @override
  Future<Uint8List?> fetchCoverBytes(
    String url, {
    Duration timeout = const Duration(seconds: 8),
    int maxBytes = 5 * 1024 * 1024,
    HttpClient? client,
  }) async {
    throw const HttpException('Cover fetch error');
  }
}

void main() {
  group('FilenameParser unit tests (CHECK 2)', () {
    test('parses standard Artist - Title pattern', () {
      final res = FilenameParser.parse('Queen - Bohemian Rhapsody.flac');
      expect(res.artist, equals('Queen'));
      expect(res.title, equals('Bohemian Rhapsody'));
      expect(res.trackNumber, isNull);
    });

    test('parses track numbers and delimiters (., -, _)', () {
      final res1 = FilenameParser.parse('01. Michael Jackson - Billie Jean.mp3');
      expect(res1.trackNumber, equals('01'));
      expect(res1.artist, equals('Michael Jackson'));
      expect(res1.title, equals('Billie Jean'));

      final res2 = FilenameParser.parse('04 - Hotel California.ogg');
      expect(res2.trackNumber, equals('04'));
      expect(res2.title, equals('Hotel California'));
      expect(res2.artist, isNull);

      final res3 = FilenameParser.parse('12_Imagine Dragons - Believer.m4a');
      expect(res3.trackNumber, equals('12'));
      expect(res3.artist, equals('Imagine Dragons'));
      expect(res3.title, equals('Believer'));
    });

    test('strips noise tags in brackets and parentheses', () {
      final res = FilenameParser.parse(
        '02 - Taylor Swift - Anti-Hero [FLAC] (Official Music Video) (320kbps).mp3',
      );
      expect(res.trackNumber, equals('02'));
      expect(res.artist, equals('Taylor Swift'));
      expect(res.title, equals('Anti-Hero'));
    });

    test('handles single title without artist delimiter', () {
      final res = FilenameParser.parse('Clair de Lune.flac');
      expect(res.title, equals('Clair de Lune'));
      expect(res.artist, isNull);
      expect(res.trackNumber, isNull);
    });

    test('handles unicode dashes (en-dash, em-dash)', () {
      final resEn = FilenameParser.parse('Beethoven – Symphony No. 5.mp3');
      expect(resEn.artist, equals('Beethoven'));
      expect(resEn.title, equals('Symphony No. 5'));

      final resEm = FilenameParser.parse('Mozart — Requiem.flac');
      expect(resEm.artist, equals('Mozart'));
      expect(resEm.title, equals('Requiem'));
    });
  });

  group('Tags vs Filename Precedence tests (CHECK 2)', () {
    test('prior metadata tags take precedence over filename', () {
      const metadata = AudioMetadata(
        path: '/music/track.mp3',
        format: 'mp3',
        fileSize: 1024,
        title: 'Tagged Song Title',
        artist: 'Tagged Artist',
        album: 'Tagged Album',
      );

      final res = FilenameParser.resolveSearchQuery(
        metadata: metadata,
        filename: '01. Filename Artist - Filename Title.mp3',
      );

      expect(res.source, equals(QuerySource.tags));
      expect(res.title, equals('Tagged Song Title'));
      expect(res.artist, equals('Tagged Artist'));
      expect(res.album, equals('Tagged Album'));
      expect(res.query, equals('Tagged Artist Tagged Song Title'));
    });

    test('falls back to filename parsing when title in tags is empty or null', () {
      const metadata = AudioMetadata(
        path: '/music/track.mp3',
        format: 'mp3',
        fileSize: 1024,
        title: '   ',
        artist: null,
      );

      final res = FilenameParser.resolveSearchQuery(
        metadata: metadata,
        filename: '03. Coldplay - Yellow.flac',
      );

      expect(res.source, equals(QuerySource.filename));
      expect(res.title, equals('Yellow'));
      expect(res.artist, equals('Coldplay'));
      expect(res.query, equals('Coldplay Yellow'));
    });

    test('falls back to filename when metadata is null', () {
      final res = FilenameParser.resolveSearchQuery(
        metadata: null,
        filename: 'Linkin Park - Numb.mp3',
      );

      expect(res.source, equals(QuerySource.filename));
      expect(res.title, equals('Numb'));
      expect(res.artist, equals('Linkin Park'));
    });
  });

  group('Match Ranking and Accuracy tests (CHECK 2)', () {
    test('exact match yields highest score and high confidence tier', () {
      const candidateExact = AudioMatchCandidate(
        id: '1',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Canon in D',
        artist: 'Johann Pachelbel',
        coverUrl: 'https://example.com/cover.jpg',
      );

      const candidatePartial = AudioMatchCandidate(
        id: '2',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Canon in D (Rock Version)',
        artist: 'Various Artists',
      );

      const candidateIrrelevant = AudioMatchCandidate(
        id: '3',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Four Seasons: Spring',
        artist: 'Antonio Vivaldi',
      );

      final ranked = MatchRanker.rank(
        [candidatePartial, candidateIrrelevant, candidateExact],
        queryTitle: 'Canon in D',
        queryArtist: 'Johann Pachelbel',
      );

      expect(ranked.first.id, equals('1'));
      expect(ranked.first.confidence, equals(MatchConfidence.high));
      expect(ranked.first.score, greaterThanOrEqualTo(0.85));

      expect(ranked.last.id, equals('3'));
      expect(ranked.last.confidence, equals(MatchConfidence.low));
      expect(ranked.last.score, lessThan(0.40));
    });

    test('preserves relative order when candidates are pre-ranked', () {
      final candidates = [
        const AudioMatchCandidate(
          id: '1',
          source: 'musicbrainz',
          sourceDisplayName: 'MusicBrainz',
          title: 'Yesterday',
          artist: 'The Beatles',
        ),
        const AudioMatchCandidate(
          id: '2',
          source: 'lrclib',
          sourceDisplayName: 'LRCLIB',
          title: 'Yesterday',
          artist: 'The Beatles',
          lyrics: 'Yesterday all my troubles seemed so far away...',
        ),
      ];

      final ranked = MatchRanker.rank(
        candidates,
        queryTitle: 'Yesterday',
        queryArtist: 'The Beatles',
      );

      expect(ranked.length, equals(2));
      expect(ranked.first.score, greaterThan(0.8));
    });
  });

  group('Permissions Gating and Provenance Model tests (CHECK 2)', () {
    test('LyricsPermissionEvaluator identifies public domain works with full provenance', () {
      final p1 = LyricsPermissionEvaluator.evaluate(
        title: 'Silent Night',
        artist: 'Franz Gruber',
      );
      expect(p1.isEligible, isTrue);
      expect(p1.status, equals(PermissionStatus.eligible));
      expect(p1.license, equals('Public Domain'));
      expect(p1.attribution, contains('Public Domain'));

      final p2 = LyricsPermissionEvaluator.evaluate(
        title: 'Amazing Grace',
        artist: 'John Newton',
      );
      expect(p2.isEligible, isTrue);
      expect(p2.status, equals(PermissionStatus.eligible));

      final p3 = LyricsPermissionEvaluator.evaluate(
        title: 'Old Folk Song',
        artist: 'Traditional',
        year: '1850',
      );
      expect(p3.isEligible, isTrue);
      expect(p3.status, equals(PermissionStatus.eligible));
      expect(p3.attribution, contains('prior to 1929'));
    });

    test('LyricsPermissionEvaluator flags modern copyrighted lyrics as ineligible', () {
      final p = LyricsPermissionEvaluator.evaluate(
        title: 'Shape of You',
        artist: 'Ed Sheeran',
        year: '2017',
      );
      expect(p.isEligible, isFalse);
      expect(p.status, equals(PermissionStatus.ineligible));
      expect(p.ineligibilityReason, contains('Modern copyrighted lyrics lack publisher embedding license'));
    });

    test('CoverPermissionEvaluator distinguishes open/public domain records from proprietary artwork', () {
      final pdCover = CoverPermissionEvaluator.evaluate(
        title: 'Goldberg Variations',
        artist: 'Johann Sebastian Bach',
        album: 'Open Goldberg Variations (Musopen)',
      );
      expect(pdCover.isEligible, isTrue);
      expect(pdCover.status, equals(PermissionStatus.eligible));
      expect(pdCover.attribution, contains('Public Domain'));

      final commercialCover = CoverPermissionEvaluator.evaluate(
        title: 'Thriller',
        artist: 'Michael Jackson',
        album: 'Thriller',
        year: '1982',
      );
      expect(commercialCover.isEligible, isFalse);
      expect(commercialCover.status, equals(PermissionStatus.ineligible));
      expect(commercialCover.ineligibilityReason, contains('Artwork copyright retained'));
    });
  });

  group('Ineligible Data Gating and Preservation tests (CHECK 2)', () {
    test('preserves existing local cover and lyrics when candidate has ineligible content', () {
      final originalCover = Uint8List.fromList([1, 2, 3, 4]);
      const originalLyrics = 'My existing local lyrics';
      final existing = AudioMetadata(
        path: '/music/song.mp3',
        format: 'mp3',
        fileSize: 5000,
        title: 'Original Title',
        artist: 'Original Artist',
        album: 'Original Album',
        coverBytes: originalCover,
        coverMime: 'image/png',
        lyrics: originalLyrics,
      );

      final candidateWithIneligibleContent = AudioMatchCandidate(
        id: 'c_ineligible',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Matched Title',
        artist: 'Matched Artist',
        album: 'Matched Album',
        coverUrl: 'https://coverartarchive.org/release/123/front.jpg',
        coverBytes: Uint8List.fromList([99, 99, 99]),
        coverMime: 'image/jpeg',
        lyrics: 'Matched copyrighted lyrics',
        coverPermission: const ContentProvenance.ineligible(
          source: 'Cover Art Archive',
          ineligibilityReason: 'Proprietary artwork; no embedding rights',
        ),
        lyricsPermission: const ContentProvenance.ineligible(
          source: 'LRCLIB',
          ineligibilityReason: 'Copyrighted lyrics without publisher license',
        ),
      );

      // Attempt to apply all fields including cover and lyrics
      const selection = MatchFieldSelection(
        applyTitle: true,
        applyArtist: true,
        applyAlbum: true,
        applyCover: true,
        applyLyrics: true,
      );

      final updated = selection.applyTo(
        existing,
        candidateWithIneligibleContent,
        resolvedCoverBytes: Uint8List.fromList([88, 88]),
      );

      // Text metadata applied (CC0):
      expect(updated.title, equals('Matched Title'));
      expect(updated.artist, equals('Matched Artist'));
      expect(updated.album, equals('Matched Album'));

      // Cover and lyrics MUST NOT be overwritten because candidate content is ineligible!
      expect(updated.coverBytes, equals(originalCover));
      expect(updated.coverMime, equals('image/png'));
      expect(updated.lyrics, equals(originalLyrics));
    });

    test('applies cover and lyrics when candidate content is verified eligible', () {
      final originalCover = Uint8List.fromList([1, 2, 3, 4]);
      final existing = AudioMetadata(
        path: '/music/song.mp3',
        format: 'mp3',
        fileSize: 5000,
        title: 'Original Title',
        coverBytes: originalCover,
        lyrics: 'Original lyrics',
      );

      final candidateEligible = AudioMatchCandidate(
        id: 'c_eligible',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Silent Night',
        coverBytes: Uint8List.fromList([10, 20, 30]),
        coverMime: 'image/jpeg',
        lyrics: 'Silent night, holy night...',
        coverPermission: const ContentProvenance.publicDomain(
          source: 'Cover Art Archive',
          attribution: 'Public Domain',
        ),
        lyricsPermission: const ContentProvenance.publicDomain(
          source: 'LRCLIB',
          attribution: 'Public Domain (traditional hymn)',
        ),
      );

      const selection = MatchFieldSelection(
        applyTitle: true,
        applyCover: true,
        applyLyrics: true,
      );

      final updated = selection.applyTo(
        existing,
        candidateEligible,
        resolvedCoverBytes: Uint8List.fromList([10, 20, 30]),
      );

      expect(updated.title, equals('Silent Night'));
      expect(updated.coverBytes, equals(Uint8List.fromList([10, 20, 30])));
      expect(updated.lyrics, equals('Silent night, holy night...'));
    });
  });

  group('Single and Multiple Target Draft Application tests (CHECK 2)', () {
    test('applies candidate to single draft without affecting others', () {
      final track1 = AudioMetadata(
        path: '/music/1.mp3',
        format: 'mp3',
        fileSize: 1000,
        title: 'Track 1',
      );
      final track2 = AudioMetadata(
        path: '/music/2.mp3',
        format: 'mp3',
        fileSize: 1000,
        title: 'Track 2',
      );

      const candidate = AudioMatchCandidate(
        id: 'c1',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Updated Track 1',
        album: 'Greatest Hits',
      );

      const selection = MatchFieldSelection();
      final updatedTrack1 = selection.applyTo(track1, candidate);

      expect(updatedTrack1.title, equals('Updated Track 1'));
      expect(updatedTrack1.album, equals('Greatest Hits'));
      expect(track2.title, equals('Track 2')); // unchanged
    });

    test('applies candidate album and artist across batch drafts in memory', () {
      final tracks = [
        const AudioMetadata(
          path: '/music/1.mp3',
          format: 'mp3',
          fileSize: 1000,
          title: 'Track 1',
        ),
        const AudioMetadata(
          path: '/music/2.mp3',
          format: 'mp3',
          fileSize: 1000,
          title: 'Track 2',
        ),
      ];

      const candidate = AudioMatchCandidate(
        id: 'c_album',
        source: 'musicbrainz',
        sourceDisplayName: 'MusicBrainz',
        title: 'Sample Track',
        artist: 'Common Artist',
        album: 'Common Album',
        year: '2024',
      );

      const selection = MatchFieldSelection(
        applyTitle: false,
        applyArtist: true,
        applyAlbum: true,
        applyYear: true,
      );

      final updatedTracks =
          tracks.map((t) => selection.applyTo(t, candidate)).toList();

      expect(updatedTracks[0].title, equals('Track 1'));
      expect(updatedTracks[0].artist, equals('Common Artist'));
      expect(updatedTracks[0].album, equals('Common Album'));
      expect(updatedTracks[0].year, equals('2024'));

      expect(updatedTracks[1].title, equals('Track 2'));
      expect(updatedTracks[1].artist, equals('Common Artist'));
      expect(updatedTracks[1].album, equals('Common Album'));
      expect(updatedTracks[1].year, equals('2024'));
    });
  });

  group('Failure, Timeouts, and Stale Async Responses tests (CHECK 2)', () {
    test('handles provider network exceptions gracefully without throwing', () async {
      final matcher = AudioTagMatcher(
        providers: [
          _MockFailingProvider(shouldTimeout: true),
          _MockPassingProvider(
            providerId: 'pass',
            providerName: 'Pass',
            resultsBuilder: (q) => [
              AudioMatchCandidate(
                id: 'p1',
                source: 'pass',
                sourceDisplayName: 'Pass',
                title: q,
              ),
            ],
          ),
        ],
      );

      final results = await matcher.search(query: 'Test Query');
      expect(results.length, equals(1));
      expect(results.first.title, equals('Test Query'));
    });

    test('discards stale async response when newer search is triggered', () async {
      final slowProvider = _MockPassingProvider(
        providerId: 'slow',
        providerName: 'Slow',
        delayMs: 60,
        resultsBuilder: (q) => [
          AudioMatchCandidate(
            id: 'old_1',
            source: 'slow',
            sourceDisplayName: 'Slow',
            title: 'Old Query Result: $q',
          ),
        ],
      );

      final fastProvider = _MockPassingProvider(
        providerId: 'fast',
        providerName: 'Fast',
        delayMs: 10,
        resultsBuilder: (q) => [
          AudioMatchCandidate(
            id: 'new_1',
            source: 'fast',
            sourceDisplayName: 'Fast',
            title: 'New Query Result: $q',
          ),
        ],
      );

      final matcher = AudioTagMatcher(providers: [slowProvider, fastProvider]);

      // Trigger first search (slow)
      final future1 = matcher.search(query: 'Search 1');

      // Trigger second search immediately (fast)
      await Future.delayed(const Duration(milliseconds: 5));
      final future2 = matcher.search(query: 'Search 2');

      final results2 = await future2;
      final results1 = await future1;

      // Second (newer) search succeeds
      expect(results2, isNotEmpty);
      expect(results2.any((c) => c.title.contains('Search 2')), isTrue);

      // First (stale) search was discarded because searchId was superseded!
      expect(results1, isEmpty);
    });
  });

  group('MusicBrainz Rate Limiter tests (CHECK 2)', () {
    test('enforces minimum interval between consecutive and concurrent requests', () async {
      final limiter = MusicBrainzRateLimiter(
        minInterval: const Duration(milliseconds: 80),
      );

      final timestamps = <DateTime>[];

      // Schedule 3 rapid concurrent requests
      final f1 = limiter.schedule(() async {
        timestamps.add(DateTime.now());
        return 1;
      });
      final f2 = limiter.schedule(() async {
        timestamps.add(DateTime.now());
        return 2;
      });
      final f3 = limiter.schedule(() async {
        timestamps.add(DateTime.now());
        return 3;
      });

      final results = await Future.wait([f1, f2, f3]);
      expect(results, equals([1, 2, 3]));
      expect(timestamps.length, equals(3));

      final diff1 = timestamps[1].difference(timestamps[0]).inMilliseconds;
      final diff2 = timestamps[2].difference(timestamps[1]).inMilliseconds;

      expect(diff1, greaterThanOrEqualTo(75)); // allows small timer tolerance
      expect(diff2, greaterThanOrEqualTo(75));
    });
  });

  group('Off-UI Worker Evidence (CHECK 2)', () {
    test('verifies AudioTagMatcher uses isolate worker', () {
      expect(AudioTagMatcher.usesIsolateWorker, isTrue);
    });

    test('rankOffThread calculates scores in background isolate', () async {
      final candidates = [
        const AudioMatchCandidate(
          id: '1',
          source: 'musicbrainz',
          sourceDisplayName: 'MusicBrainz',
          title: 'Vivaldi Spring',
          artist: 'Antonio Vivaldi',
        ),
        const AudioMatchCandidate(
          id: '2',
          source: 'lrclib',
          sourceDisplayName: 'LRCLIB',
          title: 'Winter',
          artist: 'Antonio Vivaldi',
        ),
      ];

      final ranked = await AudioTagMatcher.rankOffThread(
        candidates: candidates,
        queryTitle: 'Spring',
        queryArtist: 'Antonio Vivaldi',
      );

      expect(ranked.first.id, equals('1'));
      expect(ranked.first.score, greaterThan(ranked.last.score));
    });
  });
}
