/// Permission and eligibility status of online metadata/media for local file embedding.
enum PermissionStatus {
  /// Permitted for local file embedding (public domain, CC0, compatible open license, or explicitly authorized).
  eligible,

  /// Ineligible for local file embedding (proprietary copyright without embedding license, terms prohibiting local storage, or unverified upload).
  ineligible,
}

/// Provenance, licensing, and attribution metadata for matched audio content.
class ContentProvenance {
  final String
  source; // e.g. 'MusicBrainz', 'Cover Art Archive (Musopen)', 'LRCLIB'
  final String
  license; // e.g. 'CC0 1.0 Universal', 'Public Domain', 'Proprietary / All Rights Reserved'
  final String? attribution;
  final String
  obligations; // e.g. 'None (CC0 1.0 Public Domain Dedication). Attribution retained.'
  final PermissionStatus status;
  final String? ineligibilityReason;

  const ContentProvenance({
    required this.source,
    required this.license,
    this.attribution,
    required this.obligations,
    required this.status,
    this.ineligibilityReason,
  });

  bool get isEligible => status == PermissionStatus.eligible;

  const ContentProvenance.openMetadata({
    this.source = 'MusicBrainz',
    this.license = 'CC0 1.0 Universal',
    this.attribution =
        'MetaBrainz Foundation (CC0 1.0 Public Domain Dedication)',
    this.obligations =
        'None (CC0 1.0 Universal Dedication). Attribution retained.',
  }) : status = PermissionStatus.eligible,
       ineligibilityReason = null;

  const ContentProvenance.publicDomain({
    required this.source,
    this.license = 'Public Domain',
    required this.attribution,
    this.obligations =
        'None (Public Domain). Attribution preserved in metadata.',
  }) : status = PermissionStatus.eligible,
       ineligibilityReason = null;

  const ContentProvenance.compatibleOpen({
    required this.source,
    required this.license,
    required this.attribution,
    required this.obligations,
  }) : status = PermissionStatus.eligible,
       ineligibilityReason = null;

  const ContentProvenance.ineligible({
    required this.source,
    this.license = 'Proprietary / All Rights Reserved',
    required this.ineligibilityReason,
    this.attribution,
    this.obligations =
        'Preview only. Do not embed into audio files without publisher license.',
  }) : status = PermissionStatus.ineligible;

  @override
  String toString() =>
      'ContentProvenance(source: $source, license: $license, status: $status, reason: $ineligibilityReason)';
}
