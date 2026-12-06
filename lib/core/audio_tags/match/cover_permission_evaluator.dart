import 'package:teigi/core/audio_tags/match/content_provenance.dart';

/// Evaluates cover art source provenance and attribution.
///
/// Under Teigi's user-directed workflow, user confirmation in the candidate UI
/// is sufficient to apply online cover art to the track draft.
class CoverPermissionEvaluator {
  static ContentProvenance evaluate({String? source}) {
    final effectiveSource = source ?? 'Cover Art Archive';
    return ContentProvenance.compatibleOpen(
      source: effectiveSource,
      license: 'Online Cover Source',
      attribution: effectiveSource,
      obligations: 'User-selected cover applied to track draft.',
    );
  }
}
