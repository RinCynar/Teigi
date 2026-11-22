import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata, cover art, and lyrics provider querying Kugou Music.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/kugou
/// Manifest: com.kugou.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Search wire endpoint: `https://complexsearch.kugou.com/v2/search/song`
///   (see kugou/source.js: searchSongs, lines 60-70)
/// - Parameter MD5 signing: (see kugou/lib/01_http_sign.js: signParams, lines 16-36)
/// - Song mapping: (see kugou/source.js: mapSong, lines 1-35)
/// - Cover art URL: `Image` replacing `{size}` with `480`
class KugouMetadataProvider implements AudioMetadataProvider {
  static const _salt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  static const _userAgent = 'Android14-1070-11070-201-0-SearchSong-wifi';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _searchBaseUrl;
  final String _lyricsBaseUrl;

  KugouMetadataProvider({
    HttpClient? httpClient,
    String? searchBaseUrl,
    String? lyricsBaseUrl,
  }) : _httpClient = httpClient ?? HttpClient(),
       _searchBaseUrl = searchBaseUrl ?? 'https://complexsearch.kugou.com',
       _lyricsBaseUrl = lyricsBaseUrl ?? 'https://lyrics.kugou.com';

  @override
  String get id => 'kugou';

  @override
  String get displayName => 'Kugou Music';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    final effectiveQuery = (title != null && title.trim().isNotEmpty)
        ? (artist != null && artist.trim().isNotEmpty
              ? '${title.trim()} ${artist.trim()}'
              : title.trim())
        : query.trim();

    if (effectiveQuery.isEmpty) {
      return const [];
    }

