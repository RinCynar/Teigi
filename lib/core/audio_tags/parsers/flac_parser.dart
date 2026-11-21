import 'dart:convert';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';

/// Pure Dart parser and serializer helpers for FLAC metadata blocks (Vorbis comments & Picture).
class FlacParser {
  static AudioMetadata parse(
    Uint8List bytes, {
    required String path,
    required int fileSize,
  }) {
    // Check FLAC stream marker: 'fLaC' (0x66, 0x4C, 0x61, 0x43)
    if (bytes.length < 4 ||
        bytes[0] != 0x66 ||
        bytes[1] != 0x4C ||
        bytes[2] != 0x61 ||
        bytes[3] != 0x43) {
      throw const FormatException('Not a valid FLAC stream');
    }

    int offset = 4;
    String? title;
    String? artist;
    String? album;
    String? trackNumber;
    String? albumArtist;
    String? year;
    String? lyrics;
    Uint8List? coverBytes;
    String? coverMime;

    while (offset + 4 <= bytes.length) {
      final headerByte = bytes[offset];
      final isLast = (headerByte & 0x80) != 0;
      final blockType = headerByte & 0x7F;
      final blockLen =
          (bytes[offset + 1] << 16) | (bytes[offset + 2] << 8) | bytes[offset + 3];
      offset += 4;

      if (offset + blockLen > bytes.length) break;

      final blockData = bytes.sublist(offset, offset + blockLen);
      offset += blockLen;

      if (blockType == 4) {
        // VORBIS_COMMENT block
        final comments = parseVorbisCommentBlock(blockData);
        title = comments['TITLE'];
        artist = comments['ARTIST'];
        album = comments['ALBUM'];
        trackNumber = comments['TRACKNUMBER'] ?? comments['TRACK'];
        albumArtist = comments['ALBUMARTIST'] ?? comments['ALBUM ARTIST'];
        year = comments['DATE'] ?? comments['YEAR'];
        lyrics = comments['LYRICS'] ?? comments['UNSYNCEDLYRICS'];

        if (coverBytes == null && comments['METADATA_BLOCK_PICTURE'] != null) {
          try {
            final picData = base64.decode(
              comments['METADATA_BLOCK_PICTURE']!
                  .replaceAll('\n', '')
                  .replaceAll('\r', '')
                  .trim(),
            );
            final pic = parseFlacPictureBlock(picData);
            if (pic != null) {
              coverBytes = pic.bytes;
              coverMime = pic.mime;
            }
          } catch (_) {}
        }
      } else if (blockType == 6) {
        // PICTURE block
        final pic = parseFlacPictureBlock(blockData);
        if (pic != null) {
          coverBytes = pic.bytes;
          coverMime = pic.mime;
        }
      }

      if (isLast) break;
    }

    return AudioMetadata(
      path: path,
      format: 'flac',
      fileSize: fileSize,
      title: title,
      artist: artist,
      album: album,
      trackNumber: trackNumber,
      albumArtist: albumArtist,
      year: year,
      lyrics: lyrics,
      coverBytes: coverBytes,
      coverMime: coverMime,
    );
  }
}

/// Helper to parse Vorbis Comment block payload (used in FLAC and Ogg).
Map<String, String> parseVorbisCommentBlock(Uint8List data) {
  final result = <String, String>{};
  if (data.length < 8) return result;

  int offset = 0;
  final vendorLen = data[offset] |
      (data[offset + 1] << 8) |
      (data[offset + 2] << 16) |
      (data[offset + 3] << 24);
  offset += 4 + vendorLen;
  if (offset + 4 > data.length) return result;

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
      result[key] = value;
    }
  }
  return result;
}

/// Helper to serialize Vorbis Comment block payload.
Uint8List serializeVorbisCommentPayload(
  String vendor,
  Map<String, String> comments,
) {
  final builder = BytesBuilder(copy: false);
  final vendorBytes = utf8.encode(vendor);
  final vLen = vendorBytes.length;
  builder.add([vLen & 0xFF, (vLen >> 8) & 0xFF, (vLen >> 16) & 0xFF, (vLen >> 24) & 0xFF]);
  builder.add(vendorBytes);

  final count = comments.length;
  builder.add([count & 0xFF, (count >> 8) & 0xFF, (count >> 16) & 0xFF, (count >> 24) & 0xFF]);

  for (final entry in comments.entries) {
    final str = '${entry.key}=${entry.value}';
    final strBytes = utf8.encode(str);
    final sLen = strBytes.length;
    builder.add([sLen & 0xFF, (sLen >> 8) & 0xFF, (sLen >> 16) & 0xFF, (sLen >> 24) & 0xFF]);
    builder.add(strBytes);
  }
  return builder.toBytes();
}

