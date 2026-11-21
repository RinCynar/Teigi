import 'dart:io';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';

/// Abstract contract for online audio metadata and lyrics providers.
abstract class AudioMetadataProvider {
  /// Unique identifier (e.g. 'itunes', 'lrclib', 'musicbrainz').
  String get id;

  /// User-visible display name.
  String get name;

  /// Executes online search with query parameters.
  /// Bounded by timeout and network response limits.
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
    Duration timeout = const Duration(seconds: 8),
    HttpClient? client,
  });

  /// Fetches binary cover image bytes from remote URL with bounded size and timeout.
  Future<Uint8List?> fetchCoverBytes(
    String url, {
    Duration timeout = const Duration(seconds: 8),
    int maxBytes = 5 * 1024 * 1024,
    HttpClient? client,
  });
}
