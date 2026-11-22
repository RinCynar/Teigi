import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/lyrics_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Pure Dart metadata, cover art, and lyrics provider querying QQ Music.
///
/// Ported from the reference Lyrico-Plugins source:
/// https://github.com/Replica0110/Lyrico-Plugins/tree/main/qq
/// Manifest: com.qqmusic.source (capabilities: searchSongs, getLyrics, searchCovers).
/// Upstream contract reference:
/// - Search wire endpoint: `https://c.y.qq.com/soso/fcgi-bin/search_for_qq_cp`
///   (see qq/source.js: getWebSearch, lines 95-107)
/// - Song mapping: (see qq/source.js: mapSong, lines 24-74)
/// - Lyrics wire endpoint: `https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg`
///   (see qq/source.js: getLyricsForSong, lines 530-582)
/// - Cover art URL: `https://y.gtimg.cn/music/photo_new/T002R800x800M000<albumMid>.jpg`
///   (see qq/source.js: buildCoverUrl, lines 14-17)
class QqMetadataProvider implements AudioMetadataProvider {
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const _referer = 'https://y.qq.com/';
  static const _maxJsonBytes = 2 * 1024 * 1024; // 2MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final String _searchBaseUrl;
  final String _lyricBaseUrl;

  QqMetadataProvider({
    HttpClient? httpClient,
    String? searchBaseUrl,
    String? lyricBaseUrl,
  }) : _httpClient = httpClient ?? HttpClient(),
       _searchBaseUrl = searchBaseUrl ?? 'https://c.y.qq.com',
       _lyricBaseUrl = lyricBaseUrl ?? 'https://c.y.qq.com';

  @override
  String get id => 'qq';

