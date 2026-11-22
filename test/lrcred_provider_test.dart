import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/providers/lrcred_provider.dart';

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _headers = {};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _headers[name.toLowerCase()] = [value.toString()];
  }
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
    return Stream.value(bytes).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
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
  group('LrcRedMetadataProvider (Lyrico-Plugins Wire Port)', () {
    const searchFixture = {
      "hits": [
        {
          "isrc": "GBAYE0601477",
          "title": "Yesterday (2009 - Remaster)",
          "artist": "The Beatles",
          "album": "Help!",
          "year": 1965,
          "duration": 125.667,
          "cover": "https://lrc.red/s/GBAYE0601477.webp"
        }
      ]
    };

    const songFixture = {
      "title": "Yesterday (2009 - Remaster)",
      "lyrics": {
        "lines": [
          {"begin": 5.423, "text": "Yesterday"},
          {"begin": 8.515, "text": "All my troubles seemed so far away"}
        ]
      }
    };

    test('parses lrc.red hits and converts lines timestamps to LRC format', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) {
          if (url.path.contains('search.json')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            );
          }
          if (url.path.contains('.song.json')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(songFixture)),
            );
          }
          return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
        },
      );

      final provider = LrcRedMetadataProvider(httpClient: fakeClient);
      final results = await provider.search(query: 'Yesterday');

      expect(results, hasLength(1));
      final candidate = results.first;
      expect(candidate.id, equals('lrcred_GBAYE0601477'));
      expect(candidate.title, equals('Yesterday (2009 - Remaster)'));
      expect(candidate.artist, equals('The Beatles'));
      expect(candidate.album, equals('Help!'));
      expect(candidate.year, equals('1965'));
      expect(candidate.coverUrl, equals('https://lrc.red/s/GBAYE0601477.webp'));
      expect(candidate.hasCover, isTrue);
      expect(candidate.hasLyrics, isTrue);
      expect(candidate.lyrics, contains('[00:05.42]Yesterday'));
      expect(candidate.lyrics, contains('[00:08.52]All my troubles seemed so far away'));
      expect(candidate.source, equals('lrc.red'));
    });

    test('fetches binary cover bytes', () async {
      final fakeCover = Uint8List.fromList([0x52, 0x49, 0x46, 0x46]);
      final fakeClient = _FakeHttpClient(
        onGet: (url) => _FakeHttpClientResponse(statusCode: 200, bytes: fakeCover),
      );

      final provider = LrcRedMetadataProvider(httpClient: fakeClient);
      final bytes = await provider.fetchCoverBytes('https://lrc.red/s/GBAYE0601477.webp');
      expect(bytes, equals(fakeCover));
    });
  });
}
