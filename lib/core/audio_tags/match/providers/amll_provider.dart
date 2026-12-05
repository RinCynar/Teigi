import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart lyrics and metadata provider querying AMLL (Apple Music Like Lyrics).
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/amll
/// Manifest: com.amll.source (capabilities: searchSongs, getLyrics).
/// Upstream contract reference:
/// - Search wire endpoint: `https://api.amll.dev/v1/lyrics/search`
///   (see amll/source.js: amllSearch, lines 4-38)
/// - Song mapping: (see amll/source.js: amllMapSearch, lines 40-54)
/// - Lyric wire endpoint: `https://api.amll.dev/v1/lyrics/get?id=<id>&format=lrc`
///   (see amll/source.js: amllFetchById, lines 71-76)
class AmllMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  AmllMetadataProvider({HttpClient? httpClient, String? baseUrl})
      : _httpClient = httpClient ?? HttpClient(),
        _baseUrl = baseUrl ?? 'https://api.amll.dev/v1/lyrics';

  @override
  String get id => 'amll';

  @override
  String get displayName => 'AMLL';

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
      final queryParams = <String, String>{'musicName': effectiveTitle};
      if (artist != null && artist.trim().isNotEmpty) {
        queryParams['artistName'] = artist.trim();
      }
      final queryString = queryParams.entries
          .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');

      final uri = Uri.parse('$_baseUrl/search?$queryString');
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

      final drafts = <_AmllDraft>[];
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final itemId = item['id']?.toString() ?? '';
        final musicNames = item['musicNames'] as List<dynamic>? ?? const [];
        final titleStr = musicNames.isNotEmpty
            ? musicNames.first.toString()
            : (item['musicName']?.toString() ?? item['title']?.toString() ?? '');
        if (itemId.isEmpty || titleStr.isEmpty) continue;

        final artistNames = item['artistNames'] as List<dynamic>? ?? const [];
        final artistStr = artistNames.isNotEmpty
            ? artistNames.map((a) => a.toString()).join(' / ')
            : item['artistName']?.toString();

        final albumNames = item['albumNames'] as List<dynamic>? ?? const [];
        final albumStr = albumNames.isNotEmpty
            ? albumNames.first.toString()
            : item['albumName']?.toString();

        drafts.add(
          _AmllDraft(
            id: itemId,
            title: titleStr,
            artist: artistStr,
            album: albumStr,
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
            id: 'amll_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.artist,
            coverUrl: null,
            lyrics: lyrics,
            source: 'AMLL',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'AMLL',
              license: 'Open Community Lyrics Data',
              attribution: 'AMLL Open Lyrics Database',
            ),
            coverPermission: const ContentProvenance.ineligible(
              source: 'AMLL',
              license: 'None',
              ineligibilityReason: 'AMLL does not host cover art',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics,
              source: 'AMLL',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _fetchLyrics(String id) async {
    if (id.isEmpty) return null;
    try {
      final uri = Uri.parse(
        '$_baseUrl/get?id=${Uri.encodeQueryComponent(id)}&format=lrc',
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

      final data = root['data'];
      if (data is String && data.trim().isNotEmpty) {
        return data.trim();
      }
      if (data is Map<String, dynamic>) {
        final lrc = data['lyrics'] as String? ?? data['lrc'] as String?;
        if (lrc != null && lrc.trim().isNotEmpty) return lrc.trim();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> fetchCoverBytes(String coverUrl) async => null;
}

class _AmllDraft {
  final String id;
  final String title;
  final String? artist;
  final String? album;

  const _AmllDraft({
    required this.id,
    required this.title,
    this.artist,
    this.album,
  });
}
