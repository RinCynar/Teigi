import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/providers/simpmusic_provider.dart';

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
  group('SimpMusicMetadataProvider (Lyrico-Plugins Wire Port)', () {
    const searchFixture = {
      "type": "success",
      "data": [
        {
          "id": "6885506e002341a7f2f7",
          "videoId": "DyIMeiHM8yQ",
          "songTitle": "Yesterday",
          "artistName": "The Beatles",
          "albumName": "Help!",
          "durationSeconds": 124
        }
      ],
      "success": true
    };

    const lyricFixture = {
      "type": "success",
      "data": [
        {
          "videoId": "DyIMeiHM8yQ",
          "syncedLyrics": "[00:05.00] Yesterday, all my troubles seemed so far away",
          "plainLyric": "Yesterday, all my troubles seemed so far away"
        }
      ],
      "success": true
    };

    test('parses SimpMusic search and extracts synced lyrics', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) {
          if (url.path.contains('/search')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            );
          }
          if (url.path.contains('DyIMeiHM8yQ')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(lyricFixture)),
            );
          }
          return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
        },
      );

      final provider = SimpMusicMetadataProvider(httpClient: fakeClient);
      final results = await provider.search(query: 'Yesterday');

      expect(results, hasLength(1));
      final candidate = results.first;
      expect(candidate.id, equals('simpmusic_6885506e002341a7f2f7'));
      expect(candidate.title, equals('Yesterday'));
      expect(candidate.artist, equals('The Beatles'));
      expect(candidate.source, equals('SimpMusic'));
      expect(candidate.hasLyrics, isTrue);
      expect(candidate.lyrics, contains('[00:05.00] Yesterday, all my troubles seemed so far away'));
    });
  });
}
