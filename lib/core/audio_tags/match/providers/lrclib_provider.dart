import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// LRCLIB open public lyrics API provider.
///
/// Supplies plain and synchronized lyrics with rights evaluation distinguishing
/// attributable Public Domain/openly licensed lyrics (eligible for local embedding)
/// from modern copyrighted lyrics (ineligible for local embedding).
class LrclibMetadataProvider implements AudioMetadataProvider {
  static const String _userAgent =
      'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';

  @override
  String get id => 'lrclib';

  @override
  String get name => 'LRCLIB';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
    Duration timeout = const Duration(seconds: 8),
    HttpClient? client,
  }) async {
    Uri url;
    if (title != null &&
        title.trim().isNotEmpty &&
        artist != null &&
        artist.trim().isNotEmpty) {
      url = Uri.parse(
        'https://lrclib.net/api/search?track_name=${Uri.encodeQueryComponent(title.trim())}&artist_name=${Uri.encodeQueryComponent(artist.trim())}',
      );
    } else {
      final effectiveQuery = query.trim().isNotEmpty
          ? query.trim()
          : [?artist, ?title].join(' ');
      if (effectiveQuery.isEmpty) return const [];
      url = Uri.parse(
        'https://lrclib.net/api/search?q=${Uri.encodeQueryComponent(effectiveQuery)}',
      );
    }

    final httpClient = client ?? HttpClient();
    final shouldCloseClient = client == null;

    try {
      final request = await httpClient.getUrl(url).timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');

      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        return const [];
      }

      // Read response with bounded size (max 1 MB)
      final bytesBuilder = BytesBuilder(copy: false);
      int totalBytes = 0;
      await for (final chunk in response) {
        totalBytes += chunk.length;
        if (totalBytes > 1024 * 1024) break;
        bytesBuilder.add(chunk);
      }

      final body = utf8.decode(bytesBuilder.takeBytes());
      final dynamic decoded = jsonDecode(body);
      if (decoded is! List) return const [];

      final candidates = <AudioMatchCandidate>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final trackName = item['trackName']?.toString();
        if (trackName == null || trackName.isEmpty) continue;

        final artistName = item['artistName']?.toString();
        final albumName = item['albumName']?.toString();
        final plainLyrics = item['plainLyrics']?.toString();
        final syncedLyrics = item['syncedLyrics']?.toString();

        final lyricsPermission = LyricsPermissionEvaluator.evaluate(
          title: trackName,
          artist: artistName,
          source: 'LRCLIB',
        );

        candidates.add(
          AudioMatchCandidate(
            id: 'lrclib_${item['id'] ?? candidates.length}',
            source: id,
            sourceDisplayName: name,
            title: trackName,
            artist: artistName,
            album: albumName,
            lyrics: plainLyrics,
            syncedLyrics: syncedLyrics,
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'LRCLIB',
              license: 'Community Open Data',
              attribution: 'LRCLIB Community Database',
            ),
            lyricsPermission: lyricsPermission,
          ),
        );
      }

      return candidates;
    } catch (_) {
      return const [];
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  @override
  Future<Uint8List?> fetchCoverBytes(
    String url, {
    Duration timeout = const Duration(seconds: 8),
    int maxBytes = 5 * 1024 * 1024,
    HttpClient? client,
  }) async {
    // LRCLIB does not host binary cover images
    return null;
  }
}
