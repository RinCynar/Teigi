import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';

/// Specification for modifying audio file tags.
///
/// Unset fields (null) will preserve the existing values in the audio file.
/// To explicitly remove embedded cover art or lyrics, set [clearCover] or [clearLyrics] to `true`.
/// To clear text fields, an empty string `""` can be provided.
class AudioTagEdit {
  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? year;
  final String? trackNumber;
  final String? lyrics;
  final Uint8List? coverBytes;
  final String? coverMime;

  /// Whether to explicitly clear/remove the embedded cover image.
  final bool clearCover;

  /// Whether to explicitly clear/remove embedded lyrics.
  final bool clearLyrics;

  const AudioTagEdit({
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.lyrics,
    this.coverBytes,
    this.coverMime,
    this.clearCover = false,
    this.clearLyrics = false,
  });

  /// Creates an [AudioTagEdit] pre-populated from existing [AudioMetadata].
  factory AudioTagEdit.fromMetadata(AudioMetadata metadata) {
    return AudioTagEdit(
      title: metadata.title,
      artist: metadata.artist,
      album: metadata.album,
      albumArtist: metadata.albumArtist,
      year: metadata.year,
      trackNumber: metadata.trackNumber,
      lyrics: metadata.lyrics,
      coverBytes: metadata.coverBytes,
      coverMime: metadata.coverMime,
    );
  }

  AudioTagEdit copyWith({
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? year,
    String? trackNumber,
    String? lyrics,
    Uint8List? coverBytes,
    String? coverMime,
    bool? clearCover,
    bool? clearLyrics,
  }) {
    return AudioTagEdit(
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      albumArtist: albumArtist ?? this.albumArtist,
      year: year ?? this.year,
      trackNumber: trackNumber ?? this.trackNumber,
      lyrics: lyrics ?? this.lyrics,
      coverBytes: coverBytes ?? this.coverBytes,
      coverMime: coverMime ?? this.coverMime,
      clearCover: clearCover ?? this.clearCover,
      clearLyrics: clearLyrics ?? this.clearLyrics,
    );
  }
}
