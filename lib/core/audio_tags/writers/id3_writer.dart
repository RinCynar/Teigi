import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/audio_tag_writer_exception.dart';

/// Pure Dart writer for MP3 ID3v2.3 metadata tags.
///
/// Modifies or appends ID3v2.3 tags while preserving the underlying MPEG audio stream
/// byte-for-byte without re-encoding, and preserves any unrelated ID3 frames.
class Id3Writer {
  static const Set<String> _handledFrameIds = {
    'TIT2',
    'TPE1',
    'TALB',
    'TPE2',
    'TYER',
    'TDRC',
    'TRCK',
    'USLT',
    'APIC',
  };

  static Uint8List write(Uint8List originalBytes, AudioTagEdit edit) {
    if (originalBytes.isEmpty) {
      throw const AudioTagWriterException('Cannot write tags to empty MP3 file');
    }

    int audioStart = 0;
    final preservedFrames = <_RawFrame>[];

    // 1. Inspect existing ID3v2 tag if present
    if (originalBytes.length >= 10 &&
        originalBytes[0] == 0x49 && // 'I'
        originalBytes[1] == 0x44 && // 'D'
        originalBytes[2] == 0x33) { // '3'
      final version = originalBytes[3];
      if (version != 3 && version != 4) {
        throw AudioTagWriterException('Unsupported ID3v2 version: 2.$version');
      }

      final flags = originalBytes[5];
      final tagSize = ((originalBytes[6] & 0x7F) << 21) |
          ((originalBytes[7] & 0x7F) << 14) |
          ((originalBytes[8] & 0x7F) << 7) |
          (originalBytes[9] & 0x7F);

      final hasFooter = (version == 4 && (flags & 0x10) != 0);
      final tagEnd = math.min(10 + tagSize + (hasFooter ? 10 : 0), originalBytes.length);
      audioStart = tagEnd;

      int offset = 10;
      // Skip extended header if present (flag bit 6: 0x40)
      if ((flags & 0x40) != 0 && offset + 4 <= tagEnd) {
        final extSize = (version == 4)
            ? ((originalBytes[offset] & 0x7F) << 21) |
                ((originalBytes[offset + 1] & 0x7F) << 14) |
                ((originalBytes[offset + 2] & 0x7F) << 7) |
                (originalBytes[offset + 3] & 0x7F)
            : (originalBytes[offset] << 24) |
                (originalBytes[offset + 1] << 16) |
                (originalBytes[offset + 2] << 8) |
                originalBytes[offset + 3];
        offset += (version == 4 ? extSize : extSize + 4);
      }

      while (offset + 10 <= tagEnd) {
        if (originalBytes[offset] == 0) break; // Padding reached

        final frameId = ascii.decode(
          originalBytes.sublist(offset, offset + 4),
          allowInvalid: true,
        );
        final frameSize = (version == 4)
            ? ((originalBytes[offset + 4] & 0x7F) << 21) |
                ((originalBytes[offset + 5] & 0x7F) << 14) |
                ((originalBytes[offset + 6] & 0x7F) << 7) |
                (originalBytes[offset + 7] & 0x7F)
            : (originalBytes[offset + 4] << 24) |
                (originalBytes[offset + 5] << 16) |
                (originalBytes[offset + 6] << 8) |
                originalBytes[offset + 7];

        if (frameSize <= 0 || offset + 10 + frameSize > tagEnd) break;

        final frameFlags = (originalBytes[offset + 8] << 8) | originalBytes[offset + 9];
        final frameData = originalBytes.sublist(offset + 10, offset + 10 + frameSize);
        offset += 10 + frameSize;

        preservedFrames.add(_RawFrame(frameId, frameData, frameFlags));
      }
    }

    // 2. Identify audio stream boundary and optional tail ID3v1
    int audioEnd = originalBytes.length;
    Uint8List? id3v1Bytes;
    if (originalBytes.length >= 128) {
      final v1Offset = originalBytes.length - 128;
      if (originalBytes[v1Offset] == 0x54 &&
          originalBytes[v1Offset + 1] == 0x41 &&
          originalBytes[v1Offset + 2] == 0x47) {
        audioEnd = v1Offset;
        id3v1Bytes = originalBytes.sublist(v1Offset);
      }
    }

    if (audioStart > audioEnd) {
      throw const AudioTagWriterException('Corrupt MP3 container: tag extends beyond audio bounds');
    }

    final audioBytes = originalBytes.sublist(audioStart, audioEnd);
    if (audioBytes.isEmpty) {
      throw const AudioTagWriterException('No MPEG audio frames found in file');
    }

    // 3. Assemble updated ID3v2.3 frames
    final newFrames = <_RawFrame>[];

    // Keep all unrelated frames
    for (final frame in preservedFrames) {
      if (!_handledFrameIds.contains(frame.id)) {
        // Keep unrelated frame (e.g. COMM, TCON, TPUB, UFID, etc.)
        newFrames.add(frame);
      }
    }

    // Title (TIT2)
    if (edit.title != null) {
      if (edit.title!.isNotEmpty) {
        newFrames.add(_createUtf16TextFrame('TIT2', edit.title!));
      }
    } else {
      final existing = _findFirstFrame(preservedFrames, 'TIT2');
      if (existing != null) newFrames.add(existing);
    }

    // Artist (TPE1)
    if (edit.artist != null) {
      if (edit.artist!.isNotEmpty) {
        newFrames.add(_createUtf16TextFrame('TPE1', edit.artist!));
      }
    } else {
      final existing = _findFirstFrame(preservedFrames, 'TPE1');
      if (existing != null) newFrames.add(existing);
    }

    // Album (TALB)
    if (edit.album != null) {
      if (edit.album!.isNotEmpty) {
        newFrames.add(_createUtf16TextFrame('TALB', edit.album!));
      }
    } else {
      final existing = _findFirstFrame(preservedFrames, 'TALB');
      if (existing != null) newFrames.add(existing);
    }

    // Album Artist (TPE2)
    if (edit.albumArtist != null) {
      if (edit.albumArtist!.isNotEmpty) {
        newFrames.add(_createUtf16TextFrame('TPE2', edit.albumArtist!));
      }
    } else {
      final existing = _findFirstFrame(preservedFrames, 'TPE2');
      if (existing != null) newFrames.add(existing);
    }

    // Year (TYER & TDRC)
    if (edit.year != null) {
      if (edit.year!.isNotEmpty) {
        newFrames.add(_createUtf16TextFrame('TYER', edit.year!));
        newFrames.add(_createUtf16TextFrame('TDRC', edit.year!));
      }
    } else {
      final existingTyer = _findFirstFrame(preservedFrames, 'TYER');
      final existingTdrc = _findFirstFrame(preservedFrames, 'TDRC');
      if (existingTyer != null) newFrames.add(existingTyer);
      if (existingTdrc != null) newFrames.add(existingTdrc);
    }

    // Track Number (TRCK)
    if (edit.trackNumber != null) {
      if (edit.trackNumber!.isNotEmpty) {
        newFrames.add(_createUtf16TextFrame('TRCK', edit.trackNumber!));
      }
    } else {
      final existing = _findFirstFrame(preservedFrames, 'TRCK');
      if (existing != null) newFrames.add(existing);
    }

    // Lyrics (USLT)
    if (edit.clearLyrics) {
      // Explicit removal: do not add USLT
    } else if (edit.lyrics != null) {
      if (edit.lyrics!.isNotEmpty) {
        newFrames.add(_createLyricsFrame(edit.lyrics!));
      }
    } else {
      final existing = _findFirstFrame(preservedFrames, 'USLT');
      if (existing != null) newFrames.add(existing);
    }

    // Cover art (APIC)
    if (edit.clearCover) {
      // Explicit removal: do not add APIC
    } else if (edit.coverBytes != null && edit.coverBytes!.isNotEmpty) {
      newFrames.add(_createPictureFrame(
        edit.coverBytes!,
        mime: edit.coverMime ?? 'image/jpeg',
      ));
    } else {
      final existing = _findFirstFrame(preservedFrames, 'APIC');
      if (existing != null) newFrames.add(existing);
    }

    // 4. Serialize ID3v2.3 tag
    final framesPayloadBuilder = BytesBuilder(copy: false);
    for (final frame in newFrames) {
      // 4 bytes ID
      framesPayloadBuilder.add(ascii.encode(frame.id.padRight(4).substring(0, 4)));
      // 4 bytes size (32-bit big-endian for ID3v2.3)
      final sz = frame.data.length;
      framesPayloadBuilder.add([
        (sz >> 24) & 0xFF,
        (sz >> 16) & 0xFF,
        (sz >> 8) & 0xFF,
        sz & 0xFF,
      ]);
      // 2 bytes flags
      framesPayloadBuilder.add([
        (frame.flags >> 8) & 0xFF,
        frame.flags & 0xFF,
      ]);
      // Payload
      framesPayloadBuilder.add(frame.data);
    }
    final framesBytes = framesPayloadBuilder.toBytes();

    final tagSize = framesBytes.length;
    final tagHeader = [
      0x49, 0x44, 0x33, // 'ID3'
      0x03, 0x00, // Version 2.3.0
      0x00, // Flags
      (tagSize >> 21) & 0x7F, // Syncsafe size
      (tagSize >> 14) & 0x7F,
      (tagSize >> 7) & 0x7F,
      tagSize & 0x7F,
    ];

    // 5. Build final output combining new ID3 tag, untouched audio frames, and optional ID3v1
    final out = BytesBuilder(copy: false);
    out.add(tagHeader);
    out.add(framesBytes);
    out.add(audioBytes);
    if (id3v1Bytes != null) {
      out.add(id3v1Bytes);
    }

    return out.toBytes();
  }

