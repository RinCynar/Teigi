import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/match/providers/lunabeat_provider.dart';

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
  group('LunaBeatMetadataProvider (Lyrico-Plugins Wire Port)', () {
    const songsFixture = {
      "revision": "2024-11-20",
      "songs": [
        {
          "id": "e57f168dfe4491bc",
          "title": "Drunkard Ah Q",
          "artists": ["Greeny Wu", "Stefanie Sun"],
          "album": "Mallarme's Tuesday",
          "path": "lyrics/e5/e57f168dfe4491bc.ttml",
        },
      ],
    };

    const ttmlFixture = '''<?xml version="1.0" encoding="utf-8"?>
<tt xmlns="http://www.w3.org/ns/ttml">
  <body>
    <div>
      <p begin="00:05.000" end="00:10.000">Drunkard line 1</p>
      <p begin="00:10.500" end="00:15.000">Drunkard line 2</p>
    </div>
  </body>
</tt>''';

    test(
      'searches songs index and parses TTML into synchronized LRC lines',
      () async {
        final fakeClient = _FakeHttpClient(
          onGet: (url) {
            if (url.path.contains('songs.json')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(jsonEncode(songsFixture)),
              );
            }
            if (url.path.contains('e57f168dfe4491bc.ttml')) {
              return _FakeHttpClientResponse(
                statusCode: 200,
                bytes: utf8.encode(ttmlFixture),
              );
            }
            return _FakeHttpClientResponse(statusCode: 404, bytes: const []);
          },
        );

        final provider = LunaBeatMetadataProvider(httpClient: fakeClient);
        final results = await provider.search(query: 'Drunkard Ah Q');

        expect(results, hasLength(1));
        final candidate = results.first;
        expect(candidate.id, equals('lunabeat_e57f168dfe4491bc'));
        expect(candidate.title, equals('Drunkard Ah Q'));
        expect(candidate.artist, equals('Greeny Wu / Stefanie Sun'));
        expect(candidate.source, equals('LunaBeat'));
        expect(candidate.hasLyrics, isTrue);
        expect(candidate.lyrics, contains('[00:05.000]Drunkard line 1'));
        expect(candidate.lyrics, contains('[00:10.500]Drunkard line 2'));
        expect(candidate.ttmlLyrics, contains('<p begin="00:05.000"'));
      },
    );
  });
}
