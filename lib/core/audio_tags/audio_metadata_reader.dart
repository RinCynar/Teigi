import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/parsers/flac_parser.dart';
import 'package:teigi/core/audio_tags/parsers/id3_parser.dart';
import 'package:teigi/core/audio_tags/parsers/mp4_parser.dart';
import 'package:teigi/core/audio_tags/parsers/ogg_parser.dart';

/// Main read-facing audio metadata service that offloads all file I/O
/// and heavy binary parsing to background isolates.
class AudioMetadataReader {
  /// Reads audio metadata off the UI thread via Isolate.run.
  static Future<AudioMetadata> readFromFile(String filePath) async {
    return Isolate.run(() => parseAudioFileSync(filePath));
  }

  /// Batch reads audio metadata off the UI thread via Isolate.run.
  static Future<List<AudioMetadata>> readFromFiles(List<String> filePaths) async {
    return Isolate.run(() {
      return filePaths.map((path) => parseAudioFileSync(path)).toList();
    });
  }

  /// Parses audio file metadata synchronously. Intended for background isolates or direct unit testing.
  static AudioMetadata parseAudioFileSync(String filePath) {
    final ext = p.extension(filePath).replaceFirst('.', '').toLowerCase();
    final file = File(filePath);

    if (!file.existsSync()) {
      return AudioMetadata(
        path: filePath,
        format: ext,
        fileSize: 0,
        error: 'File does not exist: $filePath',
      );
    }

    final fileSize = file.lengthSync();
    if (fileSize == 0) {
      return AudioMetadata(
        path: filePath,
        format: ext,
        fileSize: 0,
        error: 'Empty audio file',
      );
    }

    try {
      final bytes = file.readAsBytesSync();
      switch (ext) {
        case 'mp3':
          return Id3Parser.parse(bytes, path: filePath, fileSize: fileSize);
        case 'flac':
          return FlacParser.parse(bytes, path: filePath, fileSize: fileSize);
        case 'ogg':
        case 'oga':
        case 'opus':
          return OggParser.parse(bytes, path: filePath, fileSize: fileSize);
        case 'm4a':
        case 'mp4':
        case 'aac':
          return Mp4Parser.parse(bytes, path: filePath, fileSize: fileSize);
        default:
          return AudioMetadata(
            path: filePath,
            format: ext,
            fileSize: fileSize,
            error: 'Unsupported audio format: $ext',
          );
      }
    } catch (e) {
      return AudioMetadata(
        path: filePath,
        format: ext,
        fileSize: fileSize,
        error: e.toString(),
      );
    }
  }
}
