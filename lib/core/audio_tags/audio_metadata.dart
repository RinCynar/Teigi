import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/matched_draft_data.dart';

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
  final MatchedDraftData? matchedDraft;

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
    this.matchedDraft,
  });

  bool get hasError => error != null;
  bool get hasCover => coverBytes != null && coverBytes!.isNotEmpty;
  bool get hasLyrics => lyrics != null && lyrics!.trim().isNotEmpty;
  bool get hasMatchedDraft => matchedDraft != null;

  AudioMetadata copyWith({
    String? path,
    String? format,
    int? fileSize,
    String? title,
    String? artist,
    String? album,
    String? trackNumber,
    String? albumArtist,
    String? year,
    String? lyrics,
    Uint8List? coverBytes,
    String? coverMime,
    String? error,
    MatchedDraftData? matchedDraft,
    bool clearCover = false,
    bool clearLyrics = false,
    bool clearMatchedDraft = false,
  }) {
    return AudioMetadata(
      path: path ?? this.path,
      format: format ?? this.format,
      fileSize: fileSize ?? this.fileSize,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      trackNumber: trackNumber ?? this.trackNumber,
      albumArtist: albumArtist ?? this.albumArtist,
      year: year ?? this.year,
      lyrics: clearLyrics ? null : (lyrics ?? this.lyrics),
      coverBytes: clearCover ? null : (coverBytes ?? this.coverBytes),
      coverMime: clearCover ? null : (coverMime ?? this.coverMime),
      error: error ?? this.error,
      matchedDraft: clearMatchedDraft
          ? null
          : (matchedDraft ?? this.matchedDraft),
    );
  }
}
