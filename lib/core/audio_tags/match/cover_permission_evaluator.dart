import 'package:teigi/core/audio_tags/match/content_provenance.dart';

/// Evaluates whether cover art qualifies for local file embedding
/// based on attributable Public Domain or compatible open licensing status.
class CoverPermissionEvaluator {
  static final _openAndPublicDomainKeywords = <String>{
    'musopen',
    'open goldberg',
    'librivox',
    'internet archive',
    'wikimedia',
    'public domain',
    'traditional',
    'bach',
    'beethoven',
    'mozart',
    'pachelbel',
    'chopin',
    'schubert',
    'vivaldi',
    'tchaikovsky',
    'brahms',
    'handel',
  };

  /// Determines cover art provenance and embedding eligibility.
  static ContentProvenance evaluate({
    required String title,
    String? artist,
    String? album,
    String? year,
    String? source,
    bool isExplicitlyPublicDomain = false,
  }) {
    final effectiveSource = source ?? 'Cover Art Archive';

    if (isExplicitlyPublicDomain) {
      return ContentProvenance.publicDomain(
        source: effectiveSource,
        attribution: '$effectiveSource - Public Domain / Open Cultural Record',
      );
    }

    // Check publication date < 1929 (historical public domain releases)
    if (year != null && year.trim().length >= 4) {
      final y = int.tryParse(year.trim().substring(0, 4));
      if (y != null && y < 1929 && y > 0) {
        return ContentProvenance.publicDomain(
          source: effectiveSource,
          attribution: '$effectiveSource (Historical release $y, Public Domain)',
        );
      }
    }

    final combined =
        '${title.toLowerCase()} ${(artist ?? '').toLowerCase()} ${(album ?? '').toLowerCase()}';
    for (final kw in _openAndPublicDomainKeywords) {
      if (combined.contains(kw)) {
        return ContentProvenance.publicDomain(
          source: effectiveSource,
          attribution: '$effectiveSource - Public Domain / Open Access Archive',
        );
      }
    }

    // Standard commercial artwork uploaded to Cover Art Archive
    return ContentProvenance.ineligible(
      source: effectiveSource,
      license: 'Proprietary / All Rights Reserved',
      ineligibilityReason:
          'Artwork copyright retained by original owner; local file embedding is not licensed',
      attribution: effectiveSource,
    );
  }
}
