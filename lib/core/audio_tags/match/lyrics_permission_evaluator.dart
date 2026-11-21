import 'package:teigi/core/audio_tags/match/content_provenance.dart';

/// Evaluates lyrics source provenance and attribution.
///
/// Under Teigi's user-directed workflow, user confirmation in the candidate UI
/// is sufficient to apply online lyrics to the track draft.
class LyricsPermissionEvaluator {
  static ContentProvenance evaluate({required String? lyrics, String? source}) {
    final effectiveSource = source ?? 'LRCLIB';
    if (lyrics == null || lyrics.trim().isEmpty) {
      return ContentProvenance.ineligible(
        source: effectiveSource,
        license: 'None',
        ineligibilityReason: 'No lyrics provided by service',
      );
    }

    return ContentProvenance.compatibleOpen(
      source: effectiveSource,
      license: 'Community Lyrics',
      attribution: effectiveSource,
      obligations: 'User-selected lyrics applied to track draft.',
    );
  }
}
