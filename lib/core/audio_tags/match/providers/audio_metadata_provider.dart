import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';

/// Abstract contract for remote music metadata, lyrics, and cover art services.
abstract class AudioMetadataProvider {
  String get id;
  String get displayName;

  /// Queries the service for candidate song metadata.
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  });

  /// Fetches raw binary cover image bytes from the provider's storage.
  Future<Uint8List?> fetchCoverBytes(String coverUrl);
}
