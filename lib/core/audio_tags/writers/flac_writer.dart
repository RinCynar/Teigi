import 'dart:convert';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_tag_edit.dart';
import 'package:teigi/core/audio_tags/audio_tag_writer_exception.dart';
import 'package:teigi/core/audio_tags/parsers/flac_parser.dart';

/// Pure Dart writer for FLAC metadata blocks (Vorbis comments & Picture).
///
/// Modifies or adds Vorbis Comment and Picture blocks while preserving the underlying
/// FLAC audio frames byte-for-byte without re-encoding, and preserves all other metadata blocks.
class FlacWriter {
  static Uint8List write(Uint8List originalBytes, AudioTagEdit edit) {
    if (originalBytes.length < 4 ||
        originalBytes[0] != 0x66 ||
        originalBytes[1] != 0x4C ||
        originalBytes[2] != 0x61 ||
        originalBytes[3] != 0x43) {
      throw const AudioTagWriterException('Not a valid FLAC stream (missing fLaC marker)');
    }

    // First block MUST be block type 0 (STREAMINFO)
    if (originalBytes.length < 8 || (originalBytes[4] & 0x7F) != 0) {
      throw const AudioTagWriterException('Corrupt FLAC: first metadata block must be STREAMINFO');
    }

    int offset = 4;
    _FlacRawBlock? streamInfoBlock;
    final otherBlocks = <_FlacRawBlock>[];
    String vendor = 'Teigi';
    final vorbisComments = <String, String>{};
    _FlacRawBlock? existingPictureBlock;

    while (offset + 4 <= originalBytes.length) {
      final headerByte = originalBytes[offset];
      final isLast = (headerByte & 0x80) != 0;
      final blockType = headerByte & 0x7F;
      final blockLen = (originalBytes[offset + 1] << 16) |
          (originalBytes[offset + 2] << 8) |
          originalBytes[offset + 3];
      offset += 4;

      if (offset + blockLen > originalBytes.length) {
        throw const AudioTagWriterException('Corrupt FLAC: metadata block exceeds file length');
      }

      final blockData = originalBytes.sublist(offset, offset + blockLen);
      offset += blockLen;

      if (blockType == 0) {
        // STREAMINFO
        streamInfoBlock = _FlacRawBlock(0, blockData);
      } else if (blockType == 4) {
        // VORBIS_COMMENT
        final parsed = _parseVorbisCommentsWithVendor(blockData);
        vendor = parsed.vendor;
        vorbisComments.addAll(parsed.comments);
      } else if (blockType == 6) {
        // PICTURE
        existingPictureBlock = _FlacRawBlock(6, blockData);
      } else {
        // PADDING, APPLICATION, SEEKTABLE, CUESHEET, etc.
        otherBlocks.add(_FlacRawBlock(blockType, blockData));
      }

      if (isLast) break;
    }

    if (streamInfoBlock == null) {
      throw const AudioTagWriterException('FLAC stream missing STREAMINFO block');
    }

    final audioBytes = originalBytes.sublist(offset);
    if (audioBytes.isEmpty) {
      throw const AudioTagWriterException('No audio frames found in FLAC stream');
    }

    // 2. Update Vorbis Comments
    // Title
    if (edit.title != null) {
      if (edit.title!.isNotEmpty) {
        vorbisComments['TITLE'] = edit.title!;
      } else {
        vorbisComments.remove('TITLE');
      }
    }

    // Artist
    if (edit.artist != null) {
      if (edit.artist!.isNotEmpty) {
        vorbisComments['ARTIST'] = edit.artist!;
      } else {
        vorbisComments.remove('ARTIST');
      }
    }

    // Album
    if (edit.album != null) {
      if (edit.album!.isNotEmpty) {
        vorbisComments['ALBUM'] = edit.album!;
      } else {
        vorbisComments.remove('ALBUM');
      }
    }

    // Album Artist
    if (edit.albumArtist != null) {
      vorbisComments.remove('ALBUM ARTIST');
      if (edit.albumArtist!.isNotEmpty) {
        vorbisComments['ALBUMARTIST'] = edit.albumArtist!;
      } else {
        vorbisComments.remove('ALBUMARTIST');
      }
    }

    // Year
    if (edit.year != null) {
      vorbisComments.remove('YEAR');
      if (edit.year!.isNotEmpty) {
        vorbisComments['DATE'] = edit.year!;
      } else {
        vorbisComments.remove('DATE');
      }
    }

    // Track Number
    if (edit.trackNumber != null) {
      vorbisComments.remove('TRACK');
      if (edit.trackNumber!.isNotEmpty) {
        vorbisComments['TRACKNUMBER'] = edit.trackNumber!;
      } else {
        vorbisComments.remove('TRACKNUMBER');
      }
    }

    // Lyrics
    if (edit.clearLyrics) {
      vorbisComments.remove('LYRICS');
      vorbisComments.remove('UNSYNCEDLYRICS');
    } else if (edit.lyrics != null) {
      vorbisComments.remove('UNSYNCEDLYRICS');
      if (edit.lyrics!.isNotEmpty) {
        vorbisComments['LYRICS'] = edit.lyrics!;
      } else {
        vorbisComments.remove('LYRICS');
      }
    }

    // Cover art handling
    _FlacRawBlock? finalPictureBlock;
    if (edit.clearCover) {
      vorbisComments.remove('METADATA_BLOCK_PICTURE');
      finalPictureBlock = null;
    } else if (edit.coverBytes != null && edit.coverBytes!.isNotEmpty) {
      vorbisComments.remove('METADATA_BLOCK_PICTURE');
      final picPayload = buildFlacPictureBlockPayload(
        coverBytes: edit.coverBytes!,
        mime: edit.coverMime ?? 'image/jpeg',
      );
      finalPictureBlock = _FlacRawBlock(6, picPayload);
    } else {
      finalPictureBlock = existingPictureBlock;
    }

    // 3. Rebuild Vorbis Comment block
    final commentPayload = serializeVorbisCommentPayload(vendor, vorbisComments);
    final commentBlock = _FlacRawBlock(4, commentPayload);

    // 4. Assemble all metadata blocks
    final allBlocks = <_FlacRawBlock>[
      streamInfoBlock,
      commentBlock,
      ?finalPictureBlock,
      ...otherBlocks,
    ];

    final out = BytesBuilder(copy: false);
    // FLAC magic marker: 'fLaC'
    out.add([0x66, 0x4C, 0x61, 0x43]);

    for (int i = 0; i < allBlocks.length; i++) {
      final block = allBlocks[i];
      final isLast = (i == allBlocks.length - 1);
      final len = block.data.length;
      if (len > 0xFFFFFF) {
        throw const AudioTagWriterException('FLAC metadata block exceeds 24-bit maximum size');
      }
      out.add([
        (isLast ? 0x80 : 0x00) | (block.type & 0x7F),
        (len >> 16) & 0xFF,
        (len >> 8) & 0xFF,
        len & 0xFF,
      ]);
      out.add(block.data);
    }

    // 5. Append untouched audio frames byte-for-byte
    out.add(audioBytes);

    return out.toBytes();
  }

