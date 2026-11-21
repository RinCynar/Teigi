import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/audio_tag_writer_exception.dart';
import 'package:teigi/core/audio_tags/parsers/flac_parser.dart';
import 'package:teigi/core/audio_tags/parsers/id3_parser.dart';
import 'package:teigi/core/audio_tags/parsers/mp4_parser.dart';
import 'package:teigi/core/audio_tags/parsers/ogg_parser.dart';
import 'package:teigi/core/audio_tags/writers/flac_writer.dart';
import 'package:teigi/core/audio_tags/writers/id3_writer.dart';
import 'package:teigi/core/audio_tags/writers/mp4_writer.dart';
import 'package:teigi/core/audio_tags/writers/ogg_writer.dart';

/// Top-level off-UI-thread writer service for audio metadata.
///
/// Ensures safe atomic file replacement without delete-then-rename gaps,
/// commits changes using disk flushes, checks for concurrent source modifications,
/// cleans up temporary files on handled failures, and verifies container integrity
/// prior to replacing original files.
class AudioMetadataWriter {
  /// Writes metadata to an audio file off the UI thread via [Isolate.run].
  static Future<AudioMetadata> writeTags({
    required String filePath,
    required AudioTagEdit edit,
  }) async {
    return Isolate.run(() => writeFileSync(filePath: filePath, edit: edit));
  }

  /// Batch writes metadata off the UI thread via [Isolate.run].
  static Future<List<AudioMetadata>> writeToFiles(
    List<({String filePath, AudioTagEdit edit})> operations,
  ) async {
    return Isolate.run(() {
      return operations
          .map((op) => writeFileSync(filePath: op.filePath, edit: op.edit))
          .toList();
    });
  }

  /// Writes metadata synchronously. Intended for background isolates or direct unit testing.
  static AudioMetadata writeFileSync({
    required String filePath,
    required AudioTagEdit edit,
    void Function()? testHookBeforeCommit,
  }) {
    final file = File(filePath);

    if (!file.existsSync()) {
      throw AudioTagWriterException('File does not exist: $filePath', filePath: filePath);
    }

    final originalLength = file.lengthSync();
    if (originalLength == 0) {
      throw AudioTagWriterException('Cannot write tags to empty audio file', filePath: filePath);
    }

    final originalModified = file.lastModifiedSync();
    final ext = p.extension(filePath).replaceFirst('.', '').toLowerCase();

    final Uint8List originalBytes;
    try {
      originalBytes = file.readAsBytesSync();
    } catch (e) {
      throw AudioTagWriterException(
        'Failed to read audio file: $e',
        filePath: filePath,
        format: ext,
        cause: e,
      );
    }

    // 1. Dispatch to format-specific writer
    final Uint8List newBytes;
    try {
      switch (ext) {
        case 'mp3':
          newBytes = Id3Writer.write(originalBytes, edit);
          break;
        case 'flac':
          newBytes = FlacWriter.write(originalBytes, edit);
          break;
        case 'm4a':
        case 'mp4':
        case 'aac':
          newBytes = Mp4Writer.write(originalBytes, edit);
          break;
        case 'ogg':
        case 'oga':
        case 'opus':
          newBytes = OggWriter.write(originalBytes, edit);
          break;
        default:
          throw AudioTagWriterException(
            'Unsupported audio format for writing: $ext',
            filePath: filePath,
            format: ext,
          );
      }
    } catch (e) {
      if (e is AudioTagWriterException) rethrow;
      throw AudioTagWriterException(
        'Failed to serialize audio tags: $e',
        filePath: filePath,
        format: ext,
        cause: e,
      );
    }

    // 2. Pre-replacement integrity verification: parse in-memory before touching disk
    final AudioMetadata verifiedMeta;
    try {
      switch (ext) {
        case 'mp3':
          verifiedMeta = Id3Parser.parse(newBytes, path: filePath, fileSize: newBytes.length);
          break;
        case 'flac':
          verifiedMeta = FlacParser.parse(newBytes, path: filePath, fileSize: newBytes.length);
          break;
        case 'm4a':
        case 'mp4':
        case 'aac':
          verifiedMeta = Mp4Parser.parse(newBytes, path: filePath, fileSize: newBytes.length);
          break;
        case 'ogg':
        case 'oga':
        case 'opus':
          verifiedMeta = OggParser.parse(newBytes, path: filePath, fileSize: newBytes.length);
          break;
        default:
          throw AudioTagWriterException('Unsupported format: $ext');
      }
    } catch (e) {
      throw AudioTagWriterException(
        'Pre-replacement container validation failed: $e',
        filePath: filePath,
        format: ext,
        cause: e,
      );
    }

    if (verifiedMeta.hasError) {
      throw AudioTagWriterException(
        'Pre-replacement metadata verification error: ${verifiedMeta.error}',
        filePath: filePath,
        format: ext,
      );
    }

    // 3. Test injection hook (for verifying byte-for-byte safety on injected failure)
    if (testHookBeforeCommit != null) {
      testHookBeforeCommit();
    }

    // 4. Concurrent source modification pre-check
    if (file.lastModifiedSync() != originalModified || file.lengthSync() != originalLength) {
      throw AudioTagWriterException(
        'Concurrent modification detected: source file was modified during tag serialization',
        filePath: filePath,
        format: ext,
      );
    }

    // 5. Safe atomic file replacement: write to temp file, flush to physical storage, and replace
    final tempFilePath =
        '$filePath.teigi_tmp_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    final tempFile = File(tempFilePath);

    try {
      final raf = tempFile.openSync(mode: FileMode.write);
      raf.writeFromSync(newBytes);
      raf.flushSync(); // Ensure data is flushed to physical disk
      raf.closeSync();

      // Check again for concurrent modification before committing replacement
      if (file.lastModifiedSync() != originalModified || file.lengthSync() != originalLength) {
        throw AudioTagWriterException(
          'Concurrent modification detected: source file changed before commit',
          filePath: filePath,
          format: ext,
        );
      }

      // Atomic rename/replace without delete-original-then-rename gap.
      // On Windows Dart's File.rename uses MoveFileExW with MOVEFILE_REPLACE_EXISTING;
      // On POSIX it uses rename(2).
      tempFile.renameSync(filePath);
    } catch (e) {
      // Ensure temp file is cleaned up on any failure
      if (tempFile.existsSync()) {
        try {
          tempFile.deleteSync();
        } catch (_) {}
      }
      if (e is AudioTagWriterException) rethrow;
      throw AudioTagWriterException(
        'Failed to replace audio file atomically: $e',
        filePath: filePath,
        format: ext,
        cause: e,
      );
    }

    return verifiedMeta;
  }
}
