import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/audio_metadata.dart';

/// Pure Dart parser for M4A (MP4 container with iTunes metadata atoms).
class Mp4Parser {
  static AudioMetadata parse(
    Uint8List bytes, {
    required String path,
    required int fileSize,
  }) {
    // 1. Locate 'moov' atom
    final moov = findMp4ChildAtom(bytes, 0, bytes.length, 'moov');
    if (moov == null) {
      return AudioMetadata(path: path, format: 'm4a', fileSize: fileSize);
    }

    // 2. Locate 'udta' inside 'moov'
    final udta = findMp4ChildAtom(bytes, moov.dataStart, moov.dataEnd, 'udta');
    if (udta == null) {
      return AudioMetadata(path: path, format: 'm4a', fileSize: fileSize);
    }

    // 3. Locate 'meta' inside 'udta'
    final meta = findMp4ChildAtom(bytes, udta.dataStart, udta.dataEnd, 'meta');
    if (meta == null) {
      return AudioMetadata(path: path, format: 'm4a', fileSize: fileSize);
    }

    // 'meta' in MP4 is usually a FullBox with 4 bytes version/flags (0x00000000).
    // In some variants it might not have the 4-byte header. Check for 'ilst' in both places.
    var ilst = findMp4ChildAtom(bytes, meta.dataStart + 4, meta.dataEnd, 'ilst');
    ilst ??= findMp4ChildAtom(bytes, meta.dataStart, meta.dataEnd, 'ilst');
    if (ilst == null) {
      return AudioMetadata(path: path, format: 'm4a', fileSize: fileSize);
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

    int offset = ilst.dataStart;
    while (offset + 8 <= ilst.dataEnd) {
      final itemSize = (bytes[offset] << 24) |
          (bytes[offset + 1] << 16) |
          (bytes[offset + 2] << 8) |
          bytes[offset + 3];
      if (itemSize < 8 || offset + itemSize > ilst.dataEnd) break;

      final itemType = latin1.decode(
        bytes.sublist(offset + 4, offset + 8),
        allowInvalid: true,
      );
      final itemEnd = offset + itemSize;
      final itemDataStart = offset + 8;

      final dataAtom = findMp4ChildAtom(bytes, itemDataStart, itemEnd, 'data');
      if (dataAtom != null && dataAtom.dataEnd - dataAtom.dataStart >= 8) {
        final typeIndicator = (bytes[dataAtom.dataStart] << 24) |
            (bytes[dataAtom.dataStart + 1] << 16) |
            (bytes[dataAtom.dataStart + 2] << 8) |
            bytes[dataAtom.dataStart + 3];

        final payloadStart = dataAtom.dataStart + 8;
        final payload = bytes.sublist(payloadStart, dataAtom.dataEnd);

        if (itemType == '\xa9nam' || itemType == '©nam' || itemType == 'titl') {
          title = utf8.decode(payload, allowMalformed: true).trim();
        } else if (itemType == '\xa9ART' ||
            itemType == '©ART' ||
            itemType == 'art ') {
          artist = utf8.decode(payload, allowMalformed: true).trim();
        } else if (itemType == '\xa9alb' ||
            itemType == '©alb' ||
            itemType == 'albm') {
          album = utf8.decode(payload, allowMalformed: true).trim();
        } else if (itemType == 'aART') {
          albumArtist = utf8.decode(payload, allowMalformed: true).trim();
        } else if (itemType == '\xa9day' ||
            itemType == '©day' ||
            itemType == 'year') {
          year = utf8.decode(payload, allowMalformed: true).trim();
        } else if (itemType == '\xa9lyr' || itemType == '©lyr') {
          lyrics = utf8.decode(payload, allowMalformed: true).trim();
        } else if (itemType == 'trkn') {
          if (payload.length >= 4) {
            final track = (payload[2] << 8) | payload[3];
            int total = 0;
            if (payload.length >= 6) {
              total = (payload[4] << 8) | payload[5];
            }
            trackNumber = total > 0 ? '$track/$total' : '$track';
          }
        } else if (itemType == 'covr') {
          coverBytes = Uint8List.fromList(payload);
          coverMime = (typeIndicator == 14) ? 'image/png' : 'image/jpeg';
        }
      }

      offset = itemEnd;
    }

    return AudioMetadata(
      path: path,
      format: 'm4a',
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

/// Helper to find a child atom within a byte range.
({int atomStart, int dataStart, int dataEnd, int size, String type})? findMp4ChildAtom(
  Uint8List bytes,
  int start,
  int end,
  String targetType,
) {
  int offset = start;
  while (offset + 8 <= end) {
    final size = (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    if (size < 8) break;
    final type = latin1.decode(
      bytes.sublist(offset + 4, offset + 8),
      allowInvalid: true,
    );
    final atomEnd = math.min(offset + size, end);
    if (type == targetType) {
      return (
        atomStart: offset,
        dataStart: offset + 8,
        dataEnd: atomEnd,
        size: size,
        type: type,
      );
    }
    offset = atomEnd;
  }
  return null;
}
