import 'dart:convert';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';

/// Pure Dart parser for FLAC metadata blocks (Vorbis comments & Picture).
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
