import 'package:path/path.dart' as p;
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/audio_metadata_reader.dart';
import 'package:teigi/core/audio_tags/audio_metadata_writer.dart';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';

typedef ConversionMetadataWriter =
    Future<AudioMetadata> Function({
      required String filePath,
      required AudioTagEdit edit,
    });

enum ConversionMetadataResult { copied, noTags, unsupported, failed }

typedef ConversionMetadataCopier =
    Future<ConversionMetadataResult> Function({
      required String sourcePath,
      required String outputPath,
    });

/// Copies supported source tags after transcoding. Reads and writes use the
/// existing isolate-backed services; metadata errors never invalidate audio.
class ConversionMetadataPreserver {
  static const int maxCoverBytes = 10 * 1024 * 1024;
  static const Set<String> _readableSources = {
    'mp3',
    'flac',
    'm4a',
    'aac',
    'ogg',
    'oga',
    'opus',
  };
  static const Set<String> _writableTargets = {
    'mp3',
    'flac',
    'm4a',
    'ogg',
    'oga',
    'opus',
  };

  static Future<ConversionMetadataResult> preserve({
    required String sourcePath,
    required String outputPath,
    ConversionMetadataWriter writer = AudioMetadataWriter.writeTags,
  }) async {
    final sourceExt = p
        .extension(sourcePath)
        .replaceFirst('.', '')
        .toLowerCase();
    final outputExt = p
        .extension(outputPath)
        .replaceFirst('.', '')
        .toLowerCase();
    if (!_readableSources.contains(sourceExt) ||
        !_writableTargets.contains(outputExt)) {
      return ConversionMetadataResult.unsupported;
    }

    try {
      final source = await AudioMetadataReader.readFromFile(sourcePath);
      if (source.hasError) return ConversionMetadataResult.failed;
      if (source.title == null &&
          source.artist == null &&
          source.album == null &&
          source.albumArtist == null &&
          source.trackNumber == null &&
          source.year == null &&
          source.lyrics == null &&
          !source.hasCover) {
        return ConversionMetadataResult.noTags;
      }

      final coverTooLarge = (source.coverBytes?.length ?? 0) > maxCoverBytes;
      final metadata = coverTooLarge
          ? source.copyWith(clearCover: true)
          : source;
      final edit = AudioTagEdit.fromMetadata(metadata);
      await writer(
        filePath: outputPath,
        edit: coverTooLarge ? edit.copyWith(clearCover: true) : edit,
      );
      return ConversionMetadataResult.copied;
    } catch (_) {
      return ConversionMetadataResult.failed;
    }
  }
}