  static _RawFrame? _findFirstFrame(List<_RawFrame> frames, String id) {
    for (final f in frames) {
      if (f.id == id) return f;
    }
    return null;
  }

  static _RawFrame _createUtf16TextFrame(String id, String text) {
    final builder = BytesBuilder(copy: false);
    builder.addByte(1); // 1 = UTF-16 with BOM
    builder.add(_encodeUtf16LeWithBom(text));
    builder.add([0, 0]); // Null terminator
    return _RawFrame(id, builder.toBytes(), 0);
  }

  static _RawFrame _createLyricsFrame(String lyrics) {
    final builder = BytesBuilder(copy: false);
    builder.addByte(1); // 1 = UTF-16 with BOM
    builder.add([0x65, 0x6E, 0x67]); // 'eng'
    builder.add([0xFF, 0xFE, 0x00, 0x00]); // Empty descriptor (BOM + null terminator)
    builder.add(_encodeUtf16LeWithBom(lyrics));
    return _RawFrame('USLT', builder.toBytes(), 0);
  }

  static _RawFrame _createPictureFrame(Uint8List imageBytes, {required String mime}) {
    final builder = BytesBuilder(copy: false);
    builder.addByte(0); // 0 = ISO-8859-1 for MIME and description
    builder.add(latin1.encode(mime));
    builder.addByte(0); // Null terminator for MIME
    builder.addByte(3); // 3 = Cover (front)
    builder.addByte(0); // Empty description null terminator
    builder.add(imageBytes);
    return _RawFrame('APIC', builder.toBytes(), 0);
  }

  static Uint8List _encodeUtf16LeWithBom(String text) {
    final builder = BytesBuilder(copy: false);
    builder.add([0xFF, 0xFE]); // BOM
    for (final codeUnit in text.codeUnits) {
      builder.add([codeUnit & 0xFF, (codeUnit >> 8) & 0xFF]);
    }
    return builder.toBytes();
  }
}

class _RawFrame {
  final String id;
  final Uint8List data;
  final int flags;

  _RawFrame(this.id, this.data, this.flags);
}
