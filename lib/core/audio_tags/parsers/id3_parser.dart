import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';

/// Pure Dart ID3v2 (v2.3 & v2.4) and ID3v1 parser for MP3 audio files.
class Id3Parser {
  static AudioMetadata parse(
    Uint8List bytes, {
    required String path,
    required int fileSize,
  }) {
    // 1. Check ID3v2 header: 'ID3' (3 bytes) + ver (1 byte) + rev (1 byte) + flags (1 byte) + size (4 bytes syncsafe)
    if (bytes.length >= 10 &&
        bytes[0] == 0x49 && // 'I'
        bytes[1] == 0x44 && // 'D'
        bytes[2] == 0x33) { // '3'
      final version = bytes[3]; // 3 for ID3v2.3, 4 for ID3v2.4
      final flags = bytes[5];
      final tagSize = ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);

      final tagEnd = math.min(10 + tagSize, bytes.length);
      int offset = 10;

      // Skip extended header if present (flag bit 6: 0x40)
      if ((flags & 0x40) != 0 && offset + 4 <= tagEnd) {
        final extSize = (version == 4)
            ? ((bytes[offset] & 0x7F) << 21) |
                ((bytes[offset + 1] & 0x7F) << 14) |
                ((bytes[offset + 2] & 0x7F) << 7) |
                (bytes[offset + 3] & 0x7F)
            : (bytes[offset] << 24) |
                (bytes[offset + 1] << 16) |
                (bytes[offset + 2] << 8) |
                bytes[offset + 3];
        offset += (version == 4 ? extSize : extSize + 4);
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

      while (offset + 10 <= tagEnd) {
        // Null padding encountered
        if (bytes[offset] == 0) break;

        final frameId = ascii.decode(
          bytes.sublist(offset, offset + 4),
          allowInvalid: true,
        );
        final frameSize = (version == 4)
            ? ((bytes[offset + 4] & 0x7F) << 21) |
                ((bytes[offset + 5] & 0x7F) << 14) |
                ((bytes[offset + 6] & 0x7F) << 7) |
                (bytes[offset + 7] & 0x7F)
            : (bytes[offset + 4] << 24) |
                (bytes[offset + 5] << 16) |
                (bytes[offset + 6] << 8) |
                bytes[offset + 7];

        offset += 10;
        if (frameSize <= 0 || offset + frameSize > tagEnd) break;

        final frameData = bytes.sublist(offset, offset + frameSize);
        offset += frameSize;

        if (frameId == 'TIT2') {
          title = _decodeText(frameData);
        } else if (frameId == 'TPE1') {
          artist = _decodeText(frameData);
        } else if (frameId == 'TALB') {
          album = _decodeText(frameData);
        } else if (frameId == 'TRCK') {
          trackNumber = _decodeText(frameData);
        } else if (frameId == 'TPE2') {
          albumArtist = _decodeText(frameData);
        } else if (frameId == 'TYER' || frameId == 'TDRC') {
          year = _decodeText(frameData);
        } else if (frameId == 'USLT') {
          lyrics = _decodeLyrics(frameData);
        } else if (frameId == 'TXXX') {
          final txxx = _decodeTxxx(frameData);
          if (txxx != null) {
            final desc = txxx.description.toUpperCase();
            if (lyrics == null &&
                (desc == 'USLT' ||
                    desc == 'LYRICS' ||
                    desc == 'UNSYNCEDLYRICS' ||
                    desc == 'UNSYNCED LYRICS')) {
              lyrics = txxx.text;
            }
          }
        } else if (frameId == 'APIC') {
          final pic = _decodePicture(frameData);
          if (pic != null) {
            coverBytes = pic.bytes;
            coverMime = pic.mime;
          }
        }
      }

      return AudioMetadata(
        path: path,
        format: 'mp3',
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

    // 2. Fallback to ID3v1 at the tail 128 bytes if present
    if (bytes.length >= 128) {
      final v1Offset = bytes.length - 128;
      if (bytes[v1Offset] == 0x54 &&
          bytes[v1Offset + 1] == 0x41 &&
          bytes[v1Offset + 2] == 0x47) { // 'TAG'
        final title = _decodeAsciiOrUtf8(
          bytes.sublist(v1Offset + 3, v1Offset + 33),
        ).trim();
        final artist = _decodeAsciiOrUtf8(
          bytes.sublist(v1Offset + 33, v1Offset + 63),
        ).trim();
        final album = _decodeAsciiOrUtf8(
          bytes.sublist(v1Offset + 63, v1Offset + 93),
        ).trim();
        final year = _decodeAsciiOrUtf8(
          bytes.sublist(v1Offset + 93, v1Offset + 97),
        ).trim();
        int? track;
        if (bytes[v1Offset + 125] == 0 && bytes[v1Offset + 126] != 0) {
          track = bytes[v1Offset + 126];
        }
        return AudioMetadata(
          path: path,
          format: 'mp3',
          fileSize: fileSize,
          title: title.isEmpty ? null : title,
          artist: artist.isEmpty ? null : artist,
          album: album.isEmpty ? null : album,
          year: year.isEmpty ? null : year,
          trackNumber: track?.toString(),
        );
      }
    }

    return AudioMetadata(
      path: path,
      format: 'mp3',
      fileSize: fileSize,
    );
  }

  static String _decodeText(Uint8List data) {
    if (data.isEmpty) return '';
    final encoding = data[0];
    final payload = data.sublist(1);
    return _decodeEncodedString(payload, encoding).trim();
  }

  static String? _decodeLyrics(Uint8List data) {
    if (data.length < 5) return null;
    final encoding = data[0];
    // bytes 1-3: language code (3 ASCII chars)
    int descEnd = 4;
    if (encoding == 1 || encoding == 2) {
      while (descEnd + 1 < data.length) {
        if (data[descEnd] == 0 && data[descEnd + 1] == 0) {
          descEnd += 2;
          break;
        }
        descEnd += 2;
      }
    } else {
      while (descEnd < data.length) {
        if (data[descEnd] == 0) {
          descEnd += 1;
          break;
        }
        descEnd += 1;
      }
    }
    if (descEnd >= data.length) return null;
    final text = _decodeEncodedString(data.sublist(descEnd), encoding).trim();
    return text.isEmpty ? null : text;
  }

  static ({String description, String text})? _decodeTxxx(Uint8List data) {
    if (data.length < 2) return null;
    final encoding = data[0];
    int descEnd = 1;
    if (encoding == 1 || encoding == 2) {
      while (descEnd + 1 < data.length) {
        if (data[descEnd] == 0 && data[descEnd + 1] == 0) {
          descEnd += 2;
          break;
        }
        descEnd += 2;
      }
    } else {
      while (descEnd < data.length) {
        if (data[descEnd] == 0) {
          descEnd += 1;
          break;
        }
        descEnd += 1;
      }
    }
    if (descEnd > data.length) return null;
    final descBytes = data.sublist(
      1,
      descEnd > 1 && (encoding == 1 || encoding == 2) ? descEnd - 2 : descEnd - 1,
    );
    final textBytes = data.sublist(descEnd);
    final desc = _decodeEncodedString(descBytes, encoding).trim();
    final text = _decodeEncodedString(textBytes, encoding).trim();
    return (description: desc, text: text);
  }

  static ({Uint8List bytes, String mime})? _decodePicture(Uint8List data) {
    if (data.length < 5) return null;
    final encoding = data[0];
    int mimeEnd = 1;
    while (mimeEnd < data.length && data[mimeEnd] != 0) {
      mimeEnd++;
    }
    final mime = latin1.decode(data.sublist(1, mimeEnd), allowInvalid: true).trim();
    int idx = mimeEnd + 1;
    if (idx >= data.length) return null;
    // idx is picture type (0x03 is front cover)
    idx++;
    // Skip description null terminator
    if (encoding == 1 || encoding == 2) {
      while (idx + 1 < data.length) {
        if (data[idx] == 0 && data[idx + 1] == 0) {
          idx += 2;
          break;
        }
        idx += 2;
      }
    } else {
      while (idx < data.length) {
        if (data[idx] == 0) {
          idx += 1;
          break;
        }
        idx += 1;
      }
    }
    if (idx >= data.length) return null;
    final imageBytes = Uint8List.fromList(data.sublist(idx));
    return (bytes: imageBytes, mime: mime.isEmpty ? 'image/jpeg' : mime);
  }

  static String _decodeEncodedString(Uint8List bytes, int encoding) {
    switch (encoding) {
      case 0: // ISO-8859-1
        return latin1.decode(bytes, allowInvalid: true).replaceAll('\x00', '');
      case 1: // UTF-16 with BOM
        return _decodeUtf16(bytes);
      case 2: // UTF-16BE without BOM
        return _decodeUtf16(bytes, forceBigEndian: true);
      case 3: // UTF-8
      default:
        return utf8.decode(bytes, allowMalformed: true).replaceAll('\x00', '');
    }
  }

  static String _decodeUtf16(Uint8List bytes, {bool forceBigEndian = false}) {
    if (bytes.length < 2) return '';
    int start = 0;
    bool isBe = forceBigEndian;
    if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
      isBe = true;
      start = 2;
    } else if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
      isBe = false;
      start = 2;
    }
    final codeUnits = <int>[];
    for (int i = start; i + 1 < bytes.length; i += 2) {
      final codeUnit =
          isBe ? (bytes[i] << 8) | bytes[i + 1] : bytes[i] | (bytes[i + 1] << 8);
      if (codeUnit == 0) break;
      codeUnits.add(codeUnit);
    }
    return String.fromCharCodes(codeUnits);
  }

  static String _decodeAsciiOrUtf8(Uint8List bytes) {
    try {
      return utf8.decode(bytes, allowMalformed: true).replaceAll('\x00', '');
    } catch (_) {
      return latin1.decode(bytes, allowInvalid: true).replaceAll('\x00', '');
    }
  }
}
