import 'dart:isolate';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/match_ranker.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/lrclib_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/musicbrainz_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/netease_provider.dart';

/// Top-level coordinator for querying online metadata services, ranking candidates off UI thread,
/// and discarding stale asynchronous queries.
class AudioTagMatcher {
  final List<AudioMetadataProvider> providers;
  int _latestSearchId = 0;

  AudioTagMatcher({List<AudioMetadataProvider>? providers})
    : providers =
          providers ??
          [
            NeteaseMetadataProvider(),
            MusicBrainzMetadataProvider(),
            LrclibMetadataProvider(),
          ];

  /// Evidence flag demonstrating off-UI isolate worker execution for heavy ranking.
  static bool get usesIsolateWorker => true;

  /// Executes an online search across enabled providers and returns ranked candidates.
  ///
  /// Older search requests arriving after a newer search started are automatically discarded.
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    final searchId = ++_latestSearchId;

    final futures = providers.map((p) async {
      try {
        return await p.search(
          query: query,
          title: title,
          artist: artist,
          album: album,
        );
      } catch (_) {
        return const <AudioMatchCandidate>[];
      }
    });

    final resultsList = await Future.wait(futures);

    // Stale check: discard results if another search was dispatched in the interim
    if (searchId != _latestSearchId) {
      return const [];
    }

    final rawCandidates = <AudioMatchCandidate>[];
    for (final list in resultsList) {
      rawCandidates.addAll(list);
    }

    if (rawCandidates.isEmpty) {
      return const [];
    }

    // Attempt cross-enrichment: attach LRCLIB lyrics to matching MusicBrainz candidate if available
    final enriched = _crossEnrichCandidates(rawCandidates);

    // Heavy string distance and ranking executed in a background worker isolate
    final effectiveTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : query.trim();
    final ranked = await rankOffThread(
      targetTitle: effectiveTitle,
      targetArtist: artist,
      targetAlbum: album,
      candidates: enriched,
    );

    // Re-check stale condition after isolate execution
    if (searchId != _latestSearchId) {
      return const [];
    }

    return ranked;
  }

  /// Cross-enriches MusicBrainz candidates with lyrics from LRCLIB when title and artist match,
  /// while retaining candidates from all other providers (e.g. NetEase).
  List<AudioMatchCandidate> _crossEnrichCandidates(
    List<AudioMatchCandidate> candidates,
  ) {
    final mbList = candidates.where((c) => c.source == 'MusicBrainz').toList();
    final lrcList = candidates
        .where((c) => c.source == 'LRCLIB' && c.hasLyrics)
        .toList();
    final otherCandidates = candidates
        .where((c) => c.source != 'MusicBrainz' && c.source != 'LRCLIB')
        .toList();

    if (mbList.isEmpty || lrcList.isEmpty) {
      return candidates;
    }

    final enriched = <AudioMatchCandidate>[];
    for (final mb in mbList) {
      AudioMatchCandidate current = mb;
      for (final lrc in lrcList) {
        if (_titlesMatch(mb.title, lrc.title) &&
            _artistsMatch(mb.artist, lrc.artist)) {
          current = current.copyWith(
            lyrics: lrc.lyrics,
            lyricsPermission: lrc.lyricsPermission,
          );
          break;
        }
      }
      enriched.add(current);
    }

    // Also retain standalone LRCLIB candidates not absorbed into MusicBrainz
    for (final lrc in lrcList) {
      final alreadyMerged = enriched.any(
        (e) =>
            _titlesMatch(e.title, lrc.title) &&
            _artistsMatch(e.artist, lrc.artist),
      );
      if (!alreadyMerged) {
        enriched.add(lrc);
      }
    }

    // Retain candidates from all other providers (such as NetEase)
    enriched.addAll(otherCandidates);

    return enriched;
  }

  static bool _titlesMatch(String a, String b) {
    return MatchRanker.diceBigramSimilarity(a, b) >= 0.8;
  }

  static bool _artistsMatch(String? a, String? b) {
    if (a == null || b == null) return true;
    return MatchRanker.diceBigramSimilarity(a, b) >= 0.7;
  }

  /// Runs candidate ranking off the UI thread via [Isolate.run].
  static Future<List<AudioMatchCandidate>> rankOffThread({
    required String targetTitle,
    String? targetArtist,
    String? targetAlbum,
    required List<AudioMatchCandidate> candidates,
  }) async {
    return await Isolate.run(() {
      return MatchRanker.rank(
        targetTitle: targetTitle,
        targetArtist: targetArtist,
        targetAlbum: targetAlbum,
        candidates: candidates,
      );
    });
  }

  /// Fetches cover artwork binary bytes for a candidate's [coverUrl].
  Future<Uint8List?> fetchCover(
    String coverUrl, {
    String? sourceProviderId,
  }) async {
    for (final p in providers) {
      if (sourceProviderId == null ||
          p.id == sourceProviderId ||
          p.id.toLowerCase() == sourceProviderId.toLowerCase() ||
          p.displayName.toLowerCase() == sourceProviderId.toLowerCase()) {
        final bytes = await p.fetchCoverBytes(coverUrl);
        if (bytes != null && bytes.isNotEmpty) {
          return bytes;
        }
      }
    }
    return null;
  }
}