  @override
  String get displayName => 'QQ Music';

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
        '$_searchBaseUrl/soso/fcgi-bin/search_for_qq_cp?format=json&aggr=1&w=${Uri.encodeQueryComponent(effectiveQuery)}&n=10&p=1',
      );
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Referer', _referer);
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

      final jsonStr = utf8.decode(bytesBuilder.toBytes());
      final data = json.decode(jsonStr) as Map<String, dynamic>?;
      if (data == null) return const [];

      final dataObj = data['data'] as Map<String, dynamic>?;
      if (dataObj == null) return const [];

      final songObj = dataObj['song'] as Map<String, dynamic>?;
      if (songObj == null) return const [];

      final songList = songObj['list'] as List<dynamic>?;
      if (songList == null || songList.isEmpty) return const [];

      final drafts = <_QqSongDraft>[];
      for (final item in songList) {
        if (item is! Map<String, dynamic>) continue;
        final songMid = item['songmid']?.toString() ?? '';
        final songId = item['songid']?.toString() ?? songMid;
        final songName = item['songname'] as String? ?? '';
        if (songName.isEmpty || (songMid.isEmpty && songId.isEmpty)) continue;

        // Singers
        final singerList = item['singer'] as List<dynamic>? ?? const [];
        final singerNames = <String>[];
        for (final s in singerList) {
          if (s is Map<String, dynamic>) {
            final name = s['name'] as String?;
            if (name != null && name.trim().isNotEmpty) {
              singerNames.add(name.trim());
            }
          }
        }
        final artistText = singerNames.isNotEmpty
            ? singerNames.join(' / ')
            : null;
        final primaryArtist = singerNames.isNotEmpty ? singerNames.first : null;

        // Album & Cover
        final albumName = item['albumname'] as String?;
        final albumMid = item['albummid']?.toString() ?? '';
        final coverUrl = albumMid.isNotEmpty
            ? 'https://y.gtimg.cn/music/photo_new/T002R800x800M000$albumMid.jpg'
            : null;

        // Release year from pubtime
        String? yearText;
        final pubtime = item['pubtime'] as num?;
        if (pubtime != null && pubtime > 0) {
          final dt = DateTime.fromMillisecondsSinceEpoch(
            pubtime.toInt() > 10000000000
                ? pubtime.toInt()
                : pubtime.toInt() * 1000,
            isUtc: true,
          );
          if (dt.year > 1900 && dt.year < 2100) {
            yearText = dt.year.toString();
          }
        }

        drafts.add(
          _QqSongDraft(
            id: songMid.isNotEmpty ? songMid : songId,
            songMid: songMid,
            title: songName,
            artist: artistText,
            album: albumName,
            albumArtist: primaryArtist,
            year: yearText,
            coverUrl: coverUrl,
          ),
        );
      }

      if (drafts.isEmpty) return const [];

      // Fetch lyrics concurrently
      final lyricFutures = drafts.map((d) => _fetchLyrics(d.songMid));
      final lyricResults = await Future.wait(lyricFutures);

      final results = <AudioMatchCandidate>[];
      for (var i = 0; i < drafts.length; i++) {
        final draft = drafts[i];
        final lyrics = lyricResults[i];

        results.add(
          AudioMatchCandidate(
            id: 'qq_${draft.id}',
            title: draft.title,
            artist: draft.artist,
            album: draft.album,
            albumArtist: draft.albumArtist,
            year: draft.year,
            coverUrl: draft.coverUrl,
            lyrics: lyrics?.line,
            wordLyrics: lyrics?.word,
            translatedLyrics: lyrics?.translation,
            romanizedLyrics: lyrics?.romanization,
            source: 'QQ Music',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'QQ Music',
              license: 'Public Cloud Data',
              attribution: 'QQ Music (Lyrico-Plugins ported wire)',
            ),
            coverPermission: CoverPermissionEvaluator.evaluate(
              source: 'QQ Music',
            ),
            lyricsPermission: LyricsPermissionEvaluator.evaluate(
              lyrics: lyrics?.line ?? lyrics?.word,
              source: 'QQ Music',
            ),
          ),
        );
      }

      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<_QqLyrics?> _fetchLyrics(String songMid) async {
    if (songMid.isEmpty) return null;
    try {
      final uri = Uri.parse(
        '$_lyricBaseUrl/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=${Uri.encodeQueryComponent(songMid)}&format=json&nobase64=1',
      );
      final request = await _httpClient.getUrl(uri).timeout(_timeout);
      request.headers.set('User-Agent', _userAgent);
      request.headers.set('Referer', _referer);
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

      String? field(String key) {
        final value = data[key] as String?;
        if (value == null || value.trim().isEmpty) return null;
        return _unescapeHtml(value.trim());
      }

      final line = field('lyric');
      final word = field('yrc');
      final translation = field('trans');
      final romanization = field('roma');
      if ([
        line,
        word,
        translation,
        romanization,
      ].every((value) => value == null || value.trim().isEmpty)) {
        return null;
      }
      return _QqLyrics(
        line: line,
        word: word,
        translation: translation,
        romanization: romanization,
      );
    } catch (_) {
      return null;
    }
  }

  static String _unescapeHtml(String input) {
    var result = input;
    result = result.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
      final code = int.tryParse(match.group(1)!);
      return code != null ? String.fromCharCode(code) : match.group(0)!;
    });
    result = result.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
      final code = int.tryParse(match.group(1)!, radix: 16);
      return code != null ? String.fromCharCode(code) : match.group(0)!;
    });
    result = result.replaceAll('&apos;', "'");
    result = result.replaceAll('&quot;', '"');
    result = result.replaceAll('&amp;', '&');
    result = result.replaceAll('&lt;', '<');
    result = result.replaceAll('&gt;', '>');
    return result;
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

class _QqLyrics {
  final String? line;
  final String? word;
  final String? translation;
  final String? romanization;

  const _QqLyrics({this.line, this.word, this.translation, this.romanization});
}

class _QqSongDraft {
  final String id;
  final String songMid;
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? year;
  final String? coverUrl;

  const _QqSongDraft({
    required this.id,
    required this.songMid,
    required this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.coverUrl,
  });
}

