import 'package:teigi/core/audio_tags/match/content_provenance.dart';

/// Evaluates whether matched lyrics qualify for local file embedding
/// based on attributable Public Domain or compatible licensing status.
class LyricsPermissionEvaluator {
  static final _publicDomainTitles = <String>{
    'silent night',
    'amazing grace',
    'auld lang syne',
    'greensleeves',
    'ode to joy',
    'jingle bells',
    'the star spangled banner',
    'star spangled banner',
    'scarborough fair',
    'hark the herald angels sing',
    'joy to the world',
    'swing low sweet chariot',
    'o holy night',
    'down in the river to pray',
    'wayfaring stranger',
    'oh susanna',
    'danny boy',
    'house of the rising sun',
    'the house of the rising sun',
    'shenandoah',
    'michael row the boat ashore',
    'nearer my god to thee',
    'what child is this',
    'ave maria',
    'we wish you a merry christmas',
    'deck the halls',
    'god rest ye merry gentlemen',
    'the first noel',
    'twinkle twinkle little star',
  };

  static final _publicDomainComposers = <String>{
    'johann sebastian bach',
    'j.s. bach',
    'bach',
    'ludwig van beethoven',
    'beethoven',
    'wolfgang amadeus mozart',
    'mozart',
    'franz schubert',
    'schubert',
    'george frideric handel',
    'handel',
    'johannes brahms',
    'brahms',
    'pyotr ilyich tchaikovsky',
    'tchaikovsky',
    'antonio vivaldi',
    'vivaldi',
    'franz liszt',
    'liszt',
    'frederic chopin',
    'chopin',
    'giuseppe verdi',
    'verdi',
    'richard wagner',
    'wagner',
    'johann pachelbel',
    'pachelbel',
    'traditional',
    'public domain',
    'traditional folk',
    'folk traditional',
  };

  /// Determines lyrics provenance and embedding eligibility.
  static ContentProvenance evaluate({
    required String title,
    String? artist,
    String? year,
    String? source,
  }) {
    final effectiveSource = source ?? 'LRCLIB';
    final cleanTitle = _normalize(title);
    final cleanArtist = artist != null ? _normalize(artist) : '';

    // Check pre-1929 publication date if available
    if (year != null && year.trim().length >= 4) {
      final y = int.tryParse(year.trim().substring(0, 4));
      if (y != null && y < 1929 && y > 0) {
        return ContentProvenance.publicDomain(
          source: effectiveSource,
          attribution: 'Public Domain (published $y, prior to 1929)',
        );
      }
    }

    // Check well-known public domain compositions and hymns
    for (final pd in _publicDomainTitles) {
      if (cleanTitle.contains(pd) || pd.contains(cleanTitle)) {
        return ContentProvenance.publicDomain(
          source: effectiveSource,
          attribution: 'Public Domain (traditional / pre-1929 composition)',
        );
      }
    }

    // Check classical composers & traditional indicators
    for (final composer in _publicDomainComposers) {
      if (cleanArtist.contains(composer) || cleanTitle.contains(composer)) {
        return ContentProvenance.publicDomain(
          source: effectiveSource,
          attribution: 'Public Domain (classical / traditional work)',
        );
      }
    }

    // Modern or unverified lyrics: ineligible for local file embedding
    return ContentProvenance.ineligible(
      source: effectiveSource,
      license: 'Proprietary / Unverified Copyright',
      ineligibilityReason:
          'Modern copyrighted lyrics lack publisher embedding license',
      attribution: effectiveSource,
    );
  }

  static String _normalize(String s) {
    return s
        .toLowerCase()
        .replaceAll(RegExp(r'''[.,\/#!$%\^&\*;:{}=\-_`~()\[\]'"]'''), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
