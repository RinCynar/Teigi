import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata, cover art, and lyrics provider querying NetEase Cloud Music.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/netease
/// Manifest: com.neteasecloudmusic.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Search wire endpoint: `https://music.163.com/api/cloudsearch/pc`
///   (see netease/source.js: searchSongsByCloudSearchFallback, lines 270-295)
/// - Song mapping: (see netease/source.js: mapSong, lines 174-219)
/// - Lyrics wire endpoint: `https://music.163.com/api/song/lyric?id=<id>&lv=1&kv=1&tv=-1`
///   (see netease/source.js: getLyrics / getLyricsForSong, lines 314-365)
/// - Cover art URL: `song.al.picUrl` (see netease/source.js: mapSong / searchCovers, lines 178, 297-308)
class NeteaseMetadataProvider implements AudioMetadataProvider {
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _baseUrl;

  NeteaseMetadataProvider({HttpClient? httpClient, String? baseUrl})
    : _httpClient = httpClient ?? HttpClient(),
      _baseUrl = baseUrl ?? 'https://music.163.com';

  @override
  String get id => 'netease';

  @override
  String get displayName => 'NetEase Cloud Music';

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
      final uri = Uri.parse('$_baseUrl/api/cloudsearch/pc');
      final request = await _httpClient.postUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Accept', 'application/json');
      request.headers.set(
        'Content-Type',
        'application/x-www-form-urlencoded; charset=utf-8',
      );

      final formBody =
          's=${Uri.encodeQueryComponent(effectiveQuery)}&type=1&offset=0&limit=10';
      request.add(utf8.encode(formBody));

      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) {
        return const [];
      }

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > _maxJsonBytes) break;
      }

      final jsonStr = utf8.decode(bytesBuilder.toBytes());
      final data = json.decode(jsonStr) as Map<String, dynamic>?;
      if (data == null) return const [];

      final result = data['result'] as Map<String, dynamic>?;
      if (result == null) return const [];

      final songs = result['songs'] as List<dynamic>?;
      if (songs == null || songs.isEmpty) return const [];

      // Parse candidate basic info
      final candidateDrafts = <_NeteaseSongDraft>[];
      for (final songObj in songs) {
        if (songObj is! Map<String, dynamic>) continue;
        final songId = songObj['id']?.toString() ?? '';
        final songTitle = songObj['name'] as String? ?? '';
        if (songId.isEmpty || songTitle.isEmpty) continue;

        // Artists
        final arList =
            songObj['ar'] as List<dynamic>? ??
            songObj['artists'] as List<dynamic>? ??
            const [];
        final artistNames = <String>[];
        for (final ar in arList) {
          if (ar is Map<String, dynamic>) {
            final name = ar['name'] as String?;
            if (name != null && name.trim().isNotEmpty) {
              artistNames.add(name.trim());
            }
          }
        }
        final artistText = artistNames.isNotEmpty
            ? artistNames.join(' / ')
            : null;
        final primaryArtist = artistNames.isNotEmpty ? artistNames.first : null;

        // Album & Cover
        final al =
            songObj['al'] as Map<String, dynamic>? ??
            songObj['album'] as Map<String, dynamic>? ??
            const {};
        final albumText = al['name'] as String?;
        final rawPicUrl = al['picUrl'] as String? ?? al['pic_str'] as String?;
        String? coverUrl;
        if (rawPicUrl != null && rawPicUrl.trim().isNotEmpty) {
          final trimmed = rawPicUrl.trim();
          if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
            coverUrl = trimmed.replaceFirst('http://', 'https://');
          } else {
            coverUrl = '$_baseUrl$trimmed';
          }
        }

        // Year from publishTime
        String? yearText;
        final publishTime =
            songObj['publishTime'] as num? ?? al['publishTime'] as num?;
        if (publishTime != null && publishTime > 0) {
          final dt = DateTime.fromMillisecondsSinceEpoch(
            publishTime.toInt(),
            isUtc: true,
          );
          if (dt.year > 1900 && dt.year < 2100) {
            yearText = dt.year.toString();
          }
        }

        // Track number
        String? trackNumberText;
        final no = songObj['no'] ?? songObj['trackNumber'];
        if (no != null) {
          final noStr = no.toString().trim();
          if (noStr.isNotEmpty && noStr != '0') {
            trackNumberText = noStr;
          }
        }

        candidateDrafts.add(
          _NeteaseSongDraft(
            id: songId,
            title: songTitle,
            artist: artistText,
            album: albumText,
            albumArtist: primaryArtist,
            year: yearText,
            trackNumber: trackNumberText,
            coverUrl: coverUrl,
          ),
        );
      }

      if (candidateDrafts.isEmpty) return const [];

      // Concurrently fetch lyrics for the candidates
      final lyricFutures = candidateDrafts.map((d) => _fetchLyrics(d.id));
      final lyricsResults = await Future.wait(lyricFutures);

      final results = <AudioMatchCandidate>[];
      for (var i = 0; i < candidateDrafts.length; i++) {
        final draft = candidateDrafts[i];
        final lyrics = lyricsResults[i];

        results.add(
          AudioMatchCandidate(
            id: 'netease_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.albumArtist,
            year: draft.year,
            trackNumber: draft.trackNumber,
            coverUrl: draft.coverUrl,
            lyrics: lyrics?.line,
            wordLyrics: lyrics?.word,
            translatedLyrics: lyrics?.translation,
            romanizedLyrics: lyrics?.romanization,
            source: 'NetEase',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'NetEase',
              license: 'Public Cloud Data',
              attribution: 'NetEase Cloud Music (Lyrico-Plugins ported wire)',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'NetEase Cloud Music',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics?.line ?? lyrics?.word,
              source: 'NetEase Cloud Music',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  /// Fetches lyrics from the public NetEase lyric API.
  Future<_NeteaseLyrics?> _fetchLyrics(String songId) async {
    try {
      final uri = Uri.parse(
        '$_baseUrl/api/song/lyric?id=${Uri.encodeQueryComponent(songId)}&lv=1&kv=1&tv=-1',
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

      final jsonStr = utf8.decode(bytesBuilder.toBytes());
      final data = json.decode(jsonStr) as Map<String, dynamic>?;
      if (data == null) return null;

      String? field(String key) =>
          (data[key] as Map<String, dynamic>?)?['lyric'] as String?;
      final line = field('lrc');
      final word = field('yrc');
      final translation = field('tlyric');
      final romanization = field('romalrc');
      if ([
        line,
        word,
        translation,
        romanization,
      ].every((value) => value == null || value.trim().isEmpty)) {
        return null;
      }
      return _NeteaseLyrics(
        line: line,
        word: word,
        translation: translation,
        romanization: romanization,
      );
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
      if (response.statusCode != 200) {
        return null;
      }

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

class _NeteaseLyrics {
  final String? line;
  final String? word;
  final String? translation;
  final String? romanization;

  const _NeteaseLyrics({
    this.line,
    this.word,
    this.translation,
    this.romanization,
  });
}

class _NeteaseSongDraft {
  final String id;
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? year;
  final String? trackNumber;
  final String? coverUrl;

  const _NeteaseSongDraft({
    required this.id,
    required this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.coverUrl,
  });
}

