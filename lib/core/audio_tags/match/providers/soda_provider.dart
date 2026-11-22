import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata, cover art, and lyrics provider querying Soda Music (汽水音乐).
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/soda
/// Manifest: com.sodamusic.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Search wire endpoint: `https://api.qishui.com/luna/search/track`
///   (see soda/lib/01_http.js: SEARCH_URL, lines 4-11)
/// - Song track mapping: (see soda/source.js: mapTrack, lines 65-115)
/// - Cover art URL: `~c5_1400x1400.jpg` (see soda/source.js: buildCover, lines 1-11)
class SodaMetadataProvider implements AudioMetadataProvider {
  static const _searchUserAgent =
      'com.luna.music/100198030 (Linux; U; Android 15; zh_CN_#Hans; ABR-AL80; Build/V417IR;tt-ok/3.12.13.19)';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _searchBaseUrl;

  SodaMetadataProvider({HttpClient? httpClient, String? searchBaseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _searchBaseUrl = searchBaseUrl ?? 'https://api.qishui.com';

  @override
  String get id => 'soda';

  @override
  String get displayName => 'Soda Music';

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
      final cleanBase = _searchBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse(
        '$cleanBase/luna/search/track?query=${Uri.encodeQueryComponent(effectiveQuery)}&aid=386088&device_platform=android&version_code=100198030&version_name=19.8.0',
      );
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _searchUserAgent);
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

      final resultGroups = root['result_groups'] as List<dynamic>?;
      if (resultGroups == null || resultGroups.isEmpty) return const [];

      final results = <AudioMatchCandidate>[];
      for (final group in resultGroups) {
        if (group is! Map<String, dynamic>) continue;
        final tracks = group['tracks'] as List<dynamic>? ?? const [];
        for (final track in tracks) {
          if (track is! Map<String, dynamic>) continue;
          final trackId = track['id']?.toString() ?? '';
          final trackName = track['name']?.toString() ?? '';
          if (trackId.isEmpty || trackName.isEmpty) continue;

          final artistsList = track['artists'] as List<dynamic>? ?? const [];
          final artistNames = <String>[];
          for (final a in artistsList) {
            if (a is Map<String, dynamic>) {
              final name = a['name']?.toString();
              if (name != null && name.trim().isNotEmpty) artistNames.add(name.trim());
            }
          }
          final artistText = artistNames.isNotEmpty ? artistNames.join(' / ') : null;

          final albumObj = track['album'] as Map<String, dynamic>?;
          final albumName = albumObj?['name']?.toString();

          String? coverUrl;
          final coverObj = albumObj?['url_cover'] ?? albumObj?['cover'];
          if (coverObj is Map<String, dynamic>) {
            final urls = coverObj['urls'] as List<dynamic>?;
            final domain = (urls != null && urls.isNotEmpty) ? urls.first.toString() : '';
            final uriPart = coverObj['uri']?.toString() ?? '';
            if (domain.isNotEmpty && uriPart.isNotEmpty) {
              coverUrl = domain.contains(uriPart) ? domain : '$domain$uriPart~c5_1400x1400.jpg';
            }
          }

          results.add(
            AudioMatchCandidate(
              id: 'soda_$trackId',
              title: trackName,
              artist: artistText,
              album: albumName,
              albumArtist: artistText,
              coverUrl: coverUrl,
              lyrics: null,
              source: 'Soda Music',
              metadataProvenance: const ContentProvenance.openMetadata(
                source: 'Soda Music',
                license: 'Public Cloud Data',
                attribution: 'Soda Music (Lyrico-Plugins ported wire)',
              ),
              coverPermission: CoverPermissionEvaluator.evaluate(
                source: 'Soda Music',
              ),
              lyricsPermission: const ContentProvenance.ineligible(
                source: 'Soda Music',
                license: 'None',
                ineligibilityReason: 'Soda Music lyrics wire requires web session data',
              ),
            ),
          );
        }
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
      request.headers.set('User-Agent', _searchUserAgent);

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
