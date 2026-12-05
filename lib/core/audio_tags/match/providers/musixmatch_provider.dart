import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata and cover art provider querying Musixmatch.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/musixmatch
/// Manifest: com.musixmatch.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Base API endpoint: `https://apic.musixmatch.com/ws/1.1/`
///   (see musixmatch/lib/01_http.js: MXM_BASE, lines 1-10)
/// - Track search wire endpoint: `track.search`
///   (see musixmatch/source.js: searchSongs, lines 34-60)
/// - Song track mapping: (see musixmatch/source.js: mapTrack, lines 1-32)
class MusixmatchMetadataProvider implements AudioMetadataProvider {
  static const _appId = 'android-player-v1.0';
  static const _userAgent = 'Dalvik/2.1.0 (Linux; U; Android 17)';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  MusixmatchMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://apic.musixmatch.com/ws/1.1';

  @override
  String get id => 'musixmatch';

  @override
  String get displayName => 'Musixmatch';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    final effectiveTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : query.trim();

    if (effectiveTitle.isEmpty) {
      return const [];
    }

    try {
      final cleanBase = _baseUrl.replaceAll(RegExp(r'/+$'), '');
      final queryParams = <String, String>{
        'q_track': effectiveTitle,
        'app_id': _appId,
        'format': 'json',
      };
      if (artist != null && artist.trim().isNotEmpty) {
        queryParams['q_artist'] = artist.trim();
      }

      final queryString = queryParams.entries
          .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');

      final uri = Uri.parse('$cleanBase/track.search?$queryString');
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

      final message = root['message'] as Map<String, dynamic>?;
      if (message == null) return const [];

      final header = message['header'] as Map<String, dynamic>?;
      final statusCode = header?['status_code'];
      if (statusCode != 200 && statusCode != '200') {
        return const [];
      }

      final body = message['body'] as Map<String, dynamic>?;
      if (body == null) return const [];

      final trackList = body['track_list'] as List<dynamic>?;
      if (trackList == null || trackList.isEmpty) return const [];

      final results = <AudioMatchCandidate>[];
      for (final item in trackList) {
        if (item is! Map<String, dynamic>) continue;
        final trackObj = item['track'] as Map<String, dynamic>?;
        if (trackObj == null) continue;

        final trackId = trackObj['track_id']?.toString() ?? '';
        final trackName = trackObj['track_name']?.toString() ?? '';
        if (trackId.isEmpty || trackName.isEmpty) continue;

        final artistName = trackObj['artist_name']?.toString();
        final albumName = trackObj['album_name']?.toString();

        final rawCover = (trackObj['album_coverart_800x800'] ??
                trackObj['album_coverart_500x500'] ??
                trackObj['album_coverart_350x350'] ??
                trackObj['album_coverart_100x100'])
            ?.toString();
        final coverUrl = (rawCover != null &&
                rawCover.isNotEmpty &&
                !rawCover.contains('nocover'))
            ? rawCover.replaceFirst('http://', 'https://')
            : null;

        results.add(
          AudioMatchCandidate(
            id: 'musixmatch_$trackId',
            title: trackName,
            artist: artistName,
            album: albumName,
            albumArtist: artistName,
            coverUrl: coverUrl,
            lyrics: null,
            source: 'Musixmatch',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'Musixmatch',
              license: 'Public Cloud Data',
              attribution: 'Musixmatch (Lyrico-Plugins ported wire)',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'Musixmatch',
            ),
            lyricsPermission: const ContentProvenance.ineligible(
              source: 'Musixmatch',
              license: 'None',
              ineligibilityReason: 'Musixmatch lyrics require user token credentials',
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
