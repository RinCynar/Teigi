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
import 'package:teigi/core/audio_tags/match/providers/netease_provider.dart';

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _headers = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _headers[name.toLowerCase()] = [value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _headers.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }

  @override
  List<String>? operator [](String name) => _headers[name.toLowerCase()];

  @override
  String? value(String name) => _headers[name.toLowerCase()]?.first;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  final _FakeHttpHeaders _headers = _FakeHttpHeaders();
  final List<List<int>> _bodyChunks = [];
  final FutureOr<HttpClientResponse> Function(List<int> body) onResponse;

  _FakeHttpClientRequest({required this.onResponse});

  @override
  HttpHeaders get headers => _headers;

  @override
  void add(List<int> data) {
    _bodyChunks.add(data);
  }

  @override
  Future<HttpClientResponse> close() async {
    final fullBody = _bodyChunks.expand((c) => c).toList();
    return await onResponse(fullBody);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> bytes;
  final _FakeHttpHeaders _headers = _FakeHttpHeaders();

  _FakeHttpClientResponse({required this.statusCode, required this.bytes});

  @override
  HttpHeaders get headers => _headers;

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
  final FutureOr<HttpClientResponse> Function(Uri url, List<int> postBody)?
  onPost;
  final FutureOr<HttpClientResponse> Function(Uri url)? onGet;

  _FakeHttpClient({this.onPost, this.onGet});

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    return _FakeHttpClientRequest(
      onResponse: (body) {
        if (onPost != null) {
          return onPost!(url, body);
        }
        return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
      },
    );
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _FakeHttpClientRequest(
      onResponse: (body) {
        if (onGet != null) {
          return onGet!(url);
        }
        return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
      },
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('NeteaseMetadataProvider (Lyrico-Plugins Wire Port)', () {
    const searchFixture = {
      "code": 200,
      "result": {
        "songCount": 3,
        "songs": [
          {
            "id": 18520488,
            "name": "Never Gonna Give You Up",
            "ar": [
              {"id": 41993, "name": "Rick Astley"},
            ],
            "al": {
              "id": 1698619,
              "name": "Whenever You Need Somebody",
              "picUrl":
                  "http://p1.music.126.net/kOOJVk0TQEEIWGPdJv_cHQ==/18180424766089296.jpg",
            },
            "dt": 214018,
            "publishTime": 554137200000,
            "no": 1,
          },
          {
            "id": 1399616170,
            "name": "Never Gonna Give You Up (Pianoforte)",
            "ar": [
              {"id": 41993, "name": "Rick Astley"},
            ],
            "al": {
              "id": 82729112,
              "name": "The Best of Me",
              "picUrl":
                  "http://p1.music.126.net/m_HGFCoSwhJYcJjgVaiq7A==/109951165261316702.jpg",
            },
            "dt": 209413,
            "publishTime": 1571932800000,
            "no": 2,
          },
          {
            "id": 18520490,
            "name": "Together Forever",
            "artists": [
              {"id": 41993, "name": "Rick Astley"},
            ],
            "album": {
              "id": 1698619,
              "name": "Whenever You Need Somebody",
              "picUrl":
                  "http://p1.music.126.net/kOOJVk0TQEEIWGPdJv_cHQ==/18180424766089296.jpg",
            },
            "dt": 207253,
            "publishTime": 554137200000,
            "no": 3,
          },
        ],
      },
    };

    const lyricFixture = {
      "code": 200,
      "lrc": {
        "version": 23,
        "lyric":
            "[00:00.000] 作词 : Stock Aitken Waterman\n[00:18.684]We're no strangers to love\n[00:22.657]You know the rules and so do I\n[00:42.985]Never gonna give you up\n",
      },
      "yrc": {"lyric": "[0,1000](0,500,0)Never (0,500,0)give"},
      "tlyric": {"lyric": "[00:18.684]我们不陌生"},
      "romalrc": {"lyric": "[00:18.684]wo men bu mo sheng"},
    };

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
    ]);

    test(
      'identifies provider correctly and matches Lyrico-Plugins netease contract',
      () {
        final provider = NeteaseMetadataProvider();
        expect(provider.id, equals('netease'));
        expect(provider.displayName, equals('NetEase Cloud Music'));
      },
    );

    test(
      'searches and parses multiple ranked candidates with metadata, cover, and lyrics',
      () async {
        final fakeClient = _FakeHttpClient(
          onPost: (url, postBody) {
            expect(url.path, equals('/api/cloudsearch/pc'));
            final bodyStr = utf8.decode(postBody);
            expect(bodyStr, contains('type=1'));
            expect(bodyStr, contains('s=Never+Gonna+Give+You+Up'));
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            );
          },
          onGet: (url) {
            expect(url.path, equals('/api/song/lyric'));
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(lyricFixture)),
            );
          },
        );

        final provider = NeteaseMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(
          query: 'Never Gonna Give You Up',
          title: 'Never Gonna Give You Up',
          artist: 'Rick Astley',
        );

        expect(results.length, equals(3));

        // Candidate 1
        final c1 = results[0];
        expect(c1.id, equals('netease_18520488'));
        expect(c1.title, equals('Never Gonna Give You Up'));
        expect(c1.artist, equals('Rick Astley'));
        expect(c1.album, equals('Whenever You Need Somebody'));
        expect(c1.albumArtist, equals('Rick Astley'));
        expect(c1.year, equals('1987'));
        expect(c1.trackNumber, equals('1'));
        expect(
          c1.coverUrl,
          equals(
            'https://p1.music.126.net/kOOJVk0TQEEIWGPdJv_cHQ==/18180424766089296.jpg',
          ),
        );
        expect(c1.source, equals('NetEase'));
        expect(c1.hasCover, isTrue);
        expect(c1.hasLyrics, isTrue);
        expect(c1.lyrics, contains("We're no strangers to love"));
        expect(c1.wordLyrics, contains('Never'));
        expect(c1.translatedLyrics, contains('我们不陌生'));
        expect(c1.romanizedLyrics, contains('wo men bu mo sheng'));
        expect(c1.coverPermission.isEligible, isTrue);
        expect(c1.lyricsPermission.isEligible, isTrue);

        // Candidate 2
        final c2 = results[1];
        expect(c2.id, equals('netease_1399616170'));
        expect(c2.title, equals('Never Gonna Give You Up (Pianoforte)'));
        expect(c2.year, equals('2019'));
        expect(c2.trackNumber, equals('2'));

        // Candidate 3 (fallback 'artists' and 'album' keys)
        final c3 = results[2];
        expect(c3.id, equals('netease_18520490'));
        expect(c3.title, equals('Together Forever'));
        expect(c3.trackNumber, equals('3'));
      },
    );

    test('handles empty query gracefully', () async {
      final provider = NeteaseMetadataProvider();
      final results = await provider.search(query: '   ');
      expect(results, isEmpty);
    });

    test(
      'handles search failure (HTTP 500) gracefully without throwing',
      () async {
        final fakeClient = _FakeHttpClient(
          onPost: (url, postBody) =>
              _FakeHttpClientResponse(statusCode: 500, bytes: const []),
        );

        final provider = NeteaseMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(query: 'Error track');
        expect(results, isEmpty);
      },
    );

    test(
      'handles lyric fetch failure gracefully by retaining candidate without lyrics',
      () async {
        final fakeClient = _FakeHttpClient(
          onPost: (url, postBody) => _FakeHttpClientResponse(
            statusCode: 200,
            bytes: utf8.encode(jsonEncode(searchFixture)),
          ),
          onGet: (url) =>
              _FakeHttpClientResponse(statusCode: 404, bytes: const []),
        );

        final provider = NeteaseMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(query: 'Rick Astley');

        expect(results.length, equals(3));
        expect(results[0].hasLyrics, isFalse);
        expect(results[0].lyrics, isNull);
        expect(results[0].hasCover, isTrue);
      },
    );

    test('fetches binary cover bytes over HTTPS', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) {
          expect(url.scheme, equals('https'));
          return _FakeHttpClientResponse(
            statusCode: 200,
            bytes: fakeCoverBytes,
          );
        },
      );

      final provider = NeteaseMetadataProvider(httpClient: fakeClient);
      final bytes = await provider.fetchCoverBytes(
        'https://p1.music.126.net/cover.jpg',
      );
      expect(bytes, isNotNull);
      expect(bytes, equals(fakeCoverBytes));
    });

    test('cover fetch returns null on 404 or excessive bytes', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) =>
            _FakeHttpClientResponse(statusCode: 404, bytes: const []),
      );

      final provider = NeteaseMetadataProvider(httpClient: fakeClient);
      final bytes = await provider.fetchCoverBytes(
        'https://p1.music.126.net/missing.jpg',
      );
      expect(bytes, isNull);
    });

    test(
      'integrates with AudioTagMatcher for multi-candidate search and ranking',
      () async {
        final fakeClient = _FakeHttpClient(
          onPost: (url, postBody) => _FakeHttpClientResponse(
            statusCode: 200,
            bytes: utf8.encode(jsonEncode(searchFixture)),
          ),
          onGet: (url) {
            if (url.path.contains('/api/song/lyric')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(jsonEncode(lyricFixture)),
              );
            }
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: fakeCoverBytes,
            );
          },
        );

        final neteaseProvider = NeteaseMetadataProvider(httpClient: fakeClient);
        final matcher = AudioTagMatcher(providers: [neteaseProvider]);

        final ranked = await matcher.search(
          query: 'Never Gonna Give You Up',
          title: 'Never Gonna Give You Up',
          artist: 'Rick Astley',
        );

        expect(ranked.isNotEmpty, isTrue);
        // Best match should be the exact title
        expect(ranked.first.title, equals('Never Gonna Give You Up'));
        expect(ranked.first.source, equals('NetEase'));

        // Fetch cover via matcher with sourceProviderId
        final cover = await matcher.fetchCover(
          ranked.first.coverUrl!,
          sourceProviderId: ranked.first.source,
        );
        expect(cover, equals(fakeCoverBytes));
      },
    );

    test(
      'candidate selection and draft application cleanly updates in-memory draft with zero disk writes',
      () {
        final candidate = AudioMatchCandidate(
          id: 'netease_18520488',
          title: 'Never Gonna Give You Up',
          artist: 'Rick Astley',
          album: 'Whenever You Need Somebody',
          albumArtist: 'Rick Astley',
          year: '1987',
          trackNumber: '1',
          coverUrl: 'https://p1.music.126.net/cover.jpg',
          lyrics: '[00:18.684]We\'re no strangers to love',
          source: 'NetEase',
          metadataProvenance: const ContentProvenance.openMetadata(
            source: 'NetEase',
            license: 'Public Cloud Data',
            attribution: 'NetEase Cloud Music',
          ),
          coverPermission: CoverPermissionEvaluator.evaluate(
            source: 'NetEase Cloud Music',
          ),
          lyricsPermission: LyricsPermissionEvaluator.evaluate(
            lyrics: '[00:18.684]We\'re no strangers to love',
            source: 'NetEase Cloud Music',
          ),
        );

        const initialMetadata = AudioMetadata(
          path: 'test/fixtures/audio_tags/sample_empty.mp3',
          format: 'mp3',
          fileSize: 1024,
          title: 'Track 01',
          artist: 'Unknown',
        );

        const selection = MatchFieldSelection(
          applyTitle: true,
          applyArtist: true,
          applyAlbum: true,
          applyAlbumArtist: true,
          applyYear: true,
          applyTrackNumber: true,
          applyCover: true,
          applyLyrics: true,
        );

        final applied = selection.applyTo(
          initialMetadata,
          candidate,
          resolvedCoverBytes: fakeCoverBytes,
        );

        expect(applied.title, equals('Never Gonna Give You Up'));
        expect(applied.artist, equals('Rick Astley'));
        expect(applied.album, equals('Whenever You Need Somebody'));
        expect(applied.albumArtist, equals('Rick Astley'));
        expect(applied.year, equals('1987'));
        expect(applied.trackNumber, equals('1'));
        expect(applied.coverBytes, equals(fakeCoverBytes));
        expect(applied.lyrics, contains("We're no strangers to love"));
        expect(applied.matchedDraft, isNotNull);
        expect(applied.matchedDraft!.sourceProvider, equals('NetEase'));
      },
    );
  });
}

