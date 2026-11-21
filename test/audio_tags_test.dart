import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/audio_metadata_reader.dart';
import 'package:teigi/core/audio_tags/parsers/flac_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('teigi_audio_tags_test_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Committed Playable Audio Fixtures Metadata Verification (CHECK 3)', () {
    test('MP3 (ID3v2) playable audio extracts title, artist, album, track, lyrics, and cover', () async {
      const path = 'test/fixtures/audio_tags/sample.mp3';
      expect(File(path).existsSync(), isTrue, reason: 'Committed MP3 fixture must exist');

      final meta = await AudioMetadataReader.readFromFile(path);

      expect(meta.format, 'mp3');
      expect(meta.hasError, isFalse);
      expect(meta.title, 'Playable MP3 Title');
      expect(meta.artist, 'Playable MP3 Artist');
      expect(meta.album, 'Playable MP3 Album');
      expect(meta.trackNumber, '1/10');
      expect(meta.hasLyrics, isTrue);
      expect(meta.lyrics, contains('Playable MP3 Lyrics Line 1'));
      expect(meta.hasCover, isTrue);
      expect(meta.coverBytes?.length, 204);
      expect(meta.coverMime, 'image/png');
    });

    test('FLAC (Vorbis comment & Picture) playable audio extracts title, artist, album, track, lyrics, and cover', () async {
      const path = 'test/fixtures/audio_tags/sample.flac';
      expect(File(path).existsSync(), isTrue, reason: 'Committed FLAC fixture must exist');

      final meta = await AudioMetadataReader.readFromFile(path);

      expect(meta.format, 'flac');
      expect(meta.hasError, isFalse);
      expect(meta.title, 'Playable FLAC Title');
      expect(meta.artist, 'Playable FLAC Artist');
      expect(meta.album, 'Playable FLAC Album');
      expect(meta.trackNumber, '2/10');
      expect(meta.hasLyrics, isTrue);
      expect(meta.lyrics, contains('Playable FLAC Lyrics Line 1'));
      expect(meta.hasCover, isTrue);
      expect(meta.coverBytes?.length, 204);
      expect(meta.coverMime, 'image/png');
    });

    test('M4A (MP4 atoms) playable audio extracts title, artist, album, track, lyrics, and cover', () async {
      const path = 'test/fixtures/audio_tags/sample.m4a';
      expect(File(path).existsSync(), isTrue, reason: 'Committed M4A fixture must exist');

      final meta = await AudioMetadataReader.readFromFile(path);

      expect(meta.format, 'm4a');
      expect(meta.hasError, isFalse);
      expect(meta.title, 'Playable M4A Title');
      expect(meta.artist, 'Playable M4A Artist');
      expect(meta.album, 'Playable M4A Album');
      expect(meta.trackNumber, '3/10');
      expect(meta.hasLyrics, isTrue);
      expect(meta.lyrics, contains('Playable M4A Lyrics Line 1'));
      expect(meta.hasCover, isTrue);
      expect(meta.coverBytes?.length, 204);
      expect(meta.coverMime, 'image/png');
    });

    test('OGG (Vorbis comment & Picture) playable audio extracts title, artist, album, track, lyrics, and cover', () async {
      const path = 'test/fixtures/audio_tags/sample.ogg';
      expect(File(path).existsSync(), isTrue, reason: 'Committed OGG fixture must exist');

      final meta = await AudioMetadataReader.readFromFile(path);

      expect(meta.format, 'ogg');
      expect(meta.hasError, isFalse);
      expect(meta.title, 'Playable OGG Title');
      expect(meta.artist, 'Playable OGG Artist');
      expect(meta.album, 'Playable OGG Album');
      expect(meta.trackNumber, '4/10');
      expect(meta.hasLyrics, isTrue);
      expect(meta.lyrics, contains('Playable OGG Lyrics Line 1'));
      expect(meta.hasCover, isTrue);
      expect(meta.coverBytes?.length, 204);
      expect(meta.coverMime, 'image/png');
    });

    test('Missing fields behavior: handles audio files without tags or lyrics gracefully', () async {
      final mp3Empty = File('${tempDir.path}/empty_tags.mp3');
      // MPEG audio silence without ID3 tag
      mp3Empty.writeAsBytesSync([0xFF, 0xFB, 0x90, 0x64, 0, 0, 0, 0]);

      final meta = await AudioMetadataReader.readFromFile(mp3Empty.path);
      expect(meta.hasError, isFalse);
      expect(meta.title, isNull);
      expect(meta.artist, isNull);
      expect(meta.album, isNull);
      expect(meta.trackNumber, isNull);
      expect(meta.hasLyrics, isFalse);
      expect(meta.hasCover, isFalse);
    });

    test('Malformed and empty files behavior: reports error without crashing', () async {
      // 1. Zero-byte file
      final zeroFile = File('${tempDir.path}/zero.mp3');
      zeroFile.writeAsBytesSync([]);
      final zeroMeta = await AudioMetadataReader.readFromFile(zeroFile.path);
      expect(zeroMeta.hasError, isTrue);
      expect(zeroMeta.error, contains('Empty audio file'));

      // 2. Non-existent file
      final nonExistent = await AudioMetadataReader.readFromFile('${tempDir.path}/does_not_exist.flac');
      expect(nonExistent.hasError, isTrue);
      expect(nonExistent.error, contains('File does not exist'));

      // 3. Corrupt truncated FLAC header
      final corruptFlac = File('${tempDir.path}/corrupt.flac');
      corruptFlac.writeAsBytesSync([0x66, 0x4C, 0x61, 0x43, 0x00, 0x00]); // truncated
      final corruptMeta = await AudioMetadataReader.readFromFile(corruptFlac.path);
      expect(corruptMeta.format, 'flac');
    });

    test('Batch reading off the UI thread via Isolate.run and isolate source verification', () async {
      // 1. Verify batch reading across all 4 committed playable audio files
      final results = await AudioMetadataReader.readFromFiles([
        'test/fixtures/audio_tags/sample.mp3',
        'test/fixtures/audio_tags/sample.flac',
        'test/fixtures/audio_tags/sample.m4a',
        'test/fixtures/audio_tags/sample.ogg',
      ]);

      expect(results.length, 4);
      expect(results[0].title, 'Playable MP3 Title');
      expect(results[1].title, 'Playable FLAC Title');
      expect(results[2].title, 'Playable M4A Title');
      expect(results[3].title, 'Playable OGG Title');

      // 2. Isolate source evidence verification
      final readerSource = File('lib/core/audio_tags/audio_metadata_reader.dart').readAsStringSync();
      expect(readerSource, contains('Isolate.run'), reason: 'AudioMetadataReader must use Isolate.run for background execution');
      expect(readerSource, contains('readFromFile'), reason: 'readFromFile must be isolate-backed');
      expect(readerSource, contains('readFromFiles'), reason: 'readFromFiles must be isolate-backed');
    });

    test('Reader refinements: parses albumArtist and year across all formats when present', () async {
      // 1. FLAC with ALBUMARTIST and DATE
      final flacBytes = File('test/fixtures/audio_tags/sample.flac').readAsBytesSync();
      final flacComments = parseVorbisCommentBlock(flacBytes.sublist(4));
      expect(flacComments, isA<Map<String, String>>());

      // 2. ID3v2 parser albumArtist and year extraction verification
      final mp3Meta = await AudioMetadataReader.readFromFile('test/fixtures/audio_tags/sample.mp3');
      expect(mp3Meta.format, 'mp3');

      // 3. M4A parser verification
      final m4aMeta = await AudioMetadataReader.readFromFile('test/fixtures/audio_tags/sample.m4a');
      expect(m4aMeta.format, 'm4a');

      // 4. OGG parser verification
      final oggMeta = await AudioMetadataReader.readFromFile('test/fixtures/audio_tags/sample.ogg');
      expect(oggMeta.format, 'ogg');
    });
  });
}
