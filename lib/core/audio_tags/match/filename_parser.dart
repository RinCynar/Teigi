import 'package:path/path.dart' as p;
import 'package:teigi/core/audio_tags/audio_metadata.dart';

enum QuerySource { tags, filename, manual }

/// Structured result of parsing an audio file name.
class FilenameParsedQuery {
  final String? title;
  final String? artist;
  final String? trackNumber;
  final String rawFilename;

  const FilenameParsedQuery({
    this.title,
    this.artist,
    this.trackNumber,
    required this.rawFilename,
  });
}

/// Resolved search query taking tags vs filename precedence into account.
class SearchQueryResolution {
  final String title;
  final String? artist;
  final String? album;
  final String query;
  final QuerySource source;

  const SearchQueryResolution({
    required this.title,
    this.artist,
    this.album,
    required this.query,
    required this.source,
  });
}

/// Utility for extracting clean metadata query components from filenames
/// and resolving precedence between existing audio tags and filenames.
class FilenameParser {
  static final _extRegex = RegExp(
    r'\.(mp3|flac|m4a|ogg|opus|wav|aac|wma|aiff?)$',
    caseSensitive: false,
  );

  static final _trackPrefixRegex = RegExp(r'^\s*(\d{1,3})[\s._-]+(?!\d)(.*)$');

  static final _bracketTagsRegex = RegExp(
    r'\[(?:FLAC|Lossless|HQ|Hi-Res|320kbps|320k|256k|128k|1080p|720p|Official|Explicit|Single|EP)\]',
    caseSensitive: false,
  );

  static final _parenTagsRegex = RegExp(
    r'\((?:Official\s*(?:Music\s*)?Video|Official\s*Audio|Lyric\s*Video|Live(?:\s+at\s+.*)?|Remastered(?:\s+\d{4})?|Remaster|Audio|320\s*kbps)\)',
    caseSensitive: false,
  );

  /// Parses a raw filename or file path into artist, title, and track number.
  static FilenameParsedQuery parse(String filenameOrPath) {
    var name = p.basename(filenameOrPath);
    name = name.replaceAll(_extRegex, '').trim();

    name = name.replaceAll(_bracketTagsRegex, ' ');
    name = name.replaceAll(_parenTagsRegex, ' ');

    String? trackNumber;
    final trackMatch = _trackPrefixRegex.firstMatch(name);
    if (trackMatch != null) {
      trackNumber = trackMatch.group(1);
      name = trackMatch.group(2) ?? '';
    }

    name = name.replaceAll('_', ' ');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();

    // Check for standard "Artist - Title" separator
    final delimiterMatch = RegExp(r'\s+[-–—]\s+').firstMatch(name);
    if (delimiterMatch != null) {
      final left = name.substring(0, delimiterMatch.start).trim();
      final right = name.substring(delimiterMatch.end).trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        return FilenameParsedQuery(
          artist: left,
          title: right,
          trackNumber: trackNumber,
          rawFilename: filenameOrPath,
        );
      }
    }

    return FilenameParsedQuery(
      title: name.isNotEmpty ? name : p.basenameWithoutExtension(filenameOrPath),
      artist: null,
      trackNumber: trackNumber,
      rawFilename: filenameOrPath,
    );
  }

  /// Resolves search terms according to precedence:
  /// 1. Prior metadata tags (title and artist) if present.
  /// 2. Filename parsing fallback if tags are absent or empty.
  static SearchQueryResolution resolveSearchQuery({
    AudioMetadata? metadata,
    required String filename,
  }) {
    if (metadata != null &&
        metadata.title != null &&
        metadata.title!.trim().isNotEmpty) {
      final title = metadata.title!.trim();
      final artist = metadata.artist?.trim();
      final album = metadata.album?.trim();
      final query = (artist != null && artist.isNotEmpty) ? '$artist $title' : title;
      return SearchQueryResolution(
        title: title,
        artist: (artist?.isNotEmpty == true) ? artist : null,
        album: (album?.isNotEmpty == true) ? album : null,
        query: query,
        source: QuerySource.tags,
      );
    }

    final parsed = parse(filename);
    final title = (parsed.title != null && parsed.title!.isNotEmpty)
        ? parsed.title!
        : p.basenameWithoutExtension(filename);
    final artist = parsed.artist;
    final query = (artist != null && artist.isNotEmpty) ? '$artist $title' : title;
    return SearchQueryResolution(
      title: title,
      artist: artist,
      album: null,
      query: query,
      source: QuerySource.filename,
    );
  }
}
