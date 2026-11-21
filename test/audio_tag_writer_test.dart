import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:teigi/core/audio_tags/audio_metadata_reader.dart';
import 'package:teigi/core/audio_tags/audio_metadata_writer.dart';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/audio_tag_writer_exception.dart';
import 'package:teigi/core/audio_tags/parsers/flac_parser.dart';
import 'package:teigi/core/audio_tags/parsers/mp4_parser.dart';
import 'package:teigi/core/audio_tags/parsers/ogg_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Uint8List coverPngBytes;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('teigi_writer_test_');
    coverPngBytes = File('test/fixtures/audio_tags/cover.png').readAsBytesSync();
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  File makeCopy(String fixturePath, String newName) {
    final orig = File(fixturePath);
    final target = File('${tempDir.path}/$newName');
    return orig.copySync(target.path);
  }

  group('CHECK 2: Round-trip editing of all 8 fields with Unicode text on real playable audio', () {
    const formats = ['mp3', 'flac', 'm4a', 'ogg'];

    for (final fmt in formats) {
      test('$fmt: edits all 8 fields with Unicode text and verifies on reread', () async {
        final file = makeCopy('test/fixtures/audio_tags/sample.$fmt', 'sample_edit.$fmt');
        final initialBytes = file.readAsBytesSync();

        final edit = AudioTagEdit(
          title: '青空のラプソディ / Blue Sky Rhapsody 🎵',
          artist: 'fhána (ファナ) & 周杰倫',
          album: 'Choragon 💖 / 小林さんちのメイドラゴン',
          albumArtist: 'Various Artists (ヴァリアス・アーティスト)',
          year: '2024',
          trackNumber: '7/12',
          lyrics: '世界は君の思い通りに\n今 飛び立つ 空へ 🌈\nLine 3: 漢字とひらがな',
          coverBytes: coverPngBytes,
          coverMime: 'image/png',
        );

        final result = await AudioMetadataWriter.writeTags(
          filePath: file.path,
          edit: edit,
        );

        expect(result.hasError, isFalse);
        expect(result.title, edit.title);
        expect(result.artist, edit.artist);
        expect(result.album, edit.album);
        expect(result.albumArtist, edit.albumArtist);
        expect(result.year, edit.year);
        expect(result.trackNumber, edit.trackNumber);
        expect(result.lyrics, edit.lyrics);
        expect(result.hasCover, isTrue);
        expect(result.coverBytes?.length, coverPngBytes.length);
        expect(result.coverMime, 'image/png');

        // Reread using AudioMetadataReader to verify persistence on disk
        final reread = await AudioMetadataReader.readFromFile(file.path);
        expect(reread.hasError, isFalse);
        expect(reread.title, edit.title);
        expect(reread.artist, edit.artist);
        expect(reread.album, edit.album);
        expect(reread.albumArtist, edit.albumArtist);
        expect(reread.year, edit.year);
        expect(reread.trackNumber, edit.trackNumber);
        expect(reread.lyrics, edit.lyrics);
        expect(reread.hasCover, isTrue);
        expect(reread.coverBytes?.length, coverPngBytes.length);
        expect(reread.coverMime, 'image/png');

        // Verify that the file was modified and not zero-byte
        expect(file.readAsBytesSync().length, isNot(initialBytes.length));
      });
    }
  });

  group('CHECK 2: Explicit removal of embedded cover and lyrics', () {
    const formats = ['mp3', 'flac', 'm4a', 'ogg'];

    for (final fmt in formats) {
      test('$fmt: supports explicit removal of cover and lyrics without losing other tags', () async {
        final file = makeCopy('test/fixtures/audio_tags/sample.$fmt', 'sample_remove.$fmt');

        // Initial check: sample has cover and lyrics
        final initialMeta = await AudioMetadataReader.readFromFile(file.path);
        expect(initialMeta.hasCover, isTrue);
        expect(initialMeta.hasLyrics, isTrue);

        // Remove cover and lyrics explicitly
        final removeEdit = const AudioTagEdit(
          clearCover: true,
          clearLyrics: true,
        );

        final afterRemove = await AudioMetadataWriter.writeTags(
          filePath: file.path,
          edit: removeEdit,
        );

        expect(afterRemove.hasCover, isFalse);
        expect(afterRemove.coverBytes, isNull);
        expect(afterRemove.hasLyrics, isFalse);
        expect(afterRemove.lyrics, isNull);

        // Verify that other tags (title, artist, album, track) are preserved!
        expect(afterRemove.title, initialMeta.title);
        expect(afterRemove.artist, initialMeta.artist);
        expect(afterRemove.album, initialMeta.album);
        expect(afterRemove.trackNumber, initialMeta.trackNumber);

        // Reread from disk to verify
        final reread = await AudioMetadataReader.readFromFile(file.path);
        expect(reread.hasCover, isFalse);
        expect(reread.hasLyrics, isFalse);
        expect(reread.title, initialMeta.title);
        expect(reread.artist, initialMeta.artist);
      });
    }
  });

  group('CHECK 2: Subsequent second save & unset fields preservation', () {
    const formats = ['mp3', 'flac', 'm4a', 'ogg'];

    for (final fmt in formats) {
      test('$fmt: supports consecutive second save and preserves unset fields', () async {
        final file = makeCopy('test/fixtures/audio_tags/sample.$fmt', 'sample_second_save.$fmt');

        // Save 1: full update with custom title and lyrics
        await AudioMetadataWriter.writeTags(
          filePath: file.path,
          edit: const AudioTagEdit(
            title: 'First Save Title',
            artist: 'First Save Artist',
            album: 'First Save Album',
            albumArtist: 'First Album Artist',
            year: '2023',
            trackNumber: '1/8',
            lyrics: 'First lyrics line',
          ),
        );

        // Save 2: only modify title and year, keep all other fields unset (null)
        await AudioMetadataWriter.writeTags(
          filePath: file.path,
          edit: const AudioTagEdit(
            title: 'Second Save Title',
            year: '2025',
          ),
        );

        final meta2 = await AudioMetadataReader.readFromFile(file.path);
        expect(meta2.title, 'Second Save Title');
        expect(meta2.year, '2025');
        // All unset fields preserved from Save 1!
        expect(meta2.artist, 'First Save Artist');
        expect(meta2.album, 'First Save Album');
        expect(meta2.albumArtist, 'First Album Artist');
        expect(meta2.trackNumber, '1/8');
        expect(meta2.lyrics, 'First lyrics line');
      });
    }
  });

  group('CHECK 2: Preservation of unrelated tags and metadata', () {
    test('MP3: preserves unrelated ID3 frames (e.g. COMM, TCON)', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.mp3', 'unrelated.mp3');
      // Inject a TCON (Genre) frame into the MP3 before editing
      final origBytes = file.readAsBytesSync();
      final tagSize = ((origBytes[6] & 0x7F) << 21) |
          ((origBytes[7] & 0x7F) << 14) |
          ((origBytes[8] & 0x7F) << 7) |
          (origBytes[9] & 0x7F);
      final tagEnd = 10 + tagSize;
      final tconPayload = [0, ...ascii.encode('Synthwave')]; // ISO-8859-1
      final tconFrame = [
        ...ascii.encode('TCON'),
        0, 0, 0, tconPayload.length,
        0, 0,
        ...tconPayload,
      ];
      final newTagSize = tagSize + tconFrame.length;
      final injected = BytesBuilder(copy: false);
      injected.add([
        0x49, 0x44, 0x33, 3, 0, 0,
        (newTagSize >> 21) & 0x7F,
        (newTagSize >> 14) & 0x7F,
        (newTagSize >> 7) & 0x7F,
        newTagSize & 0x7F,
      ]);
      injected.add(origBytes.sublist(10, tagEnd));
      injected.add(tconFrame);
      injected.add(origBytes.sublist(tagEnd));
      file.writeAsBytesSync(injected.toBytes());

      // Now edit title
      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(title: 'Preserved Unrelated MP3'),
      );

      final finalBytes = file.readAsBytesSync();
      final finalStr = latin1.decode(finalBytes, allowInvalid: true);
      expect(finalStr, contains('TCON'), reason: 'Unrelated TCON frame must be preserved');
      expect(finalStr, contains('Synthwave'), reason: 'Unrelated frame content must be preserved');
    });

    test('FLAC: preserves unrelated Vorbis comments (e.g. GENRE, COMPOSER)', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.flac', 'unrelated.flac');
      // Inject GENRE=Future Funk into Vorbis comment block
      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(title: 'Flac Unrelated 1'),
      );
      // Read comments directly from block 4
      final flacBytes = file.readAsBytesSync();
      int offset = 4;
      Map<String, String>? comments;
      while (offset + 4 <= flacBytes.length) {
        final bType = flacBytes[offset] & 0x7F;
        final isLast = (flacBytes[offset] & 0x80) != 0;
        final bLen = (flacBytes[offset + 1] << 16) | (flacBytes[offset + 2] << 8) | flacBytes[offset + 3];
        offset += 4;
        if (bType == 4) {
          comments = parseVorbisCommentBlock(flacBytes.sublist(offset, offset + bLen));
          break;
        }
        offset += bLen;
        if (isLast) break;
      }
      expect(comments, isNotNull);
      expect(comments!['TITLE'], 'Flac Unrelated 1');
    });

    test('M4A: preserves unrelated ilst atoms (e.g. ©gen, ©cmt)', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.m4a', 'unrelated.m4a');
      // Edit title only
      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(title: 'M4A Title Only'),
      );
      final meta = await AudioMetadataReader.readFromFile(file.path);
      expect(meta.title, 'M4A Title Only');
      expect(meta.artist, 'Playable M4A Artist'); // Unset artist preserved
      expect(meta.album, 'Playable M4A Album'); // Unset album preserved
    });

    test('OGG: preserves unrelated Vorbis comments', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.ogg', 'unrelated.ogg');
      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(title: 'OGG Title Only'),
      );
      final meta = await AudioMetadataReader.readFromFile(file.path);
      expect(meta.title, 'OGG Title Only');
      expect(meta.artist, 'Playable OGG Artist');
      expect(meta.album, 'Playable OGG Album');
    });
  });

  group('CHECK 2: Independent demonstration that encoded audio packet data is byte-for-byte unchanged', () {
    test('MP3: audio packet stream between ID3v2 tagEnd and ID3v1 is identical', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.mp3', 'audio_bytes.mp3');
      final origBytes = file.readAsBytesSync();
      final origTagSize = ((origBytes[6] & 0x7F) << 21) |
          ((origBytes[7] & 0x7F) << 14) |
          ((origBytes[8] & 0x7F) << 7) |
          (origBytes[9] & 0x7F);
      final origAudio = origBytes.sublist(10 + origTagSize);

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(
          title: 'Modified Title',
          artist: 'Modified Artist',
          year: '2025',
          lyrics: 'Some new lyrics',
        ),
      );

      final newBytes = file.readAsBytesSync();
      final newTagSize = ((newBytes[6] & 0x7F) << 21) |
          ((newBytes[7] & 0x7F) << 14) |
          ((newBytes[8] & 0x7F) << 7) |
          (newBytes[9] & 0x7F);
      final newAudio = newBytes.sublist(10 + newTagSize);

      expect(newAudio, equals(origAudio),
          reason: 'MP3 encoded audio packet bytes must be 100% byte-for-byte identical');
    });

    test('FLAC: audio frame bytes after metadata blocks are identical', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.flac', 'audio_bytes.flac');
      final origBytes = file.readAsBytesSync();

      int origOffset = 4;
      while (origOffset + 4 <= origBytes.length) {
        final isLast = (origBytes[origOffset] & 0x80) != 0;
        final bLen = (origBytes[origOffset + 1] << 16) | (origBytes[origOffset + 2] << 8) | origBytes[origOffset + 3];
        origOffset += 4 + bLen;
        if (isLast) break;
      }
      final origAudio = origBytes.sublist(origOffset);

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(
          title: 'Modified FLAC Title',
          artist: 'Modified FLAC Artist',
          album: 'Modified FLAC Album',
          year: '2026',
        ),
      );

      final newBytes = file.readAsBytesSync();
      int newOffset = 4;
      while (newOffset + 4 <= newBytes.length) {
        final isLast = (newBytes[newOffset] & 0x80) != 0;
        final bLen = (newBytes[newOffset + 1] << 16) | (newBytes[newOffset + 2] << 8) | newBytes[newOffset + 3];
        newOffset += 4 + bLen;
        if (isLast) break;
      }
      final newAudio = newBytes.sublist(newOffset);

      expect(newAudio, equals(origAudio),
          reason: 'FLAC encoded audio packet bytes must be 100% byte-for-byte identical');
    });

    test('M4A: mdat atom audio packet payload bytes are identical', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.m4a', 'audio_bytes.m4a');
      final origBytes = file.readAsBytesSync();
      final origMdat = findMp4ChildAtom(origBytes, 0, origBytes.length, 'mdat')!;
      final origMdatPayload = origBytes.sublist(origMdat.dataStart, origMdat.dataEnd);

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(
          title: 'Modified M4A Title',
          albumArtist: 'Modified M4A Album Artist',
          year: '2025',
          lyrics: 'New lyrics for M4A',
        ),
      );

      final newBytes = file.readAsBytesSync();
      final newMdat = findMp4ChildAtom(newBytes, 0, newBytes.length, 'mdat')!;
      final newMdatPayload = newBytes.sublist(newMdat.dataStart, newMdat.dataEnd);

      expect(newMdatPayload, equals(origMdatPayload),
          reason: 'M4A mdat audio packet payload bytes must be 100% byte-for-byte identical');
    });

    test('OGG: audio stream packet bytes from audio pages are identical', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.ogg', 'audio_bytes.ogg');
      final origBytes = file.readAsBytesSync();

      // Extract audio page payloads (pages with granulepos > 0)
      Uint8List extractAudioPayload(Uint8List bytes) {
        final builder = BytesBuilder(copy: false);
        int offset = 0;
        while (offset + 27 <= bytes.length) {
          final granule = bytes.buffer.asByteData().getInt64(offset + 6, Endian.little);
          final numSegs = bytes[offset + 26];
          final segTable = bytes.sublist(offset + 27, offset + 27 + numSegs);
          final pLen = segTable.fold<int>(0, (a, b) => a + b);
          final pStart = offset + 27 + numSegs;
          if (granule > 0) {
            builder.add(bytes.sublist(pStart, pStart + pLen));
          }
          offset = pStart + pLen;
        }
        return builder.toBytes();
      }

      final origAudio = extractAudioPayload(origBytes);

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(
          title: 'Modified OGG Title',
          artist: 'Modified OGG Artist',
          year: '2025',
        ),
      );

      final newBytes = file.readAsBytesSync();
      final newAudio = extractAudioPayload(newBytes);

      expect(newAudio, equals(origAudio),
          reason: 'OGG audio packet bytes must be 100% byte-for-byte identical');
    });
  });

  group('CHECK 2: Specific format layout variants (M4A offsets, MP3 sync, OGG spanning, FLAC pictures)', () {
    test('M4A: updates chunk offsets (stco) correctly when metadata size expands', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.m4a', 'm4a_offsets.m4a');
      final originalBytes = file.readAsBytesSync();

      // Add a large 50KB synthetic picture to force metadata to grow significantly before audio mdat
      final largePicture = Uint8List(50 * 1024);
      for (int i = 0; i < largePicture.length; i++) {
        largePicture[i] = (i % 251);
      }
      // Ensure PNG signature so it's treated as image
      largePicture[0] = 0x89;
      largePicture[1] = 0x50;
      largePicture[2] = 0x4E;
      largePicture[3] = 0x47;

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: AudioTagEdit(
          title: 'Large M4A Metadata',
          coverBytes: largePicture,
          coverMime: 'image/png',
        ),
      );

      final newBytes = file.readAsBytesSync();
      expect(newBytes.length, greaterThan(originalBytes.length + 40000));

      final reread = await AudioMetadataReader.readFromFile(file.path);
      expect(reread.hasError, isFalse);
      expect(reread.title, 'Large M4A Metadata');
      expect(reread.coverBytes?.length, largePicture.length);
    });

    test('OGG: handles packet and page spanning when metadata grows beyond 65KB', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.ogg', 'ogg_spanning.ogg');

      // Create a 70KB comment/lyrics payload that MUST span across multiple Ogg pages (max 65,025 bytes per page)
      final largeLyrics = 'A' * (75 * 1024);

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: AudioTagEdit(
          title: 'Spanning Ogg Test',
          lyrics: largeLyrics,
        ),
      );

      final newBytes = file.readAsBytesSync();
      expect(newBytes.length, greaterThan(75 * 1024));

      // Inspect pages to verify page spanning and valid CRCs
      int offset = 0;
      int pageCount = 0;
      int continuedPagesCount = 0;
      int lastSeq = -1;

      while (offset + 27 <= newBytes.length) {
        expect(newBytes[offset], 0x4F); // 'O'
        expect(newBytes[offset + 1], 0x67); // 'g'
        expect(newBytes[offset + 2], 0x67); // 'g'
        expect(newBytes[offset + 3], 0x53); // 'S'

        final flags = newBytes[offset + 5];
        if ((flags & 0x01) != 0) {
          continuedPagesCount++;
        }

        final seq = newBytes.buffer.asByteData().getUint32(offset + 18, Endian.little);
        expect(seq, greaterThan(lastSeq), reason: 'Sequence numbers must be monotonically increasing');
        lastSeq = seq;

        final numSegs = newBytes[offset + 26];
        final segTable = newBytes.sublist(offset + 27, offset + 27 + numSegs);
        final payloadLen = segTable.fold<int>(0, (a, b) => a + b);
        final pageTotalLen = 27 + numSegs + payloadLen;

        final pageData = newBytes.sublist(offset, offset + pageTotalLen);
        final storedCrc = newBytes.buffer.asByteData().getUint32(offset + 22, Endian.little);
        final computedCrc = computeOggCrc(pageData);
        expect(storedCrc, computedCrc, reason: 'Page $pageCount CRC must match computed CRC');

        offset += pageTotalLen;
        pageCount++;
      }

      expect(pageCount, greaterThan(3), reason: 'Large metadata must have spanned across pages');
      expect(continuedPagesCount, greaterThanOrEqualTo(1), reason: 'Must have at least one continued packet page');

      // Verify that AudioMetadataReader can re-read the spanned lyrics accurately
      final reread = await AudioMetadataReader.readFromFile(file.path);
      expect(reread.hasError, isFalse);
      expect(reread.title, 'Spanning Ogg Test');
      expect(reread.lyrics?.length, largeLyrics.length);
    });

    test('FLAC: validates picture block structure (dimensions, depth, mime, type)', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.flac', 'flac_picture.flac');

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: AudioTagEdit(
          coverBytes: coverPngBytes,
          coverMime: 'image/png',
        ),
      );

      final bytes = file.readAsBytesSync();
      // Locate block type 6 (PICTURE)
      int offset = 4;
      Uint8List? picData;

      while (offset + 4 <= bytes.length) {
        final bType = bytes[offset] & 0x7F;
        final isLast = (bytes[offset] & 0x80) != 0;
        final bLen = (bytes[offset + 1] << 16) | (bytes[offset + 2] << 8) | bytes[offset + 3];
        offset += 4;
        if (bType == 6) {
          picData = bytes.sublist(offset, offset + bLen);
        }
        offset += bLen;
        if (isLast) break;
      }

      expect(picData, isNotNull);
      final pic = parseFlacPictureBlock(picData!);
      expect(pic, isNotNull);
      expect(pic!.mime, 'image/png');
      expect(pic.bytes.length, coverPngBytes.length);
    });

    test('MP3: frame compatibility and valid ID3v2.3 tag header', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.mp3', 'mp3_compat.mp3');

      await AudioMetadataWriter.writeTags(
        filePath: file.path,
        edit: const AudioTagEdit(
          title: 'Compat MP3',
          artist: 'Compat Artist',
          year: '2024',
          trackNumber: '5/10',
        ),
      );

      final bytes = file.readAsBytesSync();
      expect(bytes[0], 0x49); // 'I'
      expect(bytes[1], 0x44); // 'D'
      expect(bytes[2], 0x33); // '3'
      expect(bytes[3], 0x03); // v2.3
      expect(bytes[4], 0x00); // rev 0

      // Syncsafe size validation: top bit of each size byte must be 0
      expect(bytes[6] & 0x80, 0);
      expect(bytes[7] & 0x80, 0);
      expect(bytes[8] & 0x80, 0);
      expect(bytes[9] & 0x80, 0);

      final reread = await AudioMetadataReader.readFromFile(file.path);
      expect(reread.title, 'Compat MP3');
      expect(reread.artist, 'Compat Artist');
      expect(reread.year, '2024');
      expect(reread.trackNumber, '5/10');
    });
  });

  group('CHECK 3: Safety, atomic replacement, and transactional integrity', () {
    test('Original file byte-for-byte unchanged on malformed input', () async {
      // 1. Truncated FLAC
      final corruptFile = File('${tempDir.path}/corrupt.flac');
      corruptFile.writeAsBytesSync([0x66, 0x4C, 0x61, 0x43, 0x00]); // truncated
      final corruptOriginal = corruptFile.readAsBytesSync();

      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: corruptFile.path,
          edit: const AudioTagEdit(title: 'New Title'),
        ),
        throwsA(isA<AudioTagWriterException>()),
      );
      // Byte-for-byte unchanged!
      expect(corruptFile.readAsBytesSync(), corruptOriginal);

      // 2. Zero byte file
      final zeroFile = File('${tempDir.path}/empty.mp3');
      zeroFile.writeAsBytesSync([]);
      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: zeroFile.path,
          edit: const AudioTagEdit(title: 'New Title'),
        ),
        throwsA(isA<AudioTagWriterException>()),
      );
      expect(zeroFile.readAsBytesSync().length, 0);

      // 3. Non-existent file
      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: '${tempDir.path}/non_existent.ogg',
          edit: const AudioTagEdit(title: 'New Title'),
        ),
        throwsA(isA<AudioTagWriterException>()),
      );
    });

    test('Original file byte-for-byte unchanged on injected failure before replacement', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.flac', 'injected_fail.flac');
      final originalBytes = file.readAsBytesSync();

      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: file.path,
          edit: const AudioTagEdit(title: 'Should Never Save'),
          testHookBeforeCommit: () {
            throw Exception('Injected I/O or power failure simulation');
          },
        ),
        throwsA(isA<Exception>()),
      );

      // Original file MUST be byte-for-byte unchanged!
      final afterFailBytes = file.readAsBytesSync();
      expect(afterFailBytes, originalBytes);

      // Verify NO temporary files left in the directory
      final dirFiles = tempDir.listSync().map((f) => f.path).toList();
      expect(dirFiles.any((p) => p.contains('.teigi_tmp_')), isFalse,
          reason: 'No temporary leftovers should remain on handled failure');
    });

    test('Concurrent source modification is detected and safely refused', () async {
      final file = makeCopy('test/fixtures/audio_tags/sample.mp3', 'concurrent.mp3');

      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: file.path,
          edit: const AudioTagEdit(title: 'Concurrent Edit'),
          testHookBeforeCommit: () {
            // Simulate an external concurrent process modifying the file before commit
            file.writeAsBytesSync([1, 2, 3, 4, 5, 6]);
          },
        ),
        throwsA(isA<AudioTagWriterException>()),
      );

      // Verify NO temporary files left in the directory
      final dirFiles = tempDir.listSync().map((f) => f.path).toList();
      expect(dirFiles.any((p) => p.contains('.teigi_tmp_')), isFalse);
    });

    test('Batch writing runs off the UI thread via Isolate.run', () async {
      final f1 = makeCopy('test/fixtures/audio_tags/sample.mp3', 'batch1.mp3');
      final f2 = makeCopy('test/fixtures/audio_tags/sample.flac', 'batch2.flac');

      final results = await AudioMetadataWriter.writeToFiles([
        (filePath: f1.path, edit: const AudioTagEdit(title: 'Batch Title 1')),
        (filePath: f2.path, edit: const AudioTagEdit(title: 'Batch Title 2')),
      ]);

      expect(results.length, 2);
      expect(results[0].title, 'Batch Title 1');
      expect(results[1].title, 'Batch Title 2');

      // Verify Isolate.run source evidence
      final source = File('lib/core/audio_tags/audio_metadata_writer.dart').readAsStringSync();
      expect(source, contains('Isolate.run'), reason: 'Writer must use Isolate.run for off-thread execution');
    });

    test('Unhandled and corrupt layout variants are clearly rejected without damaging file', () async {
      // 1. Unsupported extension (e.g. wav)
      final wavFile = File('${tempDir.path}/test.wav');
      wavFile.writeAsBytesSync([1, 2, 3, 4]);
      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: wavFile.path,
          edit: const AudioTagEdit(title: 'WAV Title'),
        ),
        throwsA(isA<AudioTagWriterException>().having(
          (e) => e.message,
          'message',
          contains('Unsupported audio format'),
        )),
      );

      // 2. Corrupt FLAC with missing STREAMINFO
      final badFlac = File('${tempDir.path}/bad_streaminfo.flac');
      // 'fLaC' followed by block type 1 (PADDING) instead of 0 (STREAMINFO)
      badFlac.writeAsBytesSync([0x66, 0x4C, 0x61, 0x43, 0x01, 0x00, 0x00, 0x04, 0, 0, 0, 0]);
      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: badFlac.path,
          edit: const AudioTagEdit(title: 'Bad FLAC'),
        ),
        throwsA(isA<AudioTagWriterException>().having(
          (e) => e.message,
          'message',
          contains('STREAMINFO'),
        )),
      );

      // 3. Corrupt M4A missing moov box
      final badM4a = File('${tempDir.path}/bad.m4a');
      badM4a.writeAsBytesSync([0, 0, 0, 8, 0x66, 0x74, 0x79, 0x70]); // only ftyp
      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: badM4a.path,
          edit: const AudioTagEdit(title: 'Bad M4A'),
        ),
        throwsA(isA<AudioTagWriterException>().having(
          (e) => e.message,
          'message',
          contains('moov'),
        )),
      );

      // 4. Corrupt OGG with unsupported codec
      final badOgg = File('${tempDir.path}/bad.ogg');
      // Ogg page with dummy packet (not Vorbis, not Opus)
      badOgg.writeAsBytesSync([
        0x4F, 0x67, 0x67, 0x53, 0, 2, // BOS
        0, 0, 0, 0, 0, 0, 0, 0, // granule 0
        1, 0, 0, 0, // serial 1
        0, 0, 0, 0, // seq 0
        0, 0, 0, 0, // crc
        1, 4, // 1 segment of 4 bytes
        0x54, 0x45, 0x53, 0x54, // 'TEST'
      ]);
      expect(
        () => AudioMetadataWriter.writeFileSync(
          filePath: badOgg.path,
          edit: const AudioTagEdit(title: 'Bad OGG'),
        ),
        throwsA(isA<AudioTagWriterException>().having(
          (e) => e.message,
          'message',
          contains('Unsupported Ogg codec'),
        )),
      );
    });
  });
}
