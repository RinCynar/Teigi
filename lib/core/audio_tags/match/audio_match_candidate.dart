import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/matched_draft_data.dart';

/// Confidence tiers for match candidates.
enum MatchConfidence { high, medium, low }

/// Candidate match item returned from online audio metadata and lyrics services.
class AudioMatchCandidate {
  final String id;
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? year;
  final String? trackNumber;
  final String? coverUrl;
  final String? lyrics;
  final String? wordLyrics;
  final String? ttmlLyrics;
  final String? translatedLyrics;
  final String? romanizedLyrics;
  final String source;
  final double score;
  final MatchConfidence confidence;
  final ContentProvenance metadataProvenance;
  final ContentProvenance coverPermission;
  final ContentProvenance lyricsPermission;
  final String? releaseMbid;
  final String? workerIsolateId;

  const AudioMatchCandidate({
    required this.id,
    required this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.coverUrl,
    this.lyrics,
    this.wordLyrics,
    this.ttmlLyrics,
    this.translatedLyrics,
    this.romanizedLyrics,
    required this.source,
    this.score = 0.0,
    this.confidence = MatchConfidence.medium,
    required this.metadataProvenance,
    required this.coverPermission,
    required this.lyricsPermission,
    this.releaseMbid,
    this.workerIsolateId,
  });

  bool get hasCover => coverUrl != null && coverUrl!.isNotEmpty;
  bool get hasLyrics => [
    lyrics,
    wordLyrics,
    ttmlLyrics,
  ].any((value) => value != null && value.trim().isNotEmpty);
  bool get ranOnWorkerIsolate => workerIsolateId != null;

  AudioMatchCandidate copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? year,
    String? trackNumber,
    String? coverUrl,
    String? lyrics,
    String? wordLyrics,
    String? ttmlLyrics,
    String? translatedLyrics,
    String? romanizedLyrics,
    String? source,
    double? score,
    MatchConfidence? confidence,
    ContentProvenance? metadataProvenance,
    ContentProvenance? coverPermission,
    ContentProvenance? lyricsPermission,
    String? releaseMbid,
    String? workerIsolateId,
  }) {
    return AudioMatchCandidate(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      albumArtist: albumArtist ?? this.albumArtist,
      year: year ?? this.year,
      trackNumber: trackNumber ?? this.trackNumber,
      coverUrl: coverUrl ?? this.coverUrl,
      lyrics: lyrics ?? this.lyrics,
      wordLyrics: wordLyrics ?? this.wordLyrics,
      ttmlLyrics: ttmlLyrics ?? this.ttmlLyrics,
      translatedLyrics: translatedLyrics ?? this.translatedLyrics,
      romanizedLyrics: romanizedLyrics ?? this.romanizedLyrics,
      source: source ?? this.source,
      score: score ?? this.score,
      confidence: confidence ?? this.confidence,
      metadataProvenance: metadataProvenance ?? this.metadataProvenance,
      coverPermission: coverPermission ?? this.coverPermission,
      lyricsPermission: lyricsPermission ?? this.lyricsPermission,
      releaseMbid: releaseMbid ?? this.releaseMbid,
      workerIsolateId: workerIsolateId ?? this.workerIsolateId,
    );
  }
}

