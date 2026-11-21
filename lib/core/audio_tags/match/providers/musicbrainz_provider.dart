import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/cover_permission_evaluator.dart';
import 'package:teigi/core/audio_tags/match/musicbrainz_rate_limiter.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';

/// MusicBrainz open encyclopedic music database provider.
///
/// Supplies open community metadata dedicated to CC0 1.0 Universal,
/// integrates with Cover Art Archive with permission gating, and strictly
/// enforces client-side rate limiting (max 1 req/sec) per official API rules.
class MusicBrainzMetadataProvider implements AudioMetadataProvider {
  static const String _userAgent =
      'Teigi/1.0.6 (https://github.com/RinCynar/Teigi)';

  final MusicBrainzRateLimiter rateLimiter;

  MusicBrainzMetadataProvider({MusicBrainzRateLimiter? rateLimiter})
      : rateLimiter = rateLimiter ?? MusicBrainzRateLimiter.instance;

  @override
  String get id => 'musicbrainz';

  @override
  String get name => 'MusicBrainz';

  @override
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
    Duration timeout = const Duration(seconds: 8),
    HttpClient? client,
  }) async {
    final effectiveQuery = query.trim().isNotEmpty
        ? query.trim()
        : [?artist, ?title].join(' ');

    if (effectiveQuery.isEmpty) return const [];

    final url = Uri.parse(
      'https://musicbrainz.org/ws/2/recording?query=${Uri.encodeQueryComponent(effectiveQuery)}&fmt=json&limit=5',
    );

    // Enforce official client-side rate limit (1 call per second)
    return rateLimiter.schedule(() async {
      final httpClient = client ?? HttpClient();
      final shouldCloseClient = client == null;

      try {
        final request = await httpClient.getUrl(url).timeout(timeout);
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');

        final response = await request.close().timeout(timeout);
        if (response.statusCode != HttpStatus.ok) {
          return const <AudioMatchCandidate>[];
        }

        // Read response with bounded size (max 1 MB)
        final bytesBuilder = BytesBuilder(copy: false);
        int totalBytes = 0;
        await for (final chunk in response) {
          totalBytes += chunk.length;
          if (totalBytes > 1024 * 1024) break;
          bytesBuilder.add(chunk);
        }

        final body = utf8.decode(bytesBuilder.takeBytes());
        final Map<String, dynamic> json = jsonDecode(body);
        final List recordings = json['recordings'] as List? ?? const [];

        final candidates = <AudioMatchCandidate>[];
        for (final rec in recordings) {
          if (rec is! Map) continue;
          final recTitle = rec['title']?.toString();
          if (recTitle == null || recTitle.isEmpty) continue;

          String? artistName;
          final artistCredits = rec['artist-credit'] as List?;
          if (artistCredits != null && artistCredits.isNotEmpty) {
            final firstCredit = artistCredits.first;
            if (firstCredit is Map) {
              artistName = firstCredit['name']?.toString();
            }
          }

          String? albumName;
          String? year;
          String? coverUrl;
          final releases = rec['releases'] as List?;
          if (releases != null && releases.isNotEmpty) {
            final firstRelease = releases.first;
            if (firstRelease is Map) {
              albumName = firstRelease['title']?.toString();
              final date = firstRelease['date']?.toString();
              if (date != null && date.length >= 4) {
                year = date.substring(0, 4);
              }
              final releaseId = firstRelease['id']?.toString();
              if (releaseId != null && releaseId.isNotEmpty) {
                coverUrl =
                    'https://coverartarchive.org/release/$releaseId/front-500.jpg';
              }
            }
          }

          final coverPermission = CoverPermissionEvaluator.evaluate(
            title: recTitle,
            artist: artistName,
            album: albumName,
            year: year,
            source: 'Cover Art Archive',
          );

          candidates.add(
            AudioMatchCandidate(
              id: 'mb_${rec['id'] ?? candidates.length}',
              source: id,
              sourceDisplayName: name,
              title: recTitle,
              artist: artistName,
              album: albumName,
              year: year,
              coverUrl: coverUrl,
              metadataProvenance: const ContentProvenance.openMetadata(),
              coverPermission: coverPermission,
            ),
          );
        }

        return candidates;
      } catch (_) {
        return const <AudioMatchCandidate>[];
      } finally {
        if (shouldCloseClient) {
          httpClient.close();
        }
      }
    });
  }

  @override
  Future<Uint8List?> fetchCoverBytes(
    String url, {
    Duration timeout = const Duration(seconds: 8),
    int maxBytes = 5 * 1024 * 1024,
    HttpClient? client,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    final httpClient = client ?? HttpClient();
    final shouldCloseClient = client == null;

    try {
      final request = await httpClient.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final response = await request.close().timeout(timeout);

      // Follow redirects (Cover Art Archive 307 redirects to archive.org)
      if (response.statusCode == HttpStatus.temporaryRedirect ||
          response.statusCode == HttpStatus.movedTemporarily ||
          response.statusCode == HttpStatus.seeOther) {
        final redirectLocation = response.headers.value(HttpHeaders.locationHeader);
        if (redirectLocation != null) {
          final redirectUri = Uri.tryParse(redirectLocation);
          if (redirectUri != null) {
            final redirectRequest = await httpClient.getUrl(redirectUri).timeout(timeout);
            redirectRequest.headers.set(HttpHeaders.userAgentHeader, _userAgent);
            final redirectResponse = await redirectRequest.close().timeout(timeout);
            if (redirectResponse.statusCode != HttpStatus.ok) return null;

            final bytesBuilder = BytesBuilder(copy: false);
            int totalBytes = 0;
            await for (final chunk in redirectResponse) {
              totalBytes += chunk.length;
              if (totalBytes > maxBytes) return null;
              bytesBuilder.add(chunk);
            }
            return bytesBuilder.takeBytes();
          }
        }
      }

      if (response.statusCode != HttpStatus.ok) return null;

      final bytesBuilder = BytesBuilder(copy: false);
      int totalBytes = 0;
      await for (final chunk in response) {
        totalBytes += chunk.length;
        if (totalBytes > maxBytes) {
          return null; // Exceeded maximum size guard
        }
        bytesBuilder.add(chunk);
      }

      return bytesBuilder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }
}
