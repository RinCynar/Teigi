import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';

/// Confidence level for a metadata match candidate based on similarity score.
enum MatchConfidence { high, medium, low }

/// Represents an online music metadata match candidate with full permissions and provenance metadata.
class AudioMatchCandidate {
  final String id;
  final String source; // 'musicbrainz', 'lrclib'
  final String sourceDisplayName;
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? year;
  final String? trackNumber;
  final String? coverUrl;
  final Uint8List? coverBytes;
  final String? coverMime;
  final String? lyrics;
  final String? syncedLyrics;
  final double score;
  final MatchConfidence confidence;

  /// Licensing provenance and permissions for metadata and media assets.
  final ContentProvenance metadataProvenance;
  final ContentProvenance coverPermission;
  final ContentProvenance lyricsPermission;

  const AudioMatchCandidate({
    required this.id,
    required this.source,
    required this.sourceDisplayName,
    required this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.coverUrl,
    this.coverBytes,
    this.coverMime,
    this.lyrics,
    this.syncedLyrics,
    this.score = 0.0,
    this.confidence = MatchConfidence.low,
    this.metadataProvenance = const ContentProvenance.openMetadata(),
    this.coverPermission = const ContentProvenance.ineligible(
      source: 'Cover Art Archive',
      ineligibilityReason: 'Artwork copyright retained by owner',
    ),
    this.lyricsPermission = const ContentProvenance.ineligible(
      source: 'LRCLIB',
      ineligibilityReason: 'Lyrics lack verified publisher embedding license',
    ),
  });

  bool get hasCover =>
      (coverBytes != null && coverBytes!.isNotEmpty) ||
      (coverUrl != null && coverUrl!.isNotEmpty);

  bool get hasLyrics => lyrics != null && lyrics!.trim().isNotEmpty;

  /// Whether cover art is legally eligible for persistent local file embedding.
  bool get canApplyCover => coverPermission.isEligible && hasCover;

  /// Whether lyrics are legally eligible for persistent local file embedding.
  bool get canApplyLyrics => lyricsPermission.isEligible && hasLyrics;

  AudioMatchCandidate copyWith({
    String? id,
    String? source,
    String? sourceDisplayName,
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? year,
    String? trackNumber,
    String? coverUrl,
    Uint8List? coverBytes,
    String? coverMime,
    String? lyrics,
    String? syncedLyrics,
    double? score,
    MatchConfidence? confidence,
    ContentProvenance? metadataProvenance,
    ContentProvenance? coverPermission,
    ContentProvenance? lyricsPermission,
  }) {
    return AudioMatchCandidate(
      id: id ?? this.id,
      source: source ?? this.source,
      sourceDisplayName: sourceDisplayName ?? this.sourceDisplayName,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      albumArtist: albumArtist ?? this.albumArtist,
      year: year ?? this.year,
      trackNumber: trackNumber ?? this.trackNumber,
      coverUrl: coverUrl ?? this.coverUrl,
      coverBytes: coverBytes ?? this.coverBytes,
      coverMime: coverMime ?? this.coverMime,
      lyrics: lyrics ?? this.lyrics,
      syncedLyrics: syncedLyrics ?? this.syncedLyrics,
      score: score ?? this.score,
      confidence: confidence ?? this.confidence,
      metadataProvenance: metadataProvenance ?? this.metadataProvenance,
      coverPermission: coverPermission ?? this.coverPermission,
      lyricsPermission: lyricsPermission ?? this.lyricsPermission,
    );
  }
}

/// User selection of which candidate fields to apply to local in-memory drafts.
/// Enforces permission gating so only content permitted for local embedding is applied.
class MatchFieldSelection {
  final bool applyTitle;
  final bool applyArtist;
  final bool applyAlbum;
  final bool applyAlbumArtist;
  final bool applyYear;
  final bool applyTrackNumber;
  final bool applyCover;
  final bool applyLyrics;

  const MatchFieldSelection({
    this.applyTitle = true,
    this.applyArtist = true,
    this.applyAlbum = true,
    this.applyAlbumArtist = true,
    this.applyYear = true,
    this.applyTrackNumber = true,
    this.applyCover = true,
    this.applyLyrics = true,
  });

