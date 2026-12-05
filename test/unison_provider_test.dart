import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/providers/unison_provider.dart';

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  final FutureOr<HttpClientResponse> Function() onResponse;
  _FakeHttpClientRequest({required this.onResponse});
  @override
  HttpHeaders get headers => _FakeHttpHeaders();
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
  group('UnisonMetadataProvider (Lyrico-Plugins Wire Port)', () {
    const searchFixture = {
      "success": true,
      "data": [
        {
          "id": 11264,
          "videoId": "e_v4Ad3rr2s",
          "song": "So Long To Yesterday",
          "artist": "Hollow Front",
          "album": "So Long To Yesterday"
        }
      ]
    };

    const lyricFixture = {
      "success": true,
      "data": {
        "id": 11264,
        "videoId": "e_v4Ad3rr2s",
        "lyrics": "Reflections show the same face\nIt feels like I am running in place"
      }
    };

    test('parses Unison search data and fetches lyrics', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) {
          if (url.path.contains('lyrics/search')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            );
          }
          if (url.path.contains('/lyrics') && url.queryParameters.containsKey('v')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(lyricFixture)),
            );
          }
          return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
        },
      );

      final provider = UnisonMetadataProvider(httpClient: fakeClient);
      final results = await provider.search(query: 'So Long To Yesterday');

      expect(results, hasLength(1));
      final candidate = results.first;
      expect(candidate.id, equals('unison_11264'));
      expect(candidate.title, equals('So Long To Yesterday'));
      expect(candidate.artist, equals('Hollow Front'));
      expect(candidate.source, equals('Unison'));
      expect(candidate.hasCover, isFalse);
      expect(candidate.hasLyrics, isTrue);
      expect(candidate.lyrics, contains('Reflections show the same face'));
      expect(candidate.lyricsPermission.isEligible, isTrue);
    });
  });
}
