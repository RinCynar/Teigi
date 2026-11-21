import 'package:path/path.dart' as p;

/// Result of parsing an audio file name into candidate title and artist tags.
class ParsedFilename {
  final String title;
  final String? artist;
  final String? trackNumber;

  const ParsedFilename({required this.title, this.artist, this.trackNumber});

  @override
  String toString() =>
      'ParsedFilename(title: $title, artist: $artist, trackNumber: $trackNumber)';
}

/// Utility for extracting title, artist, and track numbers from filenames while cleaning common noise.
class FilenameParser {
  static final _noisePatterns = [
    RegExp(
      r'\[[^\]]*(?:1080p|720p|4k|hd|official|lyrics?|video|audio|remastered|flac|mp3|320kbps|explicit)[^\]]*\]',
      caseSensitive: false,
    ),
    RegExp(
      r'\([^)]*(?:official|lyrics?|video|audio|remastered|live|cover)[^)]*\)',
      caseSensitive: false,
    ),
    RegExp(r'_\d{8,}_\d+'), // timestamp/id suffixes
    RegExp(r'\{[^\}]*\}'), // bracketed ids
  ];

  static final _trackPrefixPattern = RegExp(r'^(\d{1,3})[\s\.\-_]+');

  /// Parses a raw audio filename (or path) into structured metadata candidates.
  static ParsedFilename parse(String filePathOrName) {
    var base = p.basenameWithoutExtension(filePathOrName);

    // 1. Strip common bracketed noise
    for (final pattern in _noisePatterns) {
      base = base.replaceAll(pattern, ' ');
    }

    // 2. Extract leading track number if present
    String? trackNumber;
    final trackMatch = _trackPrefixPattern.firstMatch(base.trim());
    if (trackMatch != null) {
      trackNumber = trackMatch.group(1);
      base = base.trim().substring(trackMatch.group(0)!.length);
    }

    // 3. Normalize multiple whitespace and underscores
    base = base.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

    // 4. Detect delimiter separating Artist and Title (e.g. ' - ', ' – ', ' — ')
    const delimiters = [' - ', ' – ', ' — '];
    for (final delim in delimiters) {
      if (base.contains(delim)) {
        final parts = base.split(delim);
        if (parts.length >= 2) {
          final part0 = parts[0].trim();
          final part1 = parts.sublist(1).join(delim).trim();
          if (part0.isNotEmpty && part1.isNotEmpty) {
            return ParsedFilename(
              artist: part0,
              title: part1,
              trackNumber: trackNumber,
            );
          }
        }
      }
    }

    return ParsedFilename(
      title: base.isEmpty ? p.basenameWithoutExtension(filePathOrName) : base,
      trackNumber: trackNumber,
    );
  }

  /// Resolves the effective search query:
  /// Prioritizes existing tag title/artist; falls back to parsed filename if tags are empty.
  static String resolveQuery({
    required String fileName,
    String? existingTitle,
    String? existingArtist,
  }) {
    final title = existingTitle?.trim();
    final artist = existingArtist?.trim();

    if (title != null && title.isNotEmpty) {
      if (artist != null && artist.isNotEmpty) {
        return '$title $artist';
      }
      return title;
    }

    final parsed = parse(fileName);
    if (parsed.artist != null && parsed.artist!.isNotEmpty) {
      return '${parsed.title} ${parsed.artist}';
    }
    return parsed.title;
  }
}
