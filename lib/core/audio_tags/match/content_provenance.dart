/// Permission and eligibility status of online metadata/media for local file embedding.
enum PermissionStatus {
  /// Permitted for local file embedding (public domain, CC0, compatible open license, or explicitly authorized).
  eligible,

  /// Ineligible for local file embedding (proprietary copyright without embedding license, terms prohibiting local storage, or unverified community upload).
  ineligible,
}

/// Provenance and licensing metadata for matched audio content.
class ContentProvenance {
  final String source; // e.g. 'MusicBrainz', 'Cover Art Archive', 'LRCLIB'
  final String license; // e.g. 'CC0 1.0 Universal', 'Public Domain', 'Proprietary / All Rights Reserved'
  final String? attribution;
  final PermissionStatus status;
  final String? ineligibilityReason;

  const ContentProvenance({
    required this.source,
    required this.license,
    this.attribution,
    required this.status,
    this.ineligibilityReason,
  });

  bool get isEligible => status == PermissionStatus.eligible;

  const ContentProvenance.openMetadata({
    this.source = 'MusicBrainz',
    this.license = 'CC0 1.0 Universal',
    this.attribution = 'MetaBrainz Foundation (CC0 1.0 Public Domain Dedication)',
  })  : status = PermissionStatus.eligible,
        ineligibilityReason = null;

  const ContentProvenance.publicDomain({
    required this.source,
    this.license = 'Public Domain',
    this.attribution,
  })  : status = PermissionStatus.eligible,
        ineligibilityReason = null;

  const ContentProvenance.compatibleOpen({
    required this.source,
    required this.license,
    this.attribution,
  })  : status = PermissionStatus.eligible,
        ineligibilityReason = null;

  const ContentProvenance.ineligible({
    required this.source,
    this.license = 'Proprietary / All Rights Reserved',
    required this.ineligibilityReason,
    this.attribution,
  })  : status = PermissionStatus.ineligible;

  @override
  String toString() =>
      'ContentProvenance(source: $source, license: $license, status: $status, reason: $ineligibilityReason)';
}
