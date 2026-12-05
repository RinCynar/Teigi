import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart lyrics and metadata provider querying SimpMusic.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/simpmusic
/// Manifest: com.simpmusic.source (capabilities: searchSongs, getLyrics).
/// Upstream contract reference:
/// - Search wire endpoint: `https://api-lyrics.simpmusic.org/v1/search?q=<query>&limit=10`
///   (see simpmusic/source.js: simpmusicSearch, lines 4-16)
/// - Lyric wire endpoint: `https://api-lyrics.simpmusic.org/v1/<videoId>`
///   (see simpmusic/source.js: simpmusicFetchEntries, lines 52-59)
class SimpMusicMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'SimpMusicLyrics/1.0';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  SimpMusicMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://api-lyrics.simpmusic.org/v1';

  @override
  String get id => 'simpmusic';

  @override
  String get displayName => 'SimpMusic';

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
        '$_baseUrl/search?q=${Uri.encodeQueryComponent(effectiveQuery)}&limit=10',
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

      final drafts = <_SimpDraft>[];
      for (final item in dataList) {
        if (item is! Map<String, dynamic>) continue;
        final videoId = item['videoId']?.toString() ?? '';
        final itemId = item['id']?.toString() ?? videoId;
        final songTitle = item['songTitle']?.toString() ?? '';
        if (songTitle.isEmpty) continue;

        final itemArtist = item['artistName']?.toString();
        final itemAlbum = item['albumName']?.toString();

        drafts.add(
          _SimpDraft(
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
            id: 'simpmusic_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.artist,
            coverUrl: null,
            lyrics: lyrics,
            source: 'SimpMusic',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'SimpMusic',
              license: 'Open Community Data',
              attribution: 'SimpMusic Open Lyrics Database',
            ),
            coverPermission: const ContentProvenance.ineligible(
              source: 'SimpMusic',
              license: 'None',
              ineligibilityReason: 'SimpMusic does not host cover art',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics,
              source: 'SimpMusic',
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
      final uri = Uri.parse('$_baseUrl/${Uri.encodeComponent(videoId)}');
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

      final dataList = root['data'] as List<dynamic>?;
      if (dataList == null || dataList.isEmpty) return null;

      final firstEntry = dataList.first as Map<String, dynamic>?;
      if (firstEntry == null) return null;

      final synced = firstEntry['syncedLyrics'] as String?;
      if (synced != null && synced.trim().isNotEmpty) return synced.trim();

      final plain = firstEntry['plainLyric'] as String?;
      if (plain != null && plain.trim().isNotEmpty) return plain.trim();

      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async => null;
}

class _SimpDraft {
  final String id;
  final String videoId;
  final String title;
  final String? artist;
  final String? album;

  const _SimpDraft({
    required this.id,
    required this.videoId,
    required this.title,
    this.artist,
    this.album,
  });
}
