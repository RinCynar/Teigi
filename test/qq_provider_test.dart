import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/providers/qq_provider.dart';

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
  final FutureOr<HttpClientResponse> Function(Uri url)? onGet;

  _FakeHttpClient({this.onGet});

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
  group('QqMetadataProvider (Lyrico-Plugins Wire Port)', () {
    const searchFixture = {
      "code": 0,
      "data": {
        "song": {
          "list": [
            {
              "songid": 339328,
              "songmid": "004bEn504X4i8M",
              "songname": "Yesterday (Remastered 2009)",
              "albumid": 28073,
              "albummid": "002W20Zb3WNV8y",
              "albumname": "Help!",
              "pubtime": 1252425600,
              "singer": [
                {"id": 8215, "mid": "001gy2OU2BXAZ2", "name": "The Beatles"},
                {"id": 8216, "mid": "002abc", "name": "Paul McCartney"},
              ],
            },
          ],
        },
      },
    };

    const lyricFixture = {
      "retcode": 0,
      "code": 0,
      "lyric":
          "[00:00.00]Yesterday&#32;&#40;Remastered&#41;&#10;[00:05.71]Yesterday&#10;[00:08.77]All my troubles seemed so far away",
      "yrc": "[0,1000](0,500,0)Yesterday",
      "trans": "[00:00.00]昨日",
      "roma": "[00:00.00]zuo ri",
    };

    test(
      'parses song metadata, cover art URL, and unescaped lyrics correctly',
      () async {
        final fakeClient = _FakeHttpClient(
          onGet: (url) {
            if (url.path.contains('search_for_qq_cp')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(jsonEncode(searchFixture)),
              );
            }
            if (url.path.contains('fcg_query_lyric_new.fcg')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(jsonEncode(lyricFixture)),
              );
            }
            return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
          },
        );

        final provider = QqMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(
          query: 'Yesterday',
          artist: 'The Beatles',
        );

        expect(results, hasLength(1));
        final candidate = results.first;
        expect(candidate.id, equals('qq_004bEn504X4i8M'));
        expect(candidate.title, equals('Yesterday (Remastered 2009)'));
        expect(candidate.artist, equals('The Beatles / Paul McCartney'));
        expect(candidate.album, equals('Help!'));
        expect(candidate.albumArtist, equals('The Beatles'));
        expect(candidate.year, equals('2009'));
        expect(candidate.source, equals('QQ Music'));
        expect(candidate.coverUrl, contains('002W20Zb3WNV8y'));
        expect(candidate.hasCover, isTrue);
        expect(candidate.hasLyrics, isTrue);
        expect(candidate.lyrics, contains('Yesterday (Remastered)'));
        expect(
          candidate.lyrics,
          contains('All my troubles seemed so far away'),
        );
        expect(candidate.wordLyrics, contains('Yesterday'));
        expect(candidate.translatedLyrics, contains('昨日'));
        expect(candidate.romanizedLyrics, contains('zuo ri'));
        expect(candidate.coverPermission.isEligible, isTrue);
        expect(candidate.lyricsPermission.isEligible, isTrue);
      },
    );

    test(
      'handles empty results and network error responses gracefully',
      () async {
        final fakeClient = _FakeHttpClient(
          onGet: (url) =>
              _FakeHttpClientResponse(statusCode: 500, bytes: const []),
        );

        final provider = QqMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(query: 'Nonexistent');
        expect(results, isEmpty);
      },
    );

    test('handles malformed JSON gracefully', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) => _FakeHttpClientResponse(
          statusCode: 200,
          bytes: utf8.encode('Not valid JSON {{{'),
        ),
      );

      final provider = QqMetadataProvider(httpClient: fakeClient);
      final results = await provider.search(query: 'Yesterday');
      expect(results, isEmpty);
    });

    test('fetches binary cover bytes with Referer', () async {
      final fakeCover = Uint8List.fromList([
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        0x01,
        0x02,
      ]);
      final fakeClient = _FakeHttpClient(
        onGet: (url) =>
            _FakeHttpClientResponse(statusCode: 200, bytes: fakeCover),
      );

      final provider = QqMetadataProvider(httpClient: fakeClient);
      final bytes = await provider.fetchCoverBytes(
        'https://y.gtimg.cn/music/photo_new/cover.jpg',
      );
      expect(bytes, isNotNull);
      expect(bytes, equals(fakeCover));
    });
  });
}

