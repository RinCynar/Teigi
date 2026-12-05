import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart lyrics and metadata provider querying Unison (BetterLyrics).
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/unison
/// Manifest: com.unison.source (capabilities: searchSongs, getLyrics).
/// Upstream contract reference:
/// - Search wire endpoint: `https://unison.betterlyrics.org/lyrics/search?q=<query>&limit=10`
///   (see unison/source.js: unisonSearch, lines 4-16)
/// - Lyric wire endpoint: `https://unison.betterlyrics.org/lyrics?v=<videoId>`
///   (see unison/source.js: unisonFetchVideo, lines 52-58)
class UnisonMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  UnisonMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://unison.betterlyrics.org';

  @override
  String get id => 'unison';

  @override
  String get displayName => 'Unison';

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
        '$_baseUrl/lyrics/search?q=${Uri.encodeQueryComponent(effectiveQuery)}&limit=10',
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

      final dataList = root['data'] as List<dynamic>?;
      if (dataList == null || dataList.isEmpty) return const [];

      final drafts = <_UnisonDraft>[];
      for (final item in dataList) {
        if (item is! Map<String, dynamic>) continue;
        final videoId = item['videoId']?.toString() ?? '';
        final itemId = item['id']?.toString() ?? videoId;
        final songTitle = item['song']?.toString() ?? '';
        if (songTitle.isEmpty) continue;

        final itemArtist = item['artist']?.toString();
        final itemAlbum = item['album']?.toString();

        drafts.add(
          _UnisonDraft(
            id: itemId,
            videoId: videoId,
            title: songTitle,
            artist: itemArtist,
            album: itemAlbum,
          ),
        );
      }

      if (drafts.isEmpty) return const [];

      final lyricFutures = drafts.map((d) => _fetchLyrics(d.videoId));
      final lyricResults = await Future.wait(lyricFutures);

      final results = <AudioMatchCandidate>[];
      for (var i = 0; i < drafts.length; i++) {
        final draft = drafts[i];
        final lyrics = lyricResults[i];

        results.add(
          AudioMatchCandidate(
            id: 'unison_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.artist,
            coverUrl: null,
            lyrics: lyrics,
            source: 'Unison',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'Unison',
              license: 'Open Community Data',
              attribution: 'Unison / BetterLyrics Database',
            ),
            coverPermission: const ContentProvenance.ineligible(
              source: 'Unison',
              license: 'None',
              ineligibilityReason: 'Unison does not host cover art',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics,
              source: 'Unison',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _fetchLyrics(String videoId) async {
    if (videoId.isEmpty) return null;
    try {
      final uri = Uri.parse(
        '$_baseUrl/lyrics?v=${Uri.encodeQueryComponent(videoId)}',
      );
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Accept', 'application/json');

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) return null;

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > _maxJsonBytes) break;
      }

      final jsonStr = utf8.decode(bytesBuilder.toBytes(), allowMalformed: true);
      final root = json.decode(jsonStr) as Map<String, dynamic>?;
      if (root == null) return null;

      final data = root['data'] as Map<String, dynamic>?;
      if (data == null) return null;

      final lyrics = data['lyrics'] as String?;
      if (lyrics != null && lyrics.trim().isNotEmpty) {
        return lyrics.trim();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async => null;
}

class _UnisonDraft {
  final String id;
  final String videoId;
  final String title;
  final String? artist;
  final String? album;

  const _UnisonDraft({
    required this.id,
    required this.videoId,
    required this.title,
    this.artist,
    this.album,
  });
}