/// Granular selection toggles for which metadata fields to apply to the draft.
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
    this.applyCover = false,
    this.applyLyrics = false,
  });

  bool canApplyCover(AudioMatchCandidate candidate) => candidate.hasCover;

  bool canApplyLyrics(AudioMatchCandidate candidate) => candidate.hasLyrics;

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

  /// Applies the selected candidate fields to [existing] draft metadata.
  ///
  /// - Applies selected metadata fields (title, artist, album, etc.).
  /// - When [applyCover] is selected and cover bytes are resolved, updates draft cover.
  /// - When [applyLyrics] is selected and candidate lyrics are present, updates draft lyrics.
  /// - User confirmation in the UI confirms application to the in-memory draft.
  /// - Preserves local fields if the candidate lacks corresponding values or fields are unselected.
  /// - Retains end-to-end provenance and obligations in [AudioMetadata.matchedDraft].
  AudioMetadata applyTo(
    AudioMetadata existing,
    AudioMatchCandidate candidate, {
    Uint8List? resolvedCoverBytes,
  }) {
    final effectiveTitle = applyTitle && candidate.title.trim().isNotEmpty
        ? candidate.title.trim()
        : existing.title;

    final effectiveArtist =
        applyArtist &&
            candidate.artist != null &&
            candidate.artist!.trim().isNotEmpty
        ? candidate.artist!.trim()
        : existing.artist;

    final effectiveAlbum =
        applyAlbum &&
            candidate.album != null &&
            candidate.album!.trim().isNotEmpty
        ? candidate.album!.trim()
        : existing.album;

    final effectiveAlbumArtist =
        applyAlbumArtist &&
            candidate.albumArtist != null &&
            candidate.albumArtist!.trim().isNotEmpty
        ? candidate.albumArtist!.trim()
        : existing.albumArtist;

    final effectiveYear =
        applyYear && candidate.year != null && candidate.year!.trim().isNotEmpty
        ? candidate.year!.trim()
        : existing.year;

    final effectiveTrackNumber =
        applyTrackNumber &&
            candidate.trackNumber != null &&
            candidate.trackNumber!.trim().isNotEmpty
        ? candidate.trackNumber!.trim()
        : existing.trackNumber;

    // Cover art application: apply resolved bytes when applyCover is checked
    final Uint8List? newCoverBytes;
    final String? newCoverMime;
    if (applyCover &&
        resolvedCoverBytes != null &&
        resolvedCoverBytes.isNotEmpty) {
      newCoverBytes = resolvedCoverBytes;
      newCoverMime = 'image/jpeg';
    } else {
      newCoverBytes = existing.coverBytes;
      newCoverMime = existing.coverMime;
    }

    // Lyrics application: apply candidate lyrics when applyLyrics is checked
    final String? newLyrics;
    if (applyLyrics &&
        candidate.lyrics != null &&
        candidate.lyrics!.trim().isNotEmpty) {
      newLyrics = candidate.lyrics!.trim();
    } else {
      newLyrics = existing.lyrics;
    }

    // Assemble list of applied fields
    final applied = <String>{};
    if (applyTitle && candidate.title.trim().isNotEmpty) applied.add('title');
    if (applyArtist &&
        candidate.artist != null &&
        candidate.artist!.trim().isNotEmpty) {
      applied.add('artist');
    }
    if (applyAlbum &&
        candidate.album != null &&
        candidate.album!.trim().isNotEmpty) {
      applied.add('album');
    }
    if (applyAlbumArtist &&
        candidate.albumArtist != null &&
        candidate.albumArtist!.trim().isNotEmpty) {
      applied.add('albumArtist');
    }
    if (applyYear &&
        candidate.year != null &&
        candidate.year!.trim().isNotEmpty) {
      applied.add('year');
    }
    if (applyTrackNumber &&
        candidate.trackNumber != null &&
        candidate.trackNumber!.trim().isNotEmpty) {
      applied.add('trackNumber');
    }
    if (applyCover &&
        resolvedCoverBytes != null &&
        resolvedCoverBytes.isNotEmpty) {
      applied.add('cover');
    }
    if (applyLyrics &&
        candidate.lyrics != null &&
        candidate.lyrics!.trim().isNotEmpty) {
      applied.add('lyrics');
    }

    final obligationsBuffer = StringBuffer();
    obligationsBuffer.writeln(
      'Metadata: ${candidate.metadataProvenance.obligations}',
    );
    if (applied.contains('cover')) {
      obligationsBuffer.writeln(
        'Cover: ${candidate.coverPermission.obligations}',
      );
    }
    if (applied.contains('lyrics')) {
      obligationsBuffer.writeln(
        'Lyrics: ${candidate.lyricsPermission.obligations}',
      );
    }

    final draftData = MatchedDraftData(
      matchId: candidate.id,
      sourceProvider: candidate.source,
      metadataProvenance: candidate.metadataProvenance,
      coverProvenance: candidate.coverPermission,
      lyricsProvenance: candidate.lyricsPermission,
      matchedAt: DateTime.now(),
      candidateTitle: candidate.title,
      candidateArtist: candidate.artist,
      candidateAlbum: candidate.album,
      appliedFields: applied,
      obligationsNotice: obligationsBuffer.toString().trim(),
      isDraftOnly: true,
    );

    return existing.copyWith(
      title: effectiveTitle,
      artist: effectiveArtist,
      album: effectiveAlbum,
      albumArtist: effectiveAlbumArtist,
      year: effectiveYear,
      trackNumber: effectiveTrackNumber,
      coverBytes: newCoverBytes,
      coverMime: newCoverMime,
      lyrics: newLyrics,
      matchedDraft: draftData,
    );
  }
}

