import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/kugou_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/lrcshare_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/musixmatch_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/petitlyrics_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/soda_provider.dart';

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  final List<List<int>> _chunks = [];
  final FutureOr<HttpClientResponse> Function(List<int> body) onResponse;
  _FakeHttpClientRequest({required this.onResponse});
  @override
  HttpHeaders get headers => _FakeHttpHeaders();
  @override
  void add(List<int> data) => _chunks.add(data);
  @override
  Future<HttpClientResponse> close() async {
    final body = _chunks.expand((c) => c).toList();
    return await onResponse(body);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> bytes;
  _FakeHttpClientResponse({required this.statusCode, required this.bytes});
  @override
  HttpHeaders get headers => _FakeHttpHeaders();
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream.value(bytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClient implements HttpClient {
  final FutureOr<HttpClientResponse> Function(Uri url, List<int> body)? onPost;
  final FutureOr<HttpClientResponse> Function(Uri url)? onGet;
  _FakeHttpClient({this.onPost, this.onGet});
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    return _FakeHttpClientRequest(
      onResponse: (body) {
        if (onPost != null) return onPost!(url, body);
        return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
      },
    );
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _FakeHttpClientRequest(
      onResponse: (body) {
        if (onGet != null) return onGet!(url);
        return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
      },
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group(
    'Remaining Lyrico Providers (LrcShare, Kugou, Soda, Musixmatch, PetitLyrics)',
    () {
      test('LrcShareMetadataProvider parses search and lyrics', () async {
        final searchFixture = {
          "code": 200,
          "data": {
            "items": [
              {
                "id": 991,
                "title": "Imagine",
                "artists": [
                  {"name": "John Lennon"},
                ],
                "album": {
                  "name": "Imagine",
                  "year": 1971,
                  "cover": "https://api.lrcshare.com/cover/991.jpg",
                },
              },
            ],
          },
        };
        final lyricFixture = {
          "code": 200,
          "data": {
            "lyrics": {"lrc": "[00:01.00]Imagine there's no heaven"},
          },
        };

        final fakeClient = _FakeHttpClient(
          onGet: (url) {
            if (url.path.contains('/search')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(jsonEncode(searchFixture)),
              );
            }
            if (url.path.contains('/song/991')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(jsonEncode(lyricFixture)),
              );
            }
            return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
          },
        );

        final provider = LrcShareMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(query: 'Imagine');
        expect(results, hasLength(1));
        expect(results.first.title, equals('Imagine'));
        expect(results.first.artist, equals('John Lennon'));
        expect(results.first.album, equals('Imagine'));
        expect(results.first.year, equals('1971'));
        expect(
          results.first.coverUrl,
          equals('https://api.lrcshare.com/cover/991.jpg'),
        );
        expect(
          results.first.lyrics,
          contains('[00:01.00]Imagine there\'s no heaven'),
        );
        expect(results.first.source, equals('LrcShare'));
      });

      test('KugouMetadataProvider signs params and parses song list', () async {
        final searchFixture = {
          "error_code": 0,
          "data": {
            "lists": [
              {
                "ID": "kg12345",
                "FileHash": "hash123",
                "Duration": 180,
                "SongName": "Hey Jude",
                "Singers": [
                  {"name": "The Beatles"},
                ],
                "AlbumName": "The Beatles 1967-1970",
                "Image": "http://imge.kugou.com/{size}/test.jpg",
                "PublishDate": "1970-04-02",
              },
            ],
          },
        };

        final fakeClient = _FakeHttpClient(
          onGet: (url) {
            expect(url.queryParameters, contains('signature'));
            if (url.path.endsWith('/v1/search')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(
                  jsonEncode({
                    'candidates': [
                      {'id': 'lyric1', 'accesskey': 'access1'},
                    ],
                  }),
                ),
              );
            }
            if (url.path.endsWith('/download')) {
              final language = base64.encode(
                utf8.encode(
                  jsonEncode({
                    'content': [
                      {
                        'type': 1,
                        'lyricContent': [
                          ['Hey Jude translated'],
                        ],
                      },
                      {
                        'type': 0,
                        'lyricContent': [
                          ['hey jood'],
                        ],
                      },
                    ],
                  }),
                ),
              );
              final krc =
                  '[1000,2000]<0,500,0>Hey <500,500,0>Jude\n[language:$language]';
              const key = [
                0x40,
                0x47,
                0x61,
                0x77,
                0x5e,
                0x32,
                0x74,
                0x47,
                0x51,
                0x36,
                0x3f,
                0x3d,
                0x21,
                0x40,
              ];
              final compressed = ZLibEncoder().convert(utf8.encode(krc));
              final encrypted = Uint8List(compressed.length + 4);
              for (var i = 0; i < compressed.length; i++) {
                encrypted[i + 4] = compressed[i] ^ key[i % key.length];
              }
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(
                  jsonEncode({
                    'contenttype': 1,
                    'content': base64.encode(encrypted),
                  }),
                ),
              );
            }
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            );
          },
        );

        final provider = KugouMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(query: 'Hey Jude');
        expect(results, hasLength(1));
        expect(results.first.title, equals('Hey Jude'));
        expect(results.first.artist, equals('The Beatles'));
        expect(
          results.first.coverUrl,
          equals('https://imge.kugou.com/480/test.jpg'),
        );
        expect(results.first.year, equals('1970'));
        expect(results.first.source, equals('Kugou Music'));
        expect(results.first.lyrics, contains('[00:01.00]Hey Jude'));
        expect(results.first.wordLyrics, contains('<0,500>Hey '));
        expect(results.first.translatedLyrics, contains('Hey Jude translated'));
        expect(results.first.romanizedLyrics, contains('hey jood'));
      });

      test('SodaMetadataProvider parses result_groups and covers', () async {
        final searchFixture = {
          "status_code": 0,
          "result_groups": [
            {
              "tracks": [
                {
                  "id": "soda_track_1",
                  "name": "Soda Song",
                  "artists": [
                    {"name": "Soda Artist"},
                  ],
                  "album": {
                    "name": "Soda Album",
                    "url_cover": {
                      "urls": ["https://p1.music.douyin.com/"],
                      "uri": "tos-cn-i/12345",
                    },
                  },
                },
              ],
            },
          ],
        };

        final fakeClient = _FakeHttpClient(
          onGet: (url) => _FakeHttpClientResponse(
            statusCode: 200,
            bytes: utf8.encode(jsonEncode(searchFixture)),
          ),
        );

        final provider = SodaMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(query: 'Soda Song');
        expect(results, hasLength(1));
        expect(results.first.title, equals('Soda Song'));
        expect(results.first.artist, equals('Soda Artist'));
        expect(results.first.album, equals('Soda Album'));
        expect(results.first.coverUrl, contains('~c5_1400x1400.jpg'));
        expect(results.first.source, equals('Soda Music'));
      });

      test(
        'MusixmatchMetadataProvider parses track_list and cover art',
        () async {
          final searchFixture = {
            "message": {
              "header": {"status_code": 200},
              "body": {
                "track_list": [
                  {
                    "track": {
                      "track_id": 8812,
                      "track_name": "Yellow Submarine",
                      "artist_name": "The Beatles",
                      "album_name": "Revolver",
                      "album_coverart_800x800":
                          "http://s.mxmcdn.net/cover800.jpg",
                    },
                  },
                ],
              },
            },
          };

          final fakeClient = _FakeHttpClient(
            onGet: (url) => _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            ),
          );

          final provider = MusixmatchMetadataProvider(httpClient: fakeClient);
          final results = await provider.search(query: 'Yellow Submarine');
          expect(results, hasLength(1));
          expect(results.first.title, equals('Yellow Submarine'));
          expect(results.first.artist, equals('The Beatles'));
          expect(results.first.album, equals('Revolver'));
          expect(
            results.first.coverUrl,
            equals('https://s.mxmcdn.net/cover800.jpg'),
          );
          expect(results.first.source, equals('Musixmatch'));
        },
      );

      test(
        'PetitLyricsMetadataProvider search returns empty (lyrics-only service) and fetchLyrics decodes XML base64',
        () async {
          const xmlFixture = '''<?xml version="1.0" encoding="utf-8"?>
<response>
  <lyricsData>WzAwOjAwLjAwXVBsYWluIExpbmUgMQpbMDA6MDUuMDBdUGxhaW4gTGluZSAy</lyricsData>
</response>''';

          final fakeClient = _FakeHttpClient(
            onPost: (url, body) => _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(xmlFixture),
            ),
          );

          final provider = PetitLyricsMetadataProvider(httpClient: fakeClient);
          final searchResults = await provider.search(query: 'Any Song');
          expect(searchResults, isEmpty);

          final lyrics = await provider.fetchLyrics(
            title: 'Song Title',
            artist: 'Artist',
          );
          expect(lyrics, contains('Plain Line 1'));
          expect(lyrics, contains('Plain Line 2'));
        },
      );

      test(
        'Concurrent aggregation and failure isolation: throwing provider does not block others',
        () async {
          final okProvider = LrcShareMetadataProvider(
            httpClient: _FakeHttpClient(
              onGet: (_) => _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(
                  jsonEncode({
                    "code": 200,
                    "data": {
                      "items": [
                        {
                          "id": 1,
                          "title": "Resilient Track",
                          "artists": [
                            {"name": "Resilient Artist"},
                          ],
                        },
                      ],
                    },
                  }),
                ),
              ),
            ),
          );

          final failingProvider = SodaMetadataProvider(
            httpClient: _FakeHttpClient(
              onGet: (_) => throw Exception('Fatal network crash'),
            ),
          );

          final matcher = AudioTagMatcher(
            providers: [okProvider, failingProvider],
          );
          final results = await matcher.search(query: 'Resilient Track');

          expect(results, isNotEmpty);
          expect(results.first.title, equals('Resilient Track'));
          expect(results.first.source, equals('LrcShare'));
        },
      );

      test(
        'Candidate selection rights: user can apply any candidate cover or lyrics',
        () {
          final candidate = AudioMatchCandidate(
            id: 'cand_1',
            title: 'Test Song',
            artist: 'Test Artist',
            coverUrl: 'https://example.com/cover.jpg',
            lyrics: '[00:01.00]Hello world',
            source: 'Any Source',
            metadataProvenance: const ContentProvenance.openMetadata(),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'Any Source',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: '[00:01.00]Hello world',
              source: 'Any Source',
            ),
          );

          final selection = const MatchFieldSelection(
            applyCover: true,
            applyLyrics: true,
          );
          expect(selection.canApplyCover(candidate), isTrue);
          expect(selection.canApplyLyrics(candidate), isTrue);

          final existing = const AudioMetadata(
            path: 'test.mp3',
            fileSize: 1024,
            format: 'mp3',
          );
          final applied = selection.applyTo(
            existing,
            candidate,
            resolvedCoverBytes: Uint8List.fromList([1, 2, 3]),
          );

          expect(applied.title, equals('Test Song'));
          expect(applied.artist, equals('Test Artist'));
          expect(applied.lyrics, equals('[00:01.00]Hello world'));
          expect(applied.coverBytes, equals(Uint8List.fromList([1, 2, 3])));
        },
      );
    },
  );
}

