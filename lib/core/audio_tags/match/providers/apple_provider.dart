import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata and cover art provider querying Apple Music via documented Apple Search API.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/apple
/// Manifest: com.applemusic.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Note: Upstream private Apple Music API requires developer JWT scraping and media subscription cookies.
/// In Teigi, production access utilizes Apple's documented public search service:
/// - Search & Cover endpoint: `https://itunes.apple.com/search?term=<query>&entity=song&limit=10`
///   (see official Apple documentation: https://performance-partners.apple.com/search-api)
/// - High-resolution artwork normalization (upgrading 100x100 to 1200x1200bb.jpg)
class AppleMetadataProvider implements AudioMetadataProvider {
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  AppleMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://itunes.apple.com';

  @override
  String get id => 'apple';

  @override
  String get displayName => 'Apple Music';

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
      final uri = Uri.parse(
        '$_baseUrl/search?term=${Uri.encodeQueryComponent(effectiveQuery)}&entity=song&limit=10',
      );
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

      final jsonStr = utf8.decode(bytesBuilder.toBytes(), allowMalformed: true);
      final root = json.decode(jsonStr) as Map<String, dynamic>?;
      if (root == null) return const [];

      final resultsList = root['results'] as List<dynamic>?;
      if (resultsList == null || resultsList.isEmpty) return const [];

      final results = <AudioMatchCandidate>[];
      for (final item in resultsList) {
        if (item is! Map<String, dynamic>) continue;
        final trackId = item['trackId']?.toString() ?? '';
        final trackName = item['trackName'] as String? ?? '';
        if (trackId.isEmpty || trackName.isEmpty) continue;

        final artistName = item['artistName'] as String?;
        final albumName = item['collectionName'] as String?;
        final trackNumber = item['trackNumber']?.toString();
        final rawArtwork = item['artworkUrl100'] as String?;
        String? coverUrl;
        if (rawArtwork != null && rawArtwork.isNotEmpty) {
          coverUrl = rawArtwork.replaceAll('100x100bb.jpg', '1200x1200bb.jpg');
        }

        String? year;
        final releaseDate = item['releaseDate'] as String?;
        if (releaseDate != null && releaseDate.length >= 4) {
          year = releaseDate.substring(0, 4);
        }

        results.add(
          AudioMatchCandidate(
            id: 'apple_$trackId',
            title: trackName,
            artist: artistName,
            album: albumName,
            albumArtist: artistName,
            year: year,
            trackNumber: trackNumber,
            coverUrl: coverUrl,
            lyrics: null, // Lyrics upstream require private Apple subscription token
            source: 'Apple Music',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'Apple Music',
              license: 'Apple Search API Data',
              attribution: 'Apple Music / iTunes Search API',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'Apple Music',
            ),
            lyricsPermission: const ContentProvenance.ineligible(
              source: 'Apple Music',
              license: 'None',
              ineligibilityReason: 'Apple Music lyrics require media subscription token',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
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
}
