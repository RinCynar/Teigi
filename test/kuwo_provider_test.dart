import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/providers/kuwo_provider.dart';

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _headers = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _headers[name.toLowerCase()] = [value.toString()];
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
  final FutureOr<HttpClientResponse> Function() onResponse;

  _FakeHttpClientRequest({required this.onResponse});

  @override
  HttpHeaders get headers => _headers;

  @override
  Future<HttpClientResponse> close() async => await onResponse();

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
      onResponse: () {
        if (onGet != null) return onGet!(url);
        return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
      },
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('KuwoMetadataProvider (Lyrico-Plugins Wire Port)', () {
    const searchFixture = {
      "TOTAL": "1",
      "abslist": [
        {
          "DC_TARGETID": "63015182",
          "SONGNAME": "Yesterday",
          "ARTIST": "The Beatles&Paul McCartney",
          "AARTIST": "The Beatles",
          "ALBUM": "Help!",
          "web_albumpic_short": "120/s4s11/14/1088965905.jpg",
          "DURATION": "125"
        }
      ]
    };

    const lyricFixture = {
      "status": 200,
      "data": {
        "lrclist": [
          {"time": "0.0", "lineLyric": "Yesterday - The Beatles"},
          {"time": "5.71", "lineLyric": "Yesterday"},
          {"time": "8.77", "lineLyric": "All my troubles seemed so far away"}
        ]
      }
    };

    test('parses Kuwo search abslist, 500px cover URL, and mobile lyrics', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) {
          if (url.path.contains('r.s')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            );
          }
          if (url.path.contains('songinfoandlrc')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(lyricFixture)),
            );
          }
          return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
        },
      );

      final provider = KuwoMetadataProvider(httpClient: fakeClient);
      final results = await provider.search(query: 'Yesterday', artist: 'The Beatles');

      expect(results, hasLength(1));
      final candidate = results.first;
      expect(candidate.id, equals('kuwo_63015182'));
      expect(candidate.title, equals('Yesterday'));
      expect(candidate.artist, equals('The Beatles / Paul McCartney'));
      expect(candidate.album, equals('Help!'));
      expect(candidate.albumArtist, equals('The Beatles'));
      expect(candidate.source, equals('Kuwo Music'));
      expect(candidate.coverUrl, equals('https://img1.kuwo.cn/star/albumcover/500/s4s11/14/1088965905.jpg'));
      expect(candidate.hasCover, isTrue);
      expect(candidate.hasLyrics, isTrue);
      expect(candidate.lyrics, contains('[00:00.00]Yesterday - The Beatles'));
      expect(candidate.lyrics, contains('[00:05.71]Yesterday'));
    });

    test('handles single-quoted pseudo-JSON responses from Kuwo r.s', () async {
      const pseudoJson = "{'abslist':[{'DC_TARGETID':'12345','SONGNAME':'Hey Jude','ARTIST':'The Beatles'}]}";
      final fakeClient = _FakeHttpClient(
        onGet: (url) => _FakeHttpClientResponse(
          statusCode: 200,
          bytes: utf8.encode(pseudoJson),
        ),
      );

      final provider = KuwoMetadataProvider(httpClient: fakeClient);
      final results = await provider.search(query: 'Hey Jude');

      expect(results, hasLength(1));
      expect(results.first.title, equals('Hey Jude'));
      expect(results.first.artist, equals('The Beatles'));
    });

    test('fetches binary cover bytes', () async {
      final fakeCover = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x11, 0x22]);
      final fakeClient = _FakeHttpClient(
        onGet: (url) => _FakeHttpClientResponse(statusCode: 200, bytes: fakeCover),
      );

      final provider = KuwoMetadataProvider(httpClient: fakeClient);
      final bytes = await provider.fetchCoverBytes('https://img1.kuwo.cn/star/albumcover/500/cover.jpg');
      expect(bytes, equals(fakeCover));
    });
  });
}
