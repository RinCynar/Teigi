import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';

void main() {
  late HttpServer mockServer;
  late int serverPort;
  late File tempLockFile;

  final fakeCoverBytes = Uint8List.fromList([
    0xFF,
    0xD8,
    0xFF,
    0xE0,
    0x00,
    0x10,
    0x4A,
    0x46,
    0x49,
    0x46,
    0x00,
    0x01,
  ]);

  const neteaseSearchFixture = {
    "code": 200,
    "result": {
      "songCount": 1,
      "songs": [
        {
          "id": 18520488,
          "name": "Bohemian Rhapsody",
          "ar": [
            {"id": 41993, "name": "Queen"},
          ],
          "al": {
            "id": 1698619,
            "name": "A Night at the Opera",
            "picUrl": "/netease/cover.jpg",
          },
          "publishTime": 185068800000,
          "no": 11,
        },
      ],
    },
  };

  const neteaseLyricFixture = {
    "code": 200,
    "lrc": {
      "version": 1,
      "lyric":
          "[00:00.000]Is this the real life? Is this just fantasy?\n[00:15.000]Caught in a landslide, no escape from reality\n",
    },
  };

  const musicBrainzFixture = {
    "recordings": [
      {
        "id": "mb-rec-12345",
        "title": "Bohemian Rhapsody",
        "artist-credit": [
          {"name": "Queen"},
        ],
        "releases": [
          {
            "id": "mb-rel-99999",
            "title": "A Night at the Opera",
            "date": "1975-10-31",
            "media": [
              {
                "track": [
                  {"number": "11"},
                ],
              },
            ],
          },
        ],
      },
    ],
  };

  const lrclibFixture = [
    {
      "id": 101,
      "trackName": "Bohemian Rhapsody",
      "artistName": "Queen",
      "albumName": "A Night at the Opera",
      "plainLyrics": "Is this the real life? Is this just fantasy?",
      "syncedLyrics": "[00:00.00]Is this the real life? Is this just fantasy?",
    },
  ];

  setUp(() async {
    tempLockFile = File(
      '${Directory.systemTemp.path}/test_matcher_worker_${DateTime.now().microsecondsSinceEpoch}.lock',
    );
    if (tempLockFile.existsSync()) {
      tempLockFile.deleteSync();
    }

    mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serverPort = mockServer.port;

    mockServer.listen((HttpRequest req) async {
      final path = req.uri.path;

      if (path.contains('/netease/api/cloudsearch/pc')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(neteaseSearchFixture));
        await req.response.close();
      } else if (path.contains('/netease/api/song/lyric')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(neteaseLyricFixture));
        await req.response.close();
      } else if (path.contains('/musicbrainz/ws/2/recording')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(musicBrainzFixture));
        await req.response.close();
      } else if (path.contains('/lrclib/api/search')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(lrclibFixture));
        await req.response.close();
      } else if (path.contains('/cover.jpg')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('image', 'jpeg');
        req.response.add(fakeCoverBytes);
        await req.response.close();
      } else if (path.contains('/oversized_cover.jpg')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('image', 'jpeg');
        // Write 5.5MB to trigger safety guard
        final chunk = Uint8List(1024 * 1024); // 1MB
        for (var i = 0; i < 6; i++) {
          req.response.add(chunk);
        }
        await req.response.close();
      } else if (path.contains('/slow_search')) {
        await Future.delayed(const Duration(milliseconds: 200));
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(lrclibFixture));
        await req.response.close();
      } else if (path.contains('/error_search')) {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } else {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    });
  });

  tearDown(() async {
    await mockServer.close(force: true);
    if (tempLockFile.existsSync()) {
      try {
        tempLockFile.deleteSync();
      } catch (_) {}
    }
  });

  group('Production Matcher Background Isolate Execution', () {
    test(
      'executes network requests, streaming, UTF-8/JSON parsing, lyrics, rate limiter file locks, and ranking off UI isolate',
      () async {
        final currentIsolate = Isolate.current.debugName ?? 'main';

        final config = MatcherWorkerConfig(
          neteaseBaseUrl: 'http://127.0.0.1:$serverPort/netease',
          musicbrainzBaseUrl: 'http://127.0.0.1:$serverPort/musicbrainz',
          coverBaseUrl: 'http://127.0.0.1:$serverPort/coverart',
          lrclibBaseUrl: 'http://127.0.0.1:$serverPort/lrclib',
          rateLimiterLockPath: tempLockFile.path,
        );

        final matcher = AudioTagMatcher(workerConfig: config);

        // Execute production search path
        final results = await matcher.search(
          query: 'Bohemian Rhapsody',
          title: 'Bohemian Rhapsody',
          artist: 'Queen',
          album: 'A Night at the Opera',
        );

        expect(results, isNotEmpty);
        expect(results.length, greaterThanOrEqualTo(2));

        // 1. Runtime evidence of distinct worker isolate for candidates
        for (final candidate in results) {
          expect(candidate.ranOnWorkerIsolate, isTrue);
          expect(candidate.workerIsolateId, isNotNull);
          expect(
            candidate.workerIsolateId,
            isNot(equals(currentIsolate)),
            reason:
                'Candidate parsing and mapping must execute on a distinct background isolate',
          );
        }

        // 2. Runtime evidence on matcher instance
        expect(matcher.lastSearchWorkerIsolateId, isNotNull);
        expect(
          matcher.lastSearchWorkerIsolateId,
          isNot(equals(currentIsolate)),
          reason:
              'Matcher coordinator must record distinct worker isolate ID',
        );

        // 3. Verify cross-enrichment and ranking occurred off UI thread
        final topMatch = results.first;
        expect(topMatch.title, equals('Bohemian Rhapsody'));
        expect(topMatch.artist, equals('Queen'));
        expect(topMatch.confidence, equals(MatchConfidence.high));
        expect(topMatch.score, greaterThan(0.85));

        // 4. Rate-limiter file lock operations executed on disk
        expect(tempLockFile.existsSync(), isTrue);
        final lockContent = tempLockFile.readAsStringSync().trim();
        expect(int.tryParse(lockContent), isNotNull);
      },
    );

    test(
      'fetches and buffers selected-cover image bytes on a distinct worker isolate',
      () async {
        final currentIsolate = Isolate.current.debugName ?? 'main';

        final matcher = AudioTagMatcher(
          workerConfig: MatcherWorkerConfig(
            rateLimiterLockPath: tempLockFile.path,
          ),
        );

        final coverBytes = await matcher.fetchCover(
          'http://127.0.0.1:$serverPort/cover.jpg',
          sourceProviderId: 'NetEase',
        );

        expect(coverBytes, isNotNull);
        expect(coverBytes, equals(fakeCoverBytes));

        // Runtime evidence of distinct worker isolate for cover fetching
        expect(matcher.lastCoverWorkerIsolateId, isNotNull);
        expect(
          matcher.lastCoverWorkerIsolateId,
          isNot(equals(currentIsolate)),
          reason:
              'Cover streaming and buffering must execute on a distinct background isolate',
        );
      },
    );

    test(
      'enforces 5MB buffer guard on cover images inside worker isolate',
      () async {
        final matcher = AudioTagMatcher(
          workerConfig: MatcherWorkerConfig(
            rateLimiterLockPath: tempLockFile.path,
          ),
        );

        final coverBytes = await matcher.fetchCover(
          'http://127.0.0.1:$serverPort/oversized_cover.jpg',
          sourceProviderId: 'NetEase',
        );

        // Exceeding 5MB guard returns null safely
        expect(coverBytes, isNull);
      },
    );

    test(
      'discards stale search results when newer search dispatched while worker runs',
      () async {
        final configSlow = MatcherWorkerConfig(
          lrclibBaseUrl: 'http://127.0.0.1:$serverPort/slow_search',
          rateLimiterLockPath: tempLockFile.path,
        );

        // Dispatch query 1 on slow config
        final matcher = AudioTagMatcher(workerConfig: configSlow);
        final future1 = matcher.search(query: 'Query 1');

        // Immediately update config and dispatch query 2 on fast config
        // Note: each matcher keeps its own latestSearchId
        final future2 = matcher.search(query: 'Query 2');

        final results1 = await future1;
        final results2 = await future2;

        // Query 1 is stale and discarded
        expect(results1, isEmpty);
        // Query 2 succeeds
        expect(results2, isNotEmpty);
      },
    );

    test(
      'tolerates individual provider failure in worker isolate gracefully',
      () async {
        final config = MatcherWorkerConfig(
          neteaseBaseUrl: 'http://127.0.0.1:$serverPort/error_search',
          musicbrainzBaseUrl: 'http://127.0.0.1:$serverPort/error_search',
          lrclibBaseUrl: 'http://127.0.0.1:$serverPort/lrclib',
          rateLimiterLockPath: tempLockFile.path,
        );

        final matcher = AudioTagMatcher(workerConfig: config);
        final results = await matcher.search(query: 'Bohemian Rhapsody');

        // NetEase and MusicBrainz fail with 500, LRCLIB survives
        expect(results, isNotEmpty);
        expect(results.first.source, equals('LRCLIB'));
        expect(results.first.ranOnWorkerIsolate, isTrue);
      },
    );
  });
}
