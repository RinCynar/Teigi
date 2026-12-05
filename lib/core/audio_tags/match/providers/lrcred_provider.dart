import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata, cover art, and lyrics provider querying lrc.red.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/lrcred
/// Manifest: com.lrcred.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Search wire endpoint: `https://lrc.red/search.json?q=<query>`
///   (see lrcred/source.js: lrcredSearchQuery, lines 4-21)
/// - Song hit mapping: (see lrcred/source.js: lrcredMapHit, lines 32-49)
/// - Lyric & details wire endpoint: `https://lrc.red/s/<isrc>.song.json`
///   (see lrcred/source.js: lrcredFetchSong, lines 66-71)
/// - Cover art URL: `https://lrc.red/s/<isrc>.webp` (see lrcredMapHit, line 40)
class LrcRedMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  LrcRedMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://lrc.red';

  @override
  String get id => 'lrcred';

  @override
  String get displayName => 'lrc.red';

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
        '$_baseUrl/search.json?q=${Uri.encodeQueryComponent(effectiveQuery)}',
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

      final hits = root['hits'] as List<dynamic>?;
      if (hits == null || hits.isEmpty) return const [];

      final drafts = <_LrcRedDraft>[];
      for (final hit in hits) {
        if (hit is! Map<String, dynamic>) continue;
        final isrc = hit['isrc']?.toString() ?? '';
        final hitTitle = hit['title']?.toString() ?? '';
        if (hitTitle.isEmpty) continue;

        final hitArtist = hit['artist']?.toString();
        final hitAlbum = hit['album']?.toString();
        final year = hit['year']?.toString();
        final cover = hit['cover']?.toString();

        drafts.add(
          _LrcRedDraft(
            id: isrc.isNotEmpty ? isrc : hitTitle,
            isrc: isrc,
            title: hitTitle,
            artist: hitArtist,
            album: hitAlbum,
            year: year,
            coverUrl: cover,
          ),
        );
      }

      if (drafts.isEmpty) return const [];

      // Concurrently fetch lyrics for drafts that have an ISRC
      final lyricFutures = drafts.map((d) => _fetchLyrics(d.isrc));
      final lyricResults = await Future.wait(lyricFutures);

      final results = <AudioMatchCandidate>[];
      for (var i = 0; i < drafts.length; i++) {
        final draft = drafts[i];
        final lyrics = lyricResults[i];

        results.add(
          AudioMatchCandidate(
            id: 'lrcred_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.artist,
            year: draft.year,
            coverUrl: draft.coverUrl,
            lyrics: lyrics,
            source: 'lrc.red',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'lrc.red',
              license: 'Open Community Data',
              attribution: 'lrc.red Open Lyrics Database',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'lrc.red',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics,
              source: 'lrc.red',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _fetchLyrics(String isrc) async {
    if (isrc.isEmpty) return null;
    try {
      final uri = Uri.parse(
        '$_baseUrl/s/${Uri.encodeComponent(isrc)}.song.json',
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

      final lyricsObj = root['lyrics'] as Map<String, dynamic>?;
      if (lyricsObj == null) return null;

      final lines = lyricsObj['lines'] as List<dynamic>?;
      if (lines != null && lines.isNotEmpty) {
        final lrcLines = <String>[];
        for (final line in lines) {
          if (line is! Map<String, dynamic>) continue;
          final begin = (line['begin'] as num?)?.toDouble() ?? 0.0;
          final text = line['text']?.toString() ?? '';
          final minutes = (begin / 60).floor();
          final remainingSec = begin - (minutes * 60);
          final minStr = minutes.toString().padLeft(2, '0');
          final secStr = remainingSec.toStringAsFixed(2).padLeft(5, '0');
          lrcLines.add('[$minStr:$secStr]$text');
        }
        if (lrcLines.isNotEmpty) return lrcLines.join('\n');
      }

      final synced = lyricsObj['synced'] as String?;
      if (synced != null && synced.trim().isNotEmpty) return synced.trim();

      final plain = lyricsObj['plain'] as String?;
      if (plain != null && plain.trim().isNotEmpty) return plain.trim();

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

class _LrcRedDraft {
  final String id;
  final String isrc;
  final String title;
  final String? artist;
  final String? album;
  final String? year;
  final String? coverUrl;

  const _LrcRedDraft({
    required this.id,
    required this.isrc,
    required this.title,
    this.artist,
    this.album,
    this.year,
    this.coverUrl,
  });
}
