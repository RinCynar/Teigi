import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart lyrics provider querying PetitLyrics.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/petitlyrics
/// Manifest: com.petitlyrics.source (capabilities: getLyrics).
/// Upstream note: PetitLyrics is an upstream lyrics-only service (no searchSongs capability).
/// - Wire endpoint: `https://p0.petitlyrics.com/api/GetPetitLyricsData.php`
///   (see petitlyrics/source.js: PETIT_API, lines 1-15)
class PetitLyricsMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'PetitLyrics/2.8.0 (Android)';
  static const _maxBytes = 1024 * 1024; // 1MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  PetitLyricsMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://p0.petitlyrics.com';

  @override
  String get id => 'petitlyrics';

  @override
  String get displayName => 'PetitLyrics';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    // PetitLyrics upstream only supports getLyrics; searchSongs returns empty
    return const [];
  }

  /// Fetches lyrics for song title and artist from PetitLyrics API.
  Future<String?> fetchLyrics({required String title, String? artist}) async {
    if (title.trim().isEmpty) return null;
    try {
      final cleanBase = _baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$cleanBase/api/GetPetitLyricsData.php');
      final request = await _httpClient.postUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set(
        'Content-Type',
        'application/x-www-form-urlencoded; charset=utf-8',
      );

      final formBody =
          'title=${Uri.encodeQueryComponent(title.trim())}&artist=${Uri.encodeQueryComponent(artist?.trim() ?? '')}&terminalType=10';
      request.add(utf8.encode(formBody));

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) return null;

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > _maxBytes) break;
      }

      final xml = utf8.decode(bytesBuilder.toBytes(), allowMalformed: true);
      final lyricsMatch = RegExp(r'<lyricsData>([^<]+)</lyricsData>').firstMatch(xml);
      if (lyricsMatch != null) {
        final rawBase64 = lyricsMatch.group(1)?.trim();
        if (rawBase64 != null && rawBase64.isNotEmpty) {
          try {
            final decoded = utf8.decode(base64.decode(rawBase64), allowMalformed: true);
            if (decoded.trim().isNotEmpty) return decoded.trim();
          } catch (_) {}
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async => null;
}