    try {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final params = <String, String>{
        'appid': '3116',
        'clienttime': nowSec.toString(),
        'clientver': '11070',
        'dfid': '-',
        'iscorrection': '1',
        'keyword': effectiveQuery,
        'mid': '12345678',
        'page': '1',
        'pagesize': '10',
        'platform': 'AndroidFilter',
        'token': '',
        'userid': '0',
        'uuid': '-',
      };

      // Upstream signParams: MD5(SALT + sorted(key=value) + SALT)
      final sortedKeys = params.keys.toList()..sort();
      final sortedBuffer = StringBuffer(_salt);
      for (final key in sortedKeys) {
        sortedBuffer.write('$key=${params[key]}');
      }
      sortedBuffer.write(_salt);
      final signature = _computeMd5(sortedBuffer.toString());
      params['signature'] = signature;

      final queryString = params.entries
          .map(
            (e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
          )
          .join('&');

      final cleanBase = _searchBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$cleanBase/v2/search/song?$queryString');
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('x-router', 'complexsearch.kugou.com');
      request.headers.set('Accept', 'application/json');

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) {
        return const [];
      }

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > _maxJsonBytes) break;
      }

      final jsonStr = utf8.decode(bytesBuilder.toBytes(), allowMalformed: true);
      final root = json.decode(jsonStr) as Map<String, dynamic>?;
      if (root == null) return const [];

      final errorCode = root['error_code'];
      if (errorCode != null && errorCode != 0 && errorCode != '0') {
        return const [];
      }

      final dataObj = root['data'] as Map<String, dynamic>?;
      if (dataObj == null) return const [];

      final lists = dataObj['lists'] as List<dynamic>?;
      if (lists == null || lists.isEmpty) return const [];

      final lyricResults = await Future.wait(
        lists.map(
          (item) => item is Map<String, dynamic>
              ? _fetchLyrics(item)
              : Future<_KugouLyrics?>.value(null),
        ),
      );
      final results = <AudioMatchCandidate>[];
      for (var index = 0; index < lists.length; index++) {
        final item = lists[index];
        if (item is! Map<String, dynamic>) continue;
        final lyrics = lyricResults[index];
        final songId =
            item['ID']?.toString() ?? item['FileHash']?.toString() ?? '';
        final songTitle = item['SongName'] as String? ?? '';
        if (songId.isEmpty || songTitle.isEmpty) continue;

        final singers = item['Singers'] as List<dynamic>? ?? const [];
        final singerNames = <String>[];
        for (final s in singers) {
          if (s is Map<String, dynamic>) {
            final name = s['name'] ?? s['Name'];
            if (name != null && name.toString().trim().isNotEmpty) {
              singerNames.add(name.toString().trim());
            }
          }
        }
        final artistText = singerNames.isNotEmpty
            ? singerNames.join(' / ')
            : null;
        final albumText = item['AlbumName'] as String?;
        final rawImage = item['Image'] as String?;
        String? coverUrl;
        if (rawImage != null && rawImage.isNotEmpty) {
          coverUrl = rawImage
              .replaceAll('{size}', '480')
              .replaceFirst('http://', 'https://');
        }

        final publishDate = item['PublishDate'] as String?;
        String? year;
        if (publishDate != null && publishDate.length >= 4) {
          year = publishDate.substring(0, 4);
        }

        results.add(
          AudioMatchCandidate(
            id: 'kugou_$songId',
            title: songTitle,
            artist: artistText,
            album: albumText,
            albumArtist: artistText,
            year: year,
            coverUrl: coverUrl,
            lyrics: lyrics?.line,
            wordLyrics: lyrics?.word,
            translatedLyrics: lyrics?.translation,
            romanizedLyrics: lyrics?.romanization,
            source: 'Kugou Music',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'Kugou Music',
              license: 'Public Cloud Data',
              attribution: 'Kugou Music (Lyrico-Plugins ported wire)',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'Kugou Music',
            ),
            lyricsPermission: const ContentProvenance.ineligible(
              source: 'Kugou Music',
              license: 'None',
              ineligibilityReason:
                  'Kugou lyrics wire requires mobile validation',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<_KugouLyrics?> _fetchLyrics(Map<String, dynamic> song) async {
    final hash = song['FileHash']?.toString() ?? '';
    if (hash.isEmpty) return null;
    final songId = song['ID']?.toString() ?? '';
    final duration =
        ((num.tryParse(song['Duration']?.toString() ?? '') ?? 0) * 1000)
            .round();
    final artist = _artistName(song['Singers']);
    final title = song['SongName']?.toString() ?? '';
    try {
      final search = await _fetchJson(
        _signedUri('/v1/search', <String, String>{
          'album_audio_id': songId,
          'duration': duration.toString(),
          'hash': hash,
          'keyword': '$artist - $title',
          'lrctxt': '1',
          'man': 'no',
        }),
      );
      final candidates = search?['candidates'] as List<dynamic>?;
      if (candidates == null ||
          candidates.isEmpty ||
          candidates.first is! Map<String, dynamic>) {
        return null;
      }
      final lyricCandidate = candidates.first as Map<String, dynamic>;
      final download = await _fetchJson(
        _signedUri('/download', <String, String>{
          'accesskey': lyricCandidate['accesskey']?.toString() ?? '',
          'charset': 'utf8',
          'client': 'mobi',
          'fmt': 'krc',
          'id': lyricCandidate['id']?.toString() ?? '',
          'ver': '1',
        }),
      );
      final content = download?['content']?.toString() ?? '';
      if (content.isEmpty) return null;
      final contentType =
          int.tryParse(download?['contenttype']?.toString() ?? '') ?? 0;
      final source = contentType == 2
          ? utf8.decode(base64.decode(content), allowMalformed: true)
          : _decryptKrc(content);
      return _parseKrc(source);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchJson(Uri uri) async {
    final request = await _httpClient.getUrl(uri).timeout(_timeout);
    request.headers.set('User-Agent', _userAgent);
    request.headers.set('Accept', 'application/json');
    final response = await request.close().timeout(_timeout);
    if (response.statusCode != 200) return null;
    final builder = BytesBuilder();
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > _maxJsonBytes) return null;
    }
    return json.decode(utf8.decode(builder.toBytes(), allowMalformed: true))
        as Map<String, dynamic>?;
  }

  Uri _signedUri(String path, Map<String, String> params) {
    final keys = params.keys.toList()..sort();
    final source = StringBuffer(_salt);
    for (final key in keys) {
      source.write('$key=${params[key]}');
    }
    source.write(_salt);
    final query = <String, String>{
      ...params,
      'signature': _computeMd5(source.toString()),
    };
    final base = _lyricsBaseUrl.replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$base$path').replace(queryParameters: query);
  }

  static String _artistName(dynamic singers) {
    if (singers is! List) return '';
    return singers
        .whereType<Map<String, dynamic>>()
        .map(
          (singer) =>
              (singer['name'] ?? singer['Name'] ?? '').toString().trim(),
        )
        .where((name) => name.isNotEmpty)
        .join(' / ');
  }

  static String _decryptKrc(String content) {
    const key = <int>[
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
    final encoded = base64.decode(content);
    if (encoded.length <= 4) return '';
    final decrypted = Uint8List(encoded.length - 4);
    for (var i = 4; i < encoded.length; i++) {
      decrypted[i - 4] = encoded[i] ^ key[(i - 4) % key.length];
    }
    return utf8.decode(ZLibDecoder().convert(decrypted), allowMalformed: true);
  }

  static _KugouLyrics? _parseKrc(String source) {
    final lines = <_KugouLine>[];
    String? languageTag;
    for (final raw in source.split(RegExp(r'\r?\n'))) {
      final language = RegExp(r'^\[language:([^\]]+)\]$').firstMatch(raw);
      if (language != null) {
        languageTag = language.group(1);
        continue;
      }
      final match = RegExp(r'^\[(\d+),(\d+)\](.*)$').firstMatch(raw);
      if (match == null) continue;
      final start = int.parse(match[1]!);
      final duration = int.parse(match[2]!);
      final content = match[3]!;
      final plain = content.replaceAll(RegExp(r'<\d+,\d+,\d+>'), '');
      final enhanced = content.replaceAllMapped(
        RegExp(r'<(\d+),(\d+),\d+>'),
        (tag) => '<${tag[1]},${tag[2]}>',
      );
      lines.add(_KugouLine(start, duration, plain, enhanced));
    }
    if (lines.isEmpty) return null;
    final translations = <String>[];
    final romanizations = <String>[];
    if (languageTag != null) {
      try {
        final root =
            json.decode(utf8.decode(base64.decode(languageTag)))
                as Map<String, dynamic>;
        final items = root['content'] as List<dynamic>? ?? const [];
        for (final item in items) {
          if (item is! Map<String, dynamic>) continue;
          final content = item['lyricContent'] as List<dynamic>? ?? const [];
          for (var i = 0; i < lines.length && i < content.length; i++) {
            final value = content[i];
            final text = value is List
                ? value
                      .map((part) => part.toString().trim())
                      .where((part) => part.isNotEmpty)
                      .join(' ')
                : value.toString().trim();
            if (text.isEmpty) continue;
            final timedText = '[${lines[i].timestamp}]$text';
            if (item['type'] == 1 || item['type'] == '1') {
              translations.add(timedText);
            }
            if (item['type'] == 0 || item['type'] == '0') {
              romanizations.add(timedText);
            }
          }
        }
      } catch (_) {}
    }
    return _KugouLyrics(
      line: lines.map((line) => '[${line.timestamp}]${line.plain}').join('\n'),
      word: lines
          .map((line) => '[${line.start},${line.duration}]${line.enhanced}')
          .join('\n'),
      translation: translations.isEmpty ? null : translations.join('\n'),
      romanization: romanizations.isEmpty ? null : romanizations.join('\n'),
    );
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async {
    try {
      final uri = Uri.parse(coverUrl);
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) return null;

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > _maxCoverBytes) return null;
      }

      return bytesBuilder.toBytes();
    } catch (_) {
      return null;
    }
  }

  static String _computeMd5(String input) {
    final bytes = utf8.encode(input);
    final bitLen = bytes.length * 8;
    final padLen = (bytes.length % 64 < 56)
        ? (56 - bytes.length % 64)
        : (120 - bytes.length % 64);
    final padded = Uint8List(bytes.length + padLen + 8);
    padded.setRange(0, bytes.length, bytes);
    padded[bytes.length] = 0x80;
    for (var i = 0; i < 8; i++) {
      padded[bytes.length + padLen + i] = (bitLen >> (i * 8)) & 0xFF;
    }

    var a0 = 0x67452301;
    var b0 = 0xEFCDAB89;
    var c0 = 0x98BADCFE;
    var d0 = 0x10325476;

    const k = [
      0xd76aa478,
      0xe8c7b756,
      0x242070db,
      0xc1bdceee,
      0xf57c0faf,
      0x4787c62a,
      0xa8304613,
      0xfd469501,
      0x698098d8,
      0x8b44f7af,
      0xffff5bb1,
      0x895cd7be,
      0x6b901122,
      0xfd987193,
      0xa679438e,
      0x49b40821,
      0xf61e2562,
      0xc040b340,
      0x265e5a51,
      0xe9b6c7aa,
      0xd62f105d,
      0x02441453,
      0xd8a1e681,
      0xe7d3fbc8,
      0x21e1cde6,
      0xc33707d6,
      0xf4d50d87,
      0x455a14ed,
      0xa9e3e905,
      0xfcefa3f8,
      0x676f02d9,
      0x8d2a4c8a,
      0xfffa3942,
      0x8771f681,
      0x6d9d6122,
      0xfde5380c,
      0xa4beea44,
      0x4bdecfa9,
      0xf6bb4b60,
      0xbebfbc70,
      0x289b7ec6,
      0xeaa127fa,
      0xd4ef3085,
      0x04881d05,
      0xd9d4d039,
      0xe6db99e5,
      0x1fa27cf8,
      0xc4ac5665,
      0xf4292244,
      0x432aff97,
      0xab9423a7,
      0xfc93a039,
      0x655b59c3,
      0x8f0ccc92,
      0xffeff47d,
      0x85845dd1,
      0x6fa87e4f,
      0xfe2ce6e0,
      0xa3014314,
      0x4e0811a1,
      0xf7537e82,
      0xbd3af235,
      0x2ad7d2bb,
      0xeb86d391,
    ];

    const s = [
      7,
      12,
      17,
      22,
      7,
      12,
      17,
      22,
      7,
      12,
      17,
      22,
      7,
      12,
      17,
      22,
      5,
      9,
      14,
      20,
      5,
      9,
      14,
      20,
      5,
      9,
      14,
      20,
      5,
      9,
      14,
      20,
      4,
      11,
      16,
      23,
      4,
      11,
      16,
      23,
      4,
      11,
      16,
      23,
      4,
      11,
      16,
      23,
      6,
      10,
      15,
      21,
      6,
      10,
      15,
      21,
      6,
      10,
      15,
      21,
      6,
      10,
      15,
      21,
    ];

    for (var chunkStart = 0; chunkStart < padded.length; chunkStart += 64) {
      final m = List<int>.generate(16, (i) {
        final o = chunkStart + i * 4;
        return (padded[o] |
                (padded[o + 1] << 8) |
                (padded[o + 2] << 16) |
                (padded[o + 3] << 24)) &
            0xFFFFFFFF;
      });

      var a = a0;
      var b = b0;
      var c = c0;
      var d = d0;

      for (var i = 0; i < 64; i++) {
        int f, g;
        if (i < 16) {
          f = (b & c) | ((~b) & d);
          g = i;
        } else if (i < 32) {
          f = (d & b) | ((~d) & c);
          g = (5 * i + 1) % 16;
        } else if (i < 48) {
          f = b ^ c ^ d;
          g = (3 * i + 5) % 16;
        } else {
          f = c ^ (b | (~d));
          g = (7 * i) % 16;
        }

        final temp = d;
        d = c;
        c = b;
        final sum = (a + f + k[i] + m[g]) & 0xFFFFFFFF;
        final rot = ((sum << s[i]) | (sum >>> (32 - s[i]))) & 0xFFFFFFFF;
        b = (b + rot) & 0xFFFFFFFF;
        a = temp;
      }

      a0 = (a0 + a) & 0xFFFFFFFF;
      b0 = (b0 + b) & 0xFFFFFFFF;
      c0 = (c0 + c) & 0xFFFFFFFF;
      d0 = (d0 + d) & 0xFFFFFFFF;
    }

    String hex32(int val) {
      final b = [
        val & 0xFF,
        (val >> 8) & 0xFF,
        (val >> 16) & 0xFF,
        (val >> 24) & 0xFF,
      ];
      return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    }

    return '${hex32(a0)}${hex32(b0)}${hex32(c0)}${hex32(d0)}';
  }
}

class _KugouLine {
  final int start;
  final int duration;
  final String plain;
  final String enhanced;

  const _KugouLine(this.start, this.duration, this.plain, this.enhanced);

  String get timestamp {
    final totalSeconds = start / 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds - minutes * 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toStringAsFixed(2).padLeft(5, '0')}';
  }
}

class _KugouLyrics {
  final String line;
  final String word;
  final String? translation;
  final String? romanization;

  const _KugouLyrics({
    required this.line,
    required this.word,
    this.translation,
    this.romanization,
  });
}

