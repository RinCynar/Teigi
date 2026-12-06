import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/musicbrainz_rate_limiter.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// Metadata and cover art provider querying the open MusicBrainz database and Cover Art Archive.
class MusicBrainzMetadataProvider implements AudioMetadataProvider {
  static const _userAgent = 'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';
  static const _maxJsonBytes = 1024 * 1024; // 1MB guard
  static const _maxCoverBytes = 5 * 1024 * 1024; // 5MB guard
  static const _timeout = Duration(seconds: 8);

  final HttpClient _httpClient;
  final MusicBrainzRateLimiter _rateLimiter;
  final String _baseUrl;
  final String _coverBaseUrl;

  MusicBrainzMetadataProvider({
    HttpClient? httpClient,
    MusicBrainzRateLimiter? rateLimiter,
    String? baseUrl,
    String? coverBaseUrl,
  }) : _httpClient = httpClient ?? HttpClient(),
       _rateLimiter = rateLimiter ?? MusicBrainzRateLimiter.instance,
       _baseUrl = baseUrl ?? 'https://musicbrainz.org',
       _coverBaseUrl = coverBaseUrl ?? 'https://coverartarchive.org';

  @override
  String get id => 'musicbrainz';

  @override
  String get displayName => 'MusicBrainz';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    final effectiveQuery = title != null && title.isNotEmpty
        ? (artist != null && artist.isNotEmpty ? '$title $artist' : title)
        : query;

    final encoded = Uri.encodeQueryComponent(effectiveQuery);
    final uri = Uri.parse(
      '$_baseUrl/ws/2/recording?query=$encoded&fmt=json&limit=5',
    );

    return await _rateLimiter.throttle<List<AudioMatchCandidate>>(() async {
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

      final jsonStr = utf8.decode(bytesBuilder.toBytes());
      final data = json.decode(jsonStr) as Map<String, dynamic>;
      final recordings = data['recordings'] as List<dynamic>?;
      if (recordings == null || recordings.isEmpty) {
        return const [];
      }

      final results = <AudioMatchCandidate>[];
      for (final rec in recordings) {
        final recMap = rec as Map<String, dynamic>;
        final recId = recMap['id'] as String? ?? '';
        final recTitle = recMap['title'] as String? ?? '';
        if (recTitle.isEmpty) continue;

        String? recArtist;
        final artistCredit = recMap['artist-credit'] as List<dynamic>?;
        if (artistCredit != null && artistCredit.isNotEmpty) {
          final first = artistCredit.first as Map<String, dynamic>;
          recArtist = first['name'] as String?;
        }

        String? recAlbum;
        String? recYear;
        String? recTrackNumber;
        String? coverUrl;
        String? releaseMbid;

        final releases = recMap['releases'] as List<dynamic>?;
        if (releases != null && releases.isNotEmpty) {
          final firstRel = releases.first as Map<String, dynamic>;
          releaseMbid = firstRel['id'] as String?;
          recAlbum = firstRel['title'] as String?;
          recYear = firstRel['date'] as String?;

          final media = firstRel['media'] as List<dynamic>?;
          if (media != null && media.isNotEmpty) {
            final firstMedia = media.first as Map<String, dynamic>;
            final trackList = firstMedia['track'] as List<dynamic>?;
            if (trackList != null && trackList.isNotEmpty) {
              final firstTrack = trackList.first as Map<String, dynamic>;
              recTrackNumber = firstTrack['number']?.toString();
            }
          }

          if (releaseMbid != null && releaseMbid.isNotEmpty) {
            coverUrl =
                '$_coverBaseUrl/release/$releaseMbid/front-500.jpg';
          }
        }

        // Evaluate cover permissions with per-item rights verification
        final coverPermission = CoverPermissionEvaluator.evaluate(
          source: 'Cover Art Archive',
        );

        results.add(
          AudioMatchCandidate(
            id: 'mb_$recId',
            title: recTitle,
            artist: recArtist,
            album: recAlbum,
            albumArtist: recArtist,
            year: recYear,
            trackNumber: recTrackNumber,
            coverUrl: coverUrl,
            lyrics: null,
            source: 'MusicBrainz',
            metadataProvenance: const ContentProvenance.openMetadata(
              source: 'MusicBrainz',
              license: 'CC0 1.0 Universal',
              attribution:
                  'MetaBrainz Foundation (CC0 1.0 Public Domain Dedication)',
            ),
            coverPermission: coverPermission,
            lyricsPermission: const ContentProvenance.ineligible(
              source: 'MusicBrainz',
              license: 'None',
              ineligibilityReason: 'MusicBrainz does not host lyrics',
            ),
            releaseMbid: releaseMbid,
          ),
        );
      }

      return results;
    });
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