  MatchFieldSelection copyWith({
    bool? applyTitle,
    bool? applyArtist,
    bool? applyAlbum,
    bool? applyAlbumArtist,
    bool? applyYear,
    bool? applyTrackNumber,
    bool? applyCover,
    bool? applyLyrics,
  }) {
    return MatchFieldSelection(
      applyTitle: applyTitle ?? this.applyTitle,
      applyArtist: applyArtist ?? this.applyArtist,
      applyAlbum: applyAlbum ?? this.applyAlbum,
      applyAlbumArtist: applyAlbumArtist ?? this.applyAlbumArtist,
      applyYear: applyYear ?? this.applyYear,
      applyTrackNumber: applyTrackNumber ?? this.applyTrackNumber,
      applyCover: applyCover ?? this.applyCover,
      applyLyrics: applyLyrics ?? this.applyLyrics,
    );
  }

  /// Explicitly applies selected candidate fields to [existing] in-memory metadata.
  ///
  /// CRITICAL PERMISSION & PRESERVATION RULES:
  /// - Only content permitted for local file embedding is eligible to apply.
  /// - If [candidate.coverPermission.isEligible] is false or [applyCover] is false,
  ///   [existing.coverBytes] and [existing.coverMime] remain strictly unchanged.
  /// - If [candidate.lyricsPermission.isEligible] is false or [applyLyrics] is false,
  ///   [existing.lyrics] remains strictly unchanged.
  /// - Existing local values are preserved whenever the candidate lacks them.
  AudioMetadata applyTo(
    AudioMetadata existing,
    AudioMatchCandidate candidate, {
    Uint8List? resolvedCoverBytes,
    String? resolvedCoverMime,
  }) {
    final newTitle = (applyTitle && candidate.title.trim().isNotEmpty)
        ? candidate.title.trim()
        : existing.title;

    final newArtist =
        (applyArtist && candidate.artist?.trim().isNotEmpty == true)
            ? candidate.artist!.trim()
            : existing.artist;

    final newAlbum =
        (applyAlbum && candidate.album?.trim().isNotEmpty == true)
            ? candidate.album!.trim()
            : existing.album;

    final newAlbumArtist =
        (applyAlbumArtist && candidate.albumArtist?.trim().isNotEmpty == true)
            ? candidate.albumArtist!.trim()
            : existing.albumArtist;

    final newYear =
        (applyYear && candidate.year?.trim().isNotEmpty == true)
            ? candidate.year!.trim()
            : existing.year;

    final newTrackNumber =
        (applyTrackNumber && candidate.trackNumber?.trim().isNotEmpty == true)
            ? candidate.trackNumber!.trim()
            : existing.trackNumber;

    // Cover gating: only permitted content is eligible to apply.
    // If candidate has no eligible cover, existing local cover is preserved!
    Uint8List? newCoverBytes = existing.coverBytes;
    String? newCoverMime = existing.coverMime;

    if (applyCover && candidate.coverPermission.isEligible) {
      if (resolvedCoverBytes != null && resolvedCoverBytes.isNotEmpty) {
        newCoverBytes = resolvedCoverBytes;
        newCoverMime = resolvedCoverMime ?? 'image/jpeg';
      } else if (candidate.coverBytes != null &&
          candidate.coverBytes!.isNotEmpty) {
        newCoverBytes = candidate.coverBytes;
        newCoverMime = resolvedCoverMime ?? candidate.coverMime ?? 'image/jpeg';
      }
    }

    // Lyrics gating: only permitted lyrics are eligible to apply.
    // If candidate has no eligible lyrics, existing local lyrics are preserved!
    String? newLyrics = existing.lyrics;

    if (applyLyrics && candidate.lyricsPermission.isEligible) {
      if (candidate.lyrics?.trim().isNotEmpty == true) {
        newLyrics = candidate.lyrics!.trim();
      }
    }

    return existing.copyWith(
      title: newTitle,
      artist: newArtist,
      album: newAlbum,
      albumArtist: newAlbumArtist,
      year: newYear,
      trackNumber: newTrackNumber,
      coverBytes: newCoverBytes,
      coverMime: newCoverMime,
      lyrics: newLyrics,
    );
  }
}
