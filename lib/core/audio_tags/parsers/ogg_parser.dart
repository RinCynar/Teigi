import 'dart:convert';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/parsers/flac_parser.dart';

/// Pure Dart parser for OGG (Vorbis & Opus) audio containers.
class OggParser {
  static AudioMetadata parse(
    Uint8List bytes, {
    required String path,
    required int fileSize,
  }) {
    if (bytes.length < 28 ||
        bytes[0] != 0x4F || // 'O'
        bytes[1] != 0x67 || // 'g'
        bytes[2] != 0x67 || // 'g'
        bytes[3] != 0x53) { // 'S'
      throw const FormatException('Not a valid Ogg stream');
    }

    int offset = 0;
    final packets = <List<int>>[];
    List<int> currentPacket = [];

    // Extract packets from the first header pages
    while (offset + 27 <= bytes.length && packets.length < 3) {
      if (bytes[offset] != 0x4F ||
          bytes[offset + 1] != 0x67 ||
          bytes[offset + 2] != 0x67 ||
          bytes[offset + 3] != 0x53) {
        break;
      }
      final pageSegs = bytes[offset + 26];
      final segTableOffset = offset + 27;
      if (segTableOffset + pageSegs > bytes.length) break;

      int payloadOffset = segTableOffset + pageSegs;
      for (int i = 0; i < pageSegs; i++) {
        final segLen = bytes[segTableOffset + i];
        if (payloadOffset + segLen > bytes.length) break;
        currentPacket.addAll(bytes.sublist(payloadOffset, payloadOffset + segLen));
        payloadOffset += segLen;
        if (segLen < 255) {
          packets.add(currentPacket);
          currentPacket = [];
          if (packets.length >= 3) break;
        }
      }
      offset = payloadOffset;
    }

    String? title;
    String? artist;
    String? album;
    String? trackNumber;
    String? albumArtist;
    String? year;
    String? lyrics;
    Uint8List? coverBytes;
    String? coverMime;

    for (final pkt in packets) {
      final pktBytes = Uint8List.fromList(pkt);

      // Vorbis comment packet begins with: 0x03 + 'vorbis' (7 bytes)
      if (pktBytes.length > 7 &&
          pktBytes[0] == 0x03 &&
          pktBytes[1] == 0x76 &&
          pktBytes[2] == 0x6F &&
          pktBytes[3] == 0x72 &&
          pktBytes[4] == 0x62 &&
          pktBytes[5] == 0x69 &&
          pktBytes[6] == 0x73) {
        final comments = parseVorbisCommentBlock(pktBytes.sublist(7));
        title = comments['TITLE'];
        artist = comments['ARTIST'];
        album = comments['ALBUM'];
        trackNumber = comments['TRACKNUMBER'] ?? comments['TRACK'];
        albumArtist = comments['ALBUMARTIST'] ?? comments['ALBUM ARTIST'];
        year = comments['DATE'] ?? comments['YEAR'];
        lyrics = comments['LYRICS'] ?? comments['UNSYNCEDLYRICS'];

        if (comments['METADATA_BLOCK_PICTURE'] != null) {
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
        break;
      }

      // OpusTags packet begins with 'OpusTags' (8 bytes)
      if (pktBytes.length > 8 &&
          ascii.decode(pktBytes.sublist(0, 8), allowInvalid: true) == 'OpusTags') {
        final comments = parseVorbisCommentBlock(pktBytes.sublist(8));
        title = comments['TITLE'];
        artist = comments['ARTIST'];
        album = comments['ALBUM'];
        trackNumber = comments['TRACKNUMBER'] ?? comments['TRACK'];
        albumArtist = comments['ALBUMARTIST'] ?? comments['ALBUM ARTIST'];
        year = comments['DATE'] ?? comments['YEAR'];
        lyrics = comments['LYRICS'] ?? comments['UNSYNCEDLYRICS'];

        if (comments['METADATA_BLOCK_PICTURE'] != null) {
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
        break;
      }
    }

    return AudioMetadata(
      path: path,
      format: 'ogg',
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

/// Computes Ogg standard CRC-32 checksum (RFC 3533 generator polynomial 0x04C11DB7).
int computeOggCrc(Uint8List pageBytes) {
  final table = List<int>.filled(256, 0);
  for (int i = 0; i < 256; i++) {
    int r = i << 24;
    for (int j = 0; j < 8; j++) {
      if ((r & 0x80000000) != 0) {
        r = ((r << 1) ^ 0x04C11DB7) & 0xFFFFFFFF;
      } else {
        r = (r << 1) & 0xFFFFFFFF;
      }
    }
    table[i] = r;
  }

  int crc = 0;
  for (int i = 0; i < pageBytes.length; i++) {
    final byte = (i >= 22 && i <= 25) ? 0 : pageBytes[i];
    crc = ((crc << 8) ^ table[((crc >> 24) & 0xFF) ^ byte]) & 0xFFFFFFFF;
  }
  return crc;
}
