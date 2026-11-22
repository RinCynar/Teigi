import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata, cover art, and lyrics provider querying Kuwo Music.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/kuwo
/// Manifest: com.kuwo.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Search wire endpoint: `https://search.kuwo.cn/r.s`
///   (see kuwo/lib/01_kuwo_api.js: KuwoApi.search, lines 67-79)
/// - Song mapping: (see kuwo/source.js: kuwoMapSong, lines 5-46)
/// - Mobile lyrics fallback wire endpoint: `https://m.kuwo.cn/newh5/singles/songinfoandlrc`
///   (see kuwo/lib/01_kuwo_api.js: KuwoApi.fetchMobileLyric, lines 224-233)
/// - Cover art URL: `https://img1.kuwo.cn/star/albumcover/500/<web_albumpic_short>`
///   (see kuwo/lib/01_kuwo_api.js: KuwoApi.cover, lines 143-150)
class KuwoMetadataProvider implements AudioMetadataProvider {
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const _referer = 'https://www.kuwo.cn/';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _searchBaseUrl;
  final String _lyricBaseUrl;

  KuwoMetadataProvider({
    HttpClient? httpClient,
    String? searchBaseUrl,
    String? lyricBaseUrl,
  })  : _httpClient = httpClient ?? HttpClient(),
        _searchBaseUrl = searchBaseUrl ?? 'https://search.kuwo.cn',
        _lyricBaseUrl = lyricBaseUrl ?? 'https://m.kuwo.cn';

  @override
  String get id => 'kuwo';

  @override
  String get displayName => 'Kuwo Music';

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
        '$_searchBaseUrl/r.s?all=${Uri.encodeQueryComponent(effectiveQuery)}&ft=music&rformat=json&encoding=utf8&vipver=MUSIC_9.4.0.0_W1&pcjson=1&rn=10&pn=0',
      );
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Referer', _referer);
      request.headers.set('Accept', 'application/json, text/plain, */*');

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) {
        return const [];
      }

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > _maxJsonBytes) break;
      }

      final rawText = utf8.decode(bytesBuilder.toBytes(), allowMalformed: true);
      final jsonMap = _parseKuwoJson(rawText);
      if (jsonMap == null) return const [];

      final abslist = jsonMap['abslist'] as List<dynamic>?;
      if (abslist == null || abslist.isEmpty) return const [];

      final drafts = <_KuwoSongDraft>[];
      for (final item in abslist) {
        if (item is! Map<String, dynamic>) continue;
        final targetId = item['DC_TARGETID']?.toString() ??
            item['MUSICRID']?.toString() ??
            '';
        final songName = item['SONGNAME'] as String? ??
            item['NAME'] as String? ??
            '';
        if (targetId.isEmpty || songName.isEmpty) continue;

        // Artist
        final rawArtist = item['ARTIST'] as String? ?? '';
        final artistList = rawArtist
            .split('&')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        final artistText =
            artistList.isNotEmpty ? artistList.join(' / ') : null;
        final aartist = item['AARTIST'] as String?;

        // Album & Cover
        final albumText = item['ALBUM'] as String?;
        final shortPic = item['web_albumpic_short'] as String?;
        String? coverUrl;
        if (shortPic != null && shortPic.trim().isNotEmpty) {
          final trimmed = shortPic.trim();
          final parts = trimmed.split('/');
          if (RegExp(r'^\d+$').hasMatch(parts.first)) {
            parts[0] = '500';
          } else {
            parts.insert(0, '500');
          }
          coverUrl = 'https://img1.kuwo.cn/star/albumcover/${parts.join('/')}';
        }

        drafts.add(
          _KuwoSongDraft(
            id: targetId,
            title: songName,
            artist: artistText,
            album: albumText,
            albumArtist: aartist,
            coverUrl: coverUrl,
          ),
        );
      }

      if (drafts.isEmpty) return const [];

      // Concurrently fetch mobile lyrics
      final lyricFutures = drafts.map((d) => _fetchLyrics(d.id));
      final lyricResults = await Future.wait(lyricFutures);

      final results = <AudioMatchCandidate>[];
      for (var i = 0; i < drafts.length; i++) {
        final draft = drafts[i];
        final lyrics = lyricResults[i];

        results.add(
          AudioMatchCandidate(
            id: 'kuwo_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.albumArtist,
            coverUrl: draft.coverUrl,
            lyrics: lyrics,
            source: 'Kuwo Music',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'Kuwo Music',
              license: 'Public Cloud Data',
              attribution: 'Kuwo Music (Lyrico-Plugins ported wire)',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'Kuwo Music',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics,
              source: 'Kuwo Music',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Map<String, dynamic>? _parseKuwoJson(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    try {
      return json.decode(trimmed) as Map<String, dynamic>?;
    } catch (_) {
      try {
        final repaired = trimmed.replaceAll("'", '"');
        return json.decode(repaired) as Map<String, dynamic>?;
      } catch (_) {
        return null;
      }
    }
  }

  Future<String?> _fetchLyrics(String musicId) async {
    final cleanId = musicId.replaceAll(RegExp(r'[^0-9]'), '');
    if (cleanId.isEmpty) return null;

    try {
      final uri = Uri.parse(
        '$_lyricBaseUrl/newh5/singles/songinfoandlrc?musicId=${Uri.encodeQueryComponent(cleanId)}',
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

      final lrclist = data['lrclist'] as List<dynamic>?;
      if (lrclist == null || lrclist.isEmpty) return null;

      final lines = <String>[];
      for (final lineObj in lrclist) {
        if (lineObj is! Map<String, dynamic>) continue;
        final timeStr = lineObj['time']?.toString() ?? '0.0';
        final lineLyric = lineObj['lineLyric'] as String? ?? '';
        final seconds = double.tryParse(timeStr) ?? 0.0;
        final minutes = (seconds / 60).floor();
        final remainingSec = seconds - (minutes * 60);
        final minFormatted = minutes.toString().padLeft(2, '0');
        final secFormatted = remainingSec.toStringAsFixed(2).padLeft(5, '0');
        lines.add('[$minFormatted:$secFormatted]$lineLyric');
      }

      return lines.isNotEmpty ? lines.join('\n') : null;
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
      request.headers.set('Referer', _referer);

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

class _KuwoSongDraft {
  final String id;
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? coverUrl;

  const _KuwoSongDraft({
    required this.id,
    required this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.coverUrl,
  });
}
