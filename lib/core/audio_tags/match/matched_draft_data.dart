import 'package:teigi/core/audio_tags/match/content_provenance.dart';

/// Retains end-to-end source provenance, rights attribution, and draft state
/// across search matching, candidate selection, draft application, and eventual save.
class MatchedDraftData {
  final String matchId;
  final String sourceProvider;
  final ContentProvenance metadataProvenance;
  final ContentProvenance coverProvenance;
  final ContentProvenance lyricsProvenance;
  final DateTime matchedAt;
  final String candidateTitle;
  final String? candidateArtist;
  final String? candidateAlbum;
  final Set<String> appliedFields;
  final String obligationsNotice;
  final bool isDraftOnly;

  const MatchedDraftData({
    required this.matchId,
    required this.sourceProvider,
    required this.metadataProvenance,
    required this.coverProvenance,
    required this.lyricsProvenance,
    required this.matchedAt,
    required this.candidateTitle,
    this.candidateArtist,
    this.candidateAlbum,
    required this.appliedFields,
    required this.obligationsNotice,
    this.isDraftOnly = true,
  });

  /// Short summary description for UI badges and inspector.
  String get summaryText {
    final fields = appliedFields.join(', ');
    return 'Draft: $candidateTitle [$fields] via $sourceProvider';
  }
}
