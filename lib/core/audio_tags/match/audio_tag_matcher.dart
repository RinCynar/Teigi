import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/match_ranker.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/lrclib_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/musicbrainz_provider.dart';

/// Top-level coordinator and aggregator for online metadata, cover art, and lyrics matching.
class AudioTagMatcher {
  final List<AudioMetadataProvider> providers;
  final HttpClient Function()? clientFactory;
  final bool offThread;

  /// Testable marker demonstrating background isolate worker integration.
  static const bool usesIsolateWorker = true;

  int _currentSearchId = 0;

  AudioTagMatcher({
    List<AudioMetadataProvider>? providers,
    this.clientFactory,
    this.offThread = true,
  }) : providers = providers ??
            [
              MusicBrainzMetadataProvider(),
              LrclibMetadataProvider(),
            ];

  /// The most recent active search query identifier.
  int get currentSearchId => _currentSearchId;

  /// Executes ranking and text similarity calculation in a background isolate off the UI thread.
  static Future<List<AudioMatchCandidate>> rankOffThread({
    required List<AudioMatchCandidate> candidates,
    required String queryTitle,
    String? queryArtist,
    String? queryAlbum,
  }) {
    if (candidates.isEmpty) return Future.value(const []);
    return Isolate.run(() {
      return MatchRanker.rank(
        candidates,
        queryTitle: queryTitle,
        queryArtist: queryArtist,
        queryAlbum: queryAlbum,
      );
    });
  }

  /// Searches for matching metadata candidates across enabled providers.
  ///
  /// Protects against stale async responses: if a subsequent search begins
  /// while an earlier search is awaiting I/O, the older search will discard its
  /// results and return an empty list.
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
    String? providerId,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final searchId = ++_currentSearchId;
    final client = clientFactory?.call();

    try {
      final activeProviders = (providerId != null && providerId != 'all')
          ? providers.where((p) => p.id == providerId).toList()
          : providers;

      if (activeProviders.isEmpty) return const [];

      // Query enabled providers concurrently with error isolation
      final futures = activeProviders.map((p) async {
        try {
          return await p.search(
            query: query,
            title: title,
            artist: artist,
            album: album,
            timeout: timeout,
            client: client,
          );
        } catch (_) {
          return const <AudioMatchCandidate>[];
        }
      });

      final resultsList = await Future.wait(futures);

      // Guard: Discard stale async responses if a newer search was initiated
      if (searchId != _currentSearchId) {
        return const [];
      }

      final allCandidates = <AudioMatchCandidate>[];
      for (final list in resultsList) {
        allCandidates.addAll(list);
      }

      if (allCandidates.isEmpty) {
        return const [];
      }

      // Cross-enrichment:
      // Map lyrics and lyrics permissions from LRCLIB
      final lrclibCandidateMap = <String, AudioMatchCandidate>{};
      for (final c in allCandidates) {
        if (c.source == 'lrclib' && c.lyrics != null && c.lyrics!.isNotEmpty) {
          final key =
              '${MatchRanker.normalize(c.title)}_${MatchRanker.normalize(c.artist ?? '')}';
          lrclibCandidateMap[key] = c;
        }
      }

      // Map cover art and cover permissions from MusicBrainz / Cover Art Archive
      final mbCandidateMap = <String, AudioMatchCandidate>{};
      for (final c in allCandidates) {
        if (c.source == 'musicbrainz' && c.coverUrl != null && c.coverUrl!.isNotEmpty) {
          final key =
              '${MatchRanker.normalize(c.title)}_${MatchRanker.normalize(c.artist ?? '')}';
          mbCandidateMap[key] = c;
        }
      }

      final enriched = allCandidates.map((c) {
        var updated = c;
        final key =
            '${MatchRanker.normalize(c.title)}_${MatchRanker.normalize(c.artist ?? '')}';

        // Enrich lyrics if missing
        if ((updated.lyrics == null || updated.lyrics!.isEmpty) &&
            lrclibCandidateMap.containsKey(key)) {
          final donor = lrclibCandidateMap[key]!;
          updated = updated.copyWith(
            lyrics: donor.lyrics,
            syncedLyrics: donor.syncedLyrics,
            lyricsPermission: donor.lyricsPermission,
          );
        }

        // Enrich cover art if missing
        if ((updated.coverUrl == null || updated.coverUrl!.isEmpty) &&
            mbCandidateMap.containsKey(key)) {
          final donor = mbCandidateMap[key]!;
          updated = updated.copyWith(
            coverUrl: donor.coverUrl,
            coverPermission: donor.coverPermission,
          );
        }

        return updated;
      }).toList();

      final effectiveTitle = title ?? query;

      // Offload ranking and string similarity processing to background isolate
      final ranked = offThread
          ? await rankOffThread(
              candidates: enriched,
              queryTitle: effectiveTitle,
              queryArtist: artist,
              queryAlbum: album,
            )
          : MatchRanker.rank(
              enriched,
              queryTitle: effectiveTitle,
              queryArtist: artist,
              queryAlbum: album,
            );

      // Final stale check after isolate completion
      if (searchId != _currentSearchId) {
        return const [];
      }

      return ranked;
    } finally {
      client?.close();
    }
  }

  /// Fetches binary cover image bytes using the provider associated with the candidate
  /// or directly via HTTP client with size and timeout guards.
  Future<Uint8List?> fetchCover(
    String url, {
    String? sourceProviderId,
    Duration timeout = const Duration(seconds: 8),
    int maxBytes = 5 * 1024 * 1024,
  }) async {
    final client = clientFactory?.call();
    try {
      final provider = providers.firstWhere(
        (p) => p.id == sourceProviderId,
        orElse: () => MusicBrainzMetadataProvider(),
      );
      return await provider.fetchCoverBytes(
        url,
        timeout: timeout,
        maxBytes: maxBytes,
        client: client,
      );
    } finally {
      client?.close();
    }
  }
}
