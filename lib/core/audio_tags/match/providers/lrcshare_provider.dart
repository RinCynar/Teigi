import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata, cover art, and lyrics provider querying LrcShare.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/lrcshare
/// Manifest: com.lrcshare.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Search wire endpoint: `https://api.lrcshare.com/v1/search?keyword=<query>&type=song&limit=10`
///   (see lrcshare/source.js: searchApiSongs, lines 7-16)
/// - Song details wire endpoint: `https://api.lrcshare.com/v1/song/<id>?lyric_lines=1`
///   (see lrcshare/source.js: enrichSong, lines 80-87)
class LrcShareMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  LrcShareMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://api.lrcshare.com';

  @override
  String get id => 'lrcshare';

  @override
  String get displayName => 'LrcShare';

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
      final cleanBase = _baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse(
        '$cleanBase/v1/search?keyword=${Uri.encodeQueryComponent(effectiveQuery)}&type=song&limit=10',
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

      final dataObj = root['data'] as Map<String, dynamic>?;
      if (dataObj == null) return const [];

      final items = dataObj['items'] as List<dynamic>?;
      if (items == null || items.isEmpty) return const [];

      final drafts = <_LrcShareDraft>[];
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final songId = item['id']?.toString() ?? '';
        final songTitle = item['title']?.toString() ?? '';
        if (songId.isEmpty || songTitle.isEmpty) continue;

        final artistsList = item['artists'] as List<dynamic>? ?? const [];
        final artistNames = <String>[];
        for (final a in artistsList) {
          if (a is Map<String, dynamic>) {
            final name = a['name']?.toString();
            if (name != null && name.trim().isNotEmpty) artistNames.add(name.trim());
          }
        }
        final artistText = artistNames.isNotEmpty ? artistNames.join(' / ') : null;

        final albumObj = item['album'] as Map<String, dynamic>?;
        final albumName = albumObj?['name']?.toString();
        final year = albumObj?['year']?.toString();
        final coverUrl = albumObj?['cover']?.toString();

        drafts.add(
          _LrcShareDraft(
            id: songId,
            title: songTitle,
            artist: artistText,
            album: albumName,
            year: year,
            coverUrl: coverUrl,
          ),
        );
      }

      if (drafts.isEmpty) return const [];

      final lyricFutures = drafts.map((d) => _fetchLyrics(d.id));
      final lyricResults = await Future.wait(lyricFutures);

      final results = <AudioMatchCandidate>[];
      for (var i = 0; i < drafts.length; i++) {
        final draft = drafts[i];
        final lyrics = lyricResults[i];

        results.add(
          AudioMatchCandidate(
            id: 'lrcshare_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.artist,
            year: draft.year,
            coverUrl: draft.coverUrl,
            lyrics: lyrics,
            source: 'LrcShare',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'LrcShare',
              license: 'Open Community Lyrics Data',
              attribution: 'LrcShare Open Database',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'LrcShare',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics,
              source: 'LrcShare',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _fetchLyrics(String trackId) async {
    if (trackId.isEmpty) return null;
    try {
      final cleanBase = _baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse(
        '$cleanBase/v1/song/${Uri.encodeComponent(trackId)}?lyric_lines=1',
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

      final dataObj = root['data'] as Map<String, dynamic>?;
      if (dataObj == null) return null;

      final lyricsObj = dataObj['lyrics'] as Map<String, dynamic>?;
      if (lyricsObj != null) {
        final lrc = lyricsObj['lrc'] as String?;
        if (lrc != null && lrc.trim().isNotEmpty) return lrc.trim();
      }

      final lines = dataObj['lines'] as List<dynamic>?;
      if (lines != null && lines.isNotEmpty) {
        final lrcLines = <String>[];
        for (final line in lines) {
          if (line is! Map<String, dynamic>) continue;
          final time = line['time']?.toString() ?? '';
          final text = line['text']?.toString() ?? '';
          lrcLines.add('[$time]$text');
        }
        if (lrcLines.isNotEmpty) return lrcLines.join('\n');
      }

      return null;
    } catch (_) {
      return null;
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

class _LrcShareDraft {
  final String id;
  final String title;
  final String? artist;
  final String? album;
  final String? year;
  final String? coverUrl;

  const _LrcShareDraft({
    required this.id,
    required this.title,
    this.artist,
    this.album,
    this.year,
    this.coverUrl,
  });
}
