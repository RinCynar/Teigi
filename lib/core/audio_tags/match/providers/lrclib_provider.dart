import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Lyrics provider querying the community LRCLIB database.
class LrclibMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';
  static const _maxJsonBytes = 1024 * 1024; // 1MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  LrclibMetadataProvider({HttpClient? httpClient, String? baseUrl})
    : _httpClient = httpClient ?? HttpClient(),
      _baseUrl = baseUrl ?? 'https://lrclib.net';

  @override
  String get id => 'lrclib';

  @override
  String get displayName => 'LRCLIB';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    final Uri uri;
    if (title != null &&
        title.trim().isNotEmpty &&
        artist != null &&
        artist.trim().isNotEmpty) {
      uri = Uri.parse(
        '$_baseUrl/api/search?track_name=${Uri.encodeQueryComponent(title.trim())}&artist_name=${Uri.encodeQueryComponent(artist.trim())}',
      );
    } else {
      uri = Uri.parse(
        '$_baseUrl/api/search?q=${Uri.encodeQueryComponent(query.trim())}',
      );
    }

    try {
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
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

      final jsonStr = utf8.decode(bytesBuilder.toBytes());
      final list = json.decode(jsonStr) as List<dynamic>?;
      if (list == null || list.isEmpty) {
        return const [];
      }

      final results = <AudioMatchCandidate>[];
      for (final item in list) {
        final itemMap = item as Map<String, dynamic>;
        final trackName =
            itemMap['trackName'] as String? ?? itemMap['name'] as String? ?? '';
        if (trackName.isEmpty) continue;

        final itemId = itemMap['id']?.toString() ?? trackName;
        final itemArtist = itemMap['artistName'] as String?;
        final itemAlbum = itemMap['albumName'] as String?;
        final plainLyrics = itemMap['plainLyrics'] as String?;
        final syncedLyrics = itemMap['syncedLyrics'] as String?;
        final effectiveLyrics =
            (plainLyrics != null && plainLyrics.trim().isNotEmpty)
            ? plainLyrics
            : syncedLyrics;

        // Evaluate lyrics permissions by inspecting the actual returned text body
        final lyricsPermission = LyricsPermissionEvaluator.evaluate(
          lyrics: effectiveLyrics,
          source: 'LRCLIB',
        );

        results.add(
          AudioMatchCandidate(
            id: 'lrclib_$itemId',
            title: trackName,
            artist: itemArtist,
            album: itemAlbum,
            albumArtist: itemArtist,
            year: null,
            trackNumber: null,
            coverUrl: null,
            lyrics: effectiveLyrics,
            source: 'LRCLIB',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'LRCLIB',
              license: 'Open Community Data',
              attribution: 'LRCLIB Open Lyrics Database',
            ),
            coverPermission: const ContentProvenance.ineligible(
              source: 'LRCLIB',
              license: 'None',
              ineligibilityReason: 'LRCLIB does not host album cover art',
            ),
            lyricsPermission: lyricsPermission,
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async => null;
}
