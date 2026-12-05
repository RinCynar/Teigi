import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/providers/apple_provider.dart';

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
  group('AppleMetadataProvider (Lyrico-Plugins Wire Port via Apple Search API)', () {
    const searchFixture = {
      "resultCount": 1,
      "results": [
        {
          "trackId": 1441164805,
          "trackName": "Yesterday",
          "artistName": "The Beatles",
          "collectionName": "Help!",
          "trackNumber": 13,
          "releaseDate": "1965-08-06T07:00:00Z",
          "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Music122/cover/100x100bb.jpg"
        }
      ]
    };

    test('parses Apple Search API results and upgrades artwork to 1200x1200bb.jpg', () async {
      final fakeClient = _FakeHttpClient(
        onGet: (url) {
          if (url.path.contains('/search')) {
            return _FakeHttpClientResponse(
              statusCode: 200,
              bytes: utf8.encode(jsonEncode(searchFixture)),
            );
          }
          return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
        },
      );

      final provider = AppleMetadataProvider(httpClient: fakeClient);
      final results = await provider.search(query: 'Yesterday');

      expect(results, hasLength(1));
      final candidate = results.first;
      expect(candidate.id, equals('apple_1441164805'));
      expect(candidate.title, equals('Yesterday'));
      expect(candidate.artist, equals('The Beatles'));
      expect(candidate.album, equals('Help!'));
      expect(candidate.trackNumber, equals('13'));
      expect(candidate.year, equals('1965'));
      expect(candidate.source, equals('Apple Music'));
      expect(candidate.coverUrl, equals('https://is1-ssl.mzstatic.com/image/thumb/Music122/cover/1200x1200bb.jpg'));
      expect(candidate.hasCover, isTrue);
      expect(candidate.coverPermission.isEligible, isTrue);
    });

    test('fetches binary cover bytes for Apple Music artwork', () async {
      final fakeCover = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x33, 0x44]);
      final fakeClient = _FakeHttpClient(
        onGet: (url) => _FakeHttpClientResponse(statusCode: 200, bytes: fakeCover),
      );

      final provider = AppleMetadataProvider(httpClient: fakeClient);
      final bytes = await provider.fetchCoverBytes('https://is1-ssl.mzstatic.com/image/thumb/Music122/cover/1200x1200bb.jpg');
      expect(bytes, equals(fakeCover));
    });
  });
}
