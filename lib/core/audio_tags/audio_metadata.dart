import 'dart:typed_data';

/// Data model representing read-only audio metadata extracted from local audio files.
class AudioMetadata {
  final String path;
  final String format; // 'mp3', 'flac', 'm4a', 'ogg'
  final int fileSize;
  final String? title;
  final String? artist;
  final String? album;
  final String? trackNumber;
  final String? albumArtist;
  final String? year;
  final String? lyrics;
  final Uint8List? coverBytes;
  final String? coverMime;
  final String? error;

  const AudioMetadata({
    required this.path,
    required this.format,
    required this.fileSize,
    this.title,
    this.artist,
    this.album,
    this.trackNumber,
    this.albumArtist,
    this.year,
    this.lyrics,
    this.coverBytes,
    this.coverMime,
    this.error,
  });

  bool get hasError => error != null;
  bool get hasCover => coverBytes != null && coverBytes!.isNotEmpty;
  bool get hasLyrics => lyrics != null && lyrics!.trim().isNotEmpty;
}