/// Helper to parse FLAC METADATA_BLOCK_PICTURE.
({Uint8List bytes, String mime})? parseFlacPictureBlock(Uint8List data) {
  if (data.length < 32) return null;

  int offset = 4; // Skip 4-byte picture type
  if (offset + 4 > data.length) return null;
  final mimeLen = (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];
  offset += 4;

  if (offset + mimeLen > data.length) return null;
  final mime = ascii.decode(data.sublist(offset, offset + mimeLen), allowInvalid: true);
  offset += mimeLen;

  if (offset + 4 > data.length) return null;
  final descLen = (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];
  offset += 4 + descLen;

  // width(4), height(4), depth(4), colors(4) = 16 bytes
  offset += 16;
  if (offset + 4 > data.length) return null;
  final dataLen = (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];
  offset += 4;

  if (offset + dataLen > data.length) return null;
  final picBytes = Uint8List.fromList(data.sublist(offset, offset + dataLen));
  return (bytes: picBytes, mime: mime.isEmpty ? 'image/jpeg' : mime);
}

/// Helper to build a valid FLAC METADATA_BLOCK_PICTURE payload.
Uint8List buildFlacPictureBlockPayload({
  required Uint8List coverBytes,
  String mime = 'image/jpeg',
  String description = '',
  int pictureType = 3, // 3 = Cover (front)
}) {
  final mimeBytes = ascii.encode(mime);
  final descBytes = utf8.encode(description);

  int width = 0;
  int height = 0;
  int depth = 24;

  // Attempt to parse PNG dimensions (PNG signature: 0x89, 0x50, 0x4E, 0x47)
  if (coverBytes.length >= 24 &&
      coverBytes[0] == 0x89 &&
      coverBytes[1] == 0x50 &&
      coverBytes[2] == 0x4E &&
      coverBytes[3] == 0x47) {
    final bd = coverBytes.buffer.asByteData(coverBytes.offsetInBytes, coverBytes.lengthInBytes);
    width = bd.getUint32(16, Endian.big);
    height = bd.getUint32(20, Endian.big);
    final bitDepth = coverBytes[24];
    final colorType = coverBytes[25];
    depth = (colorType == 6) ? bitDepth * 4 : bitDepth * 3;
  }

  final builder = BytesBuilder(copy: false);
  // Picture type (4 bytes BE)
  builder.add([
    (pictureType >> 24) & 0xFF,
    (pictureType >> 16) & 0xFF,
    (pictureType >> 8) & 0xFF,
    pictureType & 0xFF,
  ]);
  // MIME length (4 bytes BE) + MIME
  builder.add([
    (mimeBytes.length >> 24) & 0xFF,
    (mimeBytes.length >> 16) & 0xFF,
    (mimeBytes.length >> 8) & 0xFF,
    mimeBytes.length & 0xFF,
  ]);
  builder.add(mimeBytes);
  // Description length (4 bytes BE) + Description
  builder.add([
    (descBytes.length >> 24) & 0xFF,
    (descBytes.length >> 16) & 0xFF,
    (descBytes.length >> 8) & 0xFF,
    descBytes.length & 0xFF,
  ]);
  builder.add(descBytes);
  // Width (4 bytes BE)
  builder.add([
    (width >> 24) & 0xFF,
    (width >> 16) & 0xFF,
    (width >> 8) & 0xFF,
    width & 0xFF,
  ]);
  // Height (4 bytes BE)
  builder.add([
    (height >> 24) & 0xFF,
    (height >> 16) & 0xFF,
    (height >> 8) & 0xFF,
    height & 0xFF,
  ]);
  // Depth (4 bytes BE)
  builder.add([
    (depth >> 24) & 0xFF,
    (depth >> 16) & 0xFF,
    (depth >> 8) & 0xFF,
    depth & 0xFF,
  ]);
  // Colors used (4 bytes BE: 0)
  builder.add([0, 0, 0, 0]);
  // Picture data length (4 bytes BE) + Picture bytes
  builder.add([
    (coverBytes.length >> 24) & 0xFF,
    (coverBytes.length >> 16) & 0xFF,
    (coverBytes.length >> 8) & 0xFF,
    coverBytes.length & 0xFF,
  ]);
  builder.add(coverBytes);

  return builder.toBytes();
}