  static ({String vendor, Map<String, String> comments}) _parseVorbisCommentsWithVendor(
    Uint8List data,
  ) {
    if (data.length < 8) return (vendor: 'Teigi', comments: <String, String>{});

    int offset = 0;
    final vendorLen = data[offset] |
        (data[offset + 1] << 8) |
        (data[offset + 2] << 16) |
        (data[offset + 3] << 24);
    offset += 4;
    String vendor = 'Teigi';
    if (offset + vendorLen <= data.length) {
      vendor = utf8.decode(data.sublist(offset, offset + vendorLen), allowMalformed: true);
      offset += vendorLen;
    }

    final comments = <String, String>{};
    if (offset + 4 <= data.length) {
      final commentCount = data[offset] |
          (data[offset + 1] << 8) |
          (data[offset + 2] << 16) |
          (data[offset + 3] << 24);
      offset += 4;

      for (int i = 0; i < commentCount && offset + 4 <= data.length; i++) {
        final commentLen = data[offset] |
            (data[offset + 1] << 8) |
            (data[offset + 2] << 16) |
            (data[offset + 3] << 24);
        offset += 4;
        if (offset + commentLen > data.length) break;

        final commentStr = utf8.decode(
          data.sublist(offset, offset + commentLen),
          allowMalformed: true,
        );
        offset += commentLen;

        final eqIdx = commentStr.indexOf('=');
        if (eqIdx > 0) {
          final key = commentStr.substring(0, eqIdx).toUpperCase().trim();
          final value = commentStr.substring(eqIdx + 1).trim();
          comments[key] = value;
        }
      }
    }

    return (vendor: vendor, comments: comments);
  }
}

class _FlacRawBlock {
  final int type;
  final Uint8List data;

  _FlacRawBlock(this.type, this.data);
}
