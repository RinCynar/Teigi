import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/match_ranker.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart lyrics and metadata provider querying LunaBeat (ttml-hub on GitHub Pages).
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/lunabeat
/// Manifest: com.lunabeat.source (capabilities: searchSongs, getLyrics).
/// Upstream contract reference:
/// - Song catalog wire endpoint: `https://2755337087.github.io/ttml-hub/api/v1/songs.json`
///   (see lunabeat/source.js: lunabeatLoadIndex, lines 6-17)
/// - TTML lyric wire endpoint: `https://2755337087.github.io/ttml-hub/<path>`
///   (see lunabeat/source.js: lunabeatFetchTtml, lines 94-98)
class LunaBeatMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';
  static const _maxJsonBytes = 4 * 1024 * 1024; // 4MB guard for song index
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  List<dynamic>? _cachedSongIndex;

  LunaBeatMetadataProvider({HttpClient? httpClient, String? baseUrl})
    : _httpClient = httpClient ?? HttpClient(),
      _baseUrl = baseUrl ?? 'https://2755337087.github.io/ttml-hub';

  @override
  String get id => 'lunabeat';

  @override
  String get displayName => 'LunaBeat';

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
      final songs = await _fetchIndex();
      if (songs.isEmpty) return const [];

      final scoredDrafts = <_LunaBeatDraftScore>[];
      for (final s in songs) {
        if (s is! Map<String, dynamic>) continue;
        final songId = s['id']?.toString() ?? '';
        final songTitle = s['title']?.toString() ?? '';
        if (songId.isEmpty || songTitle.isEmpty) continue;

        final path = s['path']?.toString() ?? '';
        final artistList = s['artists'] as List<dynamic>? ?? const [];
        final artistStr = artistList.map((a) => a.toString()).join(' / ');
        final albumStr = s['album']?.toString();

        final titleSim = MatchRanker.diceBigramSimilarity(
          effectiveTitle.toLowerCase(),
          songTitle.toLowerCase(),
        );

        if (titleSim >= 0.3 ||
            songTitle.toLowerCase().contains(effectiveTitle.toLowerCase()) ||
            effectiveTitle.toLowerCase().contains(songTitle.toLowerCase())) {
          scoredDrafts.add(
            _LunaBeatDraftScore(
              draft: _LunaBeatDraft(
                id: songId,
                path: path,
                title: songTitle,
                artist: artistStr.isNotEmpty ? artistStr : null,
                album: albumStr,
              ),
              score: titleSim,
            ),
          );
        }
      }

      scoredDrafts.sort((a, b) => b.score.compareTo(a.score));
      final topDrafts = scoredDrafts.take(5).map((s) => s.draft).toList();
      if (topDrafts.isEmpty) return const [];

      // Concurrently fetch lyrics for matched items
      final lyricFutures = topDrafts.map((d) => _fetchLyrics(d.path));
      final lyricResults = await Future.wait(lyricFutures);

      final results = <AudioMatchCandidate>[];
      for (var i = 0; i < topDrafts.length; i++) {
        final draft = topDrafts[i];
        final lyrics = lyricResults[i];

        results.add(
          AudioMatchCandidate(
            id: 'lunabeat_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.artist,
            coverUrl: null,
            lyrics: lyrics?.lrc,
            ttmlLyrics: lyrics?.ttml,
            source: 'LunaBeat',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'LunaBeat',
              license: 'Open Community TTML Hub',
              attribution: 'LunaBeat TTML Database',
            ),
            coverPermission: const ContentProvenance.ineligible(
              source: 'LunaBeat',
              license: 'None',
              ineligibilityReason: 'LunaBeat does not host cover art',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics?.lrc,
              source: 'LunaBeat',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<List<dynamic>> _fetchIndex() async {
    if (_cachedSongIndex != null) return _cachedSongIndex!;
    try {
      final cleanBase = _baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$cleanBase/api/v1/songs.json');
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Accept', 'application/json');

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) return const [];

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > _maxJsonBytes) break;
      }

      final jsonStr = utf8.decode(bytesBuilder.toBytes(), allowMalformed: true);
      final root = json.decode(jsonStr) as Map<String, dynamic>?;
      if (root == null) return const [];

      final list = root['songs'] as List<dynamic>?;
      if (list != null) {
        _cachedSongIndex = list;
        return list;
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  Future<_LunaBeatLyrics?> _fetchLyrics(String path) async {
    if (path.isEmpty) return null;
    try {
      final cleanBase = _baseUrl.replaceAll(RegExp(r'/+$'), '');
      final cleanPath = path.replaceAll(RegExp(r'^/+'), '');
      final uri = Uri.parse('$cleanBase/$cleanPath');
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) return null;

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > 1024 * 1024) break;
      }

      final ttmlContent = utf8.decode(
        bytesBuilder.toBytes(),
        allowMalformed: true,
      );
      final lrc = _convertTtmlToLrc(ttmlContent);
      return lrc.isNotEmpty
          ? _LunaBeatLyrics(lrc: lrc, ttml: ttmlContent)
          : null;
    } catch (_) {
      return null;
    }
  }

  static String _convertTtmlToLrc(String ttml) {
    final pTagRegex = RegExp(
      r'<p\s+[^>]*begin="([^"]+)"[^>]*>(.*?)</p>',
      dotAll: true,
    );
    final matches = pTagRegex.allMatches(ttml);
    final lines = <String>[];
    for (final m in matches) {
      final begin = m.group(1) ?? '';
      var content = m.group(2) ?? '';
      content = content.replaceAll(RegExp(r'<[^>]*>'), '').trim();
      if (content.isNotEmpty) {
        lines.add('[$begin]$content');
      }
    }
    if (lines.isNotEmpty) return lines.join('\n');

    final stripped = ttml.replaceAll(RegExp(r'<[^>]*>'), ' ').trim();
    return stripped;
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async => null;
}

class _LunaBeatLyrics {
  final String lrc;
  final String ttml;

  const _LunaBeatLyrics({required this.lrc, required this.ttml});
}

class _LunaBeatDraft {
  final String id;
  final String path;
  final String title;
  final String? artist;
  final String? album;

  const _LunaBeatDraft({
    required this.id,
    required this.path,
    required this.title,
    this.artist,
    this.album,
  });
}

class _LunaBeatDraftScore {
  final _LunaBeatDraft draft;
  final double score;

  const _LunaBeatDraftScore({required this.draft, required this.score});
}

